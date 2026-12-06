# -*- coding: utf-8 -*-
"""HowRead UI 层自动测试入口（真机 / AVD）
用法:
  python run_all.py --level L0                          # 全部真机跑 L0 (pro)
  python run_all.py --level L1 --serial 48fee174        # 指定设备
  python run_all.py --level L0 --avd                    # 在 AVD 模拟器上跑（UI 层）
  python run_all.py --level L0 --flavor fdroid
  python run_all.py --level L1 --serial-exec            # 设备间串行（调试）
每次运行生成 results/<时间戳>_<层级>/（report.md + run.log + evidence/）。
"""
import argparse
import glob
import json
import os
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib.driver import Device, adb, log  # noqa: E402
from lib.report import write_report  # noqa: E402

ROOT = os.path.dirname(os.path.abspath(__file__))
CFG_DIR = os.path.join(ROOT, "config")
ANDROID_ROOT = r"Z:\opt\librera\LibreraReader\android"


class Tee(object):
    """stdout 同时写控制台与 run.log。"""

    def __init__(self, path):
        self.file = open(path, "w", encoding="utf-8")
        self.stdout = sys.stdout
        self.lock = threading.Lock()

    def write(self, s):
        with self.lock:
            self.stdout.write(s)
            try:
                self.file.write(s)
                self.file.flush()
            except Exception:
                pass

    def flush(self):
        self.stdout.flush()


def load_yaml(path):
    try:
        import yaml
        return yaml.safe_load(open(path, encoding="utf-8"))
    except ImportError:
        pass
    cfg = {}
    stack = [(-1, cfg)]
    for raw in open(path, encoding="utf-8"):
        line = raw.split("#")[0].rstrip()
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip())
        key, _, val = line.strip().partition(":")
        val = val.strip().strip("'\"")
        while stack and indent <= stack[-1][0]:
            stack.pop()
        parent = stack[-1][1]
        if val == "":
            parent[key] = {}
            stack.append((indent, parent[key]))
        else:
            try:
                parent[key] = json.loads(val)
            except (ValueError, json.JSONDecodeError):
                parent[key] = val
    return cfg


def find_apk(flavor, abi):
    """按设备主 ABI 选包：arm64→*arm64*；armeabi-v7a→*-arm*；x86_64(AVD)→*x86_64* / uni；兜底 uni。"""
    base = os.path.join(ANDROID_ROOT, "app", "build", "outputs", "apk", flavor, "debug")
    if abi and "x86" in abi:
        pats = ["*x86_64*.apk", "*uni*.apk", "*.apk"]
    elif abi and "arm64" in abi:
        pats = ["*arm64*.apk", "*uni*.apk", "*.apk"]
    elif abi and "armeabi" in abi:
        pats = ["*-arm.apk", "*-arm-*.apk", "*uni*.apk", "*.apk"]
    else:
        pats = ["*uni*.apk", "*.apk"]
    for p in pats:
        hits = sorted(glob.glob(os.path.join(base, p)), key=os.path.getmtime, reverse=True)
        if hits:
            return hits[0]
    return None


def get_version(dev):
    out = dev.shell("dumpsys package %s | grep versionName" % dev.pkg)
    for line in out.splitlines():
        if "versionName" in line:
            return line.split("=")[-1].strip()
    return "?"


def apk_version(apk_path):
    """从 APK 文件名解析版本号：HowRead-Pro-v1.3.2-arm64.apk → 1.3.2。"""
    import re
    m = re.search(r"-v(\d+(?:\.\d+)+)", os.path.basename(apk_path))
    return m.group(1) if m else None


# 最小 AppTemp.xml(iapProUnlocked=true)的 base64——run-as 多层 shell 转义下
# 只有 base64 能安全写入含引号的 XML(printf 实测必坏,2026-09-13)
_APPTMP_UNLOCKED_B64 = (
    "PD94bWwgdmVyc2lvbj0iMS4wIiBlbmNvZGluZz0idXRmLTgiPz4K"
    "PHJlc291cmNlcz4KICA8Ym9vbGVhbiBuYW1lPSJpYXBQcm9VbmxvY2tlZCIg"
    "dmFsdWU9InRydWUiIC8+CjwvcmVzb3VyY2VzPgo="
)


def ensure_pro_unlocked(dev, flavor):
    """pro 包新装/清数据后 Pro 功能锁(iapProUnlocked=false)会挡住全部 Pro 用例
    (FN-22/23/26~30/43/44)——debug 包用 run-as 改 AppTemp.xml 自动解锁(幂等)。
    刚 pm clear 后 AppTemp.xml 还不存在(应用首次运行才生成)——先冷启一次让它落盘。
    sed 用无引号写法 /iapProUnlocked/s/false/true/(只作用于该键所在行),
    带引号的 s/// 在 adb→sh→run-as 多层转义下必坏(2026-09-13 实测)。"""
    if flavor != "pro":
        return

    def _check():
        """True=已解锁;False=存在且为 false;None=文件/键不存在。"""
        try:
            out = dev.shell("run-as %s grep iapProUnlocked shared_prefs/AppTemp.xml" % dev.pkg)
        except Exception:
            return None
        if "value=\"true\"" in out:
            return True
        if "iapProUnlocked" in out:
            return False
        return None

    if _check() is True:
        return
    if _check() is False:
        # 文件存在且键为 false → 无引号 sed 翻 true
        dev.shell("run-as %s sh -c 'sed -i /iapProUnlocked/s/false/true/ shared_prefs/AppTemp.xml'" % dev.pkg)
    else:
        # 文件/键不存在(pm clear 后常态;SDK30 权限已预授时应用首启不触发 save(),键永不落盘)
        # → 直接创建含 iapProUnlocked=true 的最小 AppTemp.xml
        # (SharedPreferences 对缺失键回退字段默认值,单键文件比无文件更安全)
        # 用 base64 写入:printf 的引号在 adb→sh→run-as 多层转义下必坏(2026-09-13 实测);
        # pm clear 后 shared_prefs/ 目录整个不存在,须先 mkdir -p
        dev.shell("run-as %s sh -c 'mkdir -p shared_prefs && echo %s | base64 -d > shared_prefs/AppTemp.xml'"
                  % (dev.pkg, _APPTMP_UNLOCKED_B64))
    if _check() is True:
        log("[%s] Pro 解锁已自动写入(iapProUnlocked=true)" % dev.serial)
    else:
        log("[%s] ⚠ Pro 解锁写入失败,Pro 用例可能整体 FAIL" % dev.serial)


def heal_transient_state(dev):
    """AppTemp 持久化脏状态治愈(2026-09-13): isLocked=true 禁用拖拽翻页且跨运行残留
    (误点锁定钮即写盘,pm clear 才能清)——无引号 sed 复位 false;文件不存在则静默跳过。"""
    dev.shell("run-as %s sh -c 'sed -i /isLocked/s/true/false/ shared_prefs/AppTemp.xml' || true" % dev.pkg)


def prepare_device(dev, flavor, apk, args, fixtures):
    """轮次前置：保证设备上的包 == 待测 APK（检视结论 2026-09-13：
    此前 L1 从不装包，设备跑旧版本时整轮结果对的是旧代码且无任何告警）。
    --reset: pm clear 清数据 + 删外部状态(profile.HowRead) + 重装 + 授权 + Pro 解锁 + 重推基准书（全量回归金标准，
             代价：三协议凭据需一次性重新入库，网络用例首轮多 ~3 分钟）
    --no-install: 跳过安装（快速单用例调试，版本不一致只告警）"""
    installed = get_version(dev)
    apk_ver = apk_version(apk)
    if args.reset:
        log("[%s] --reset: 清除应用数据并重装 %s (installed=%s apk=%s)" %
            (dev.serial, apk, installed, apk_ver or "?"))
        dev.shell("pm clear %s" % dev.pkg)
        # AppState 的唯一持久化在外部存储 profile.HowRead/<机型>/app-State.json
        # (AppState.load 只读它,内部无副本),pm clear 清不掉;不删则首启原样恢复
        # 旧配置(浏览目录/书库文件夹/远程条目),复位形同虚设——KSA 全量回归
        # FN-02/07/14/16/34 踩坑(2026-09-13)
        # IS_LOG 设备(模拟器 IS_LOG=true)用 profile.BETA,不删则 --reset 形同虚设:
        # 旧条目/旧书签全存活且凭据已被 pm clear 清掉,网络用例 401 弹回(2026-09-23 AVD 实锤)
        dev.shell("rm -rf /sdcard/HowRead/profile.HowRead /sdcard/HowRead/profile.BETA")
        ok, msg = dev.install(apk)
        if not ok:
            raise RuntimeError("--reset 重装失败: " + msg)
        dev.grant_setup()
        ensure_pro_unlocked(dev, flavor)
        push_fixtures(dev, fixtures)
        return
    heal_transient_state(dev)
    ensure_pro_unlocked(dev, flavor)
    if args.no_install:
        if apk_ver and installed and apk_ver != installed:
            log("[%s] ⚠ --no-install: 设备版本 %s ≠ 待测 APK 版本 %s（结果对应旧版本!）" %
                (dev.serial, installed, apk_ver))
        return
    if apk_ver and installed and apk_ver != installed:
        log("[%s] 设备版本 %s ≠ 待测 APK 版本 %s → 自动升级安装" %
            (dev.serial, installed, apk_ver))
        ok, msg = dev.install(apk)
        if not ok:
            raise RuntimeError("升级安装失败: " + msg)
        dev.grant_setup()
        ensure_pro_unlocked(dev, flavor)
    else:
        log("[%s] 设备版本 %s 与待测 APK 一致,跳过安装" % (dev.serial, installed))


def push_fixtures(dev, fixtures):
    for key in ("pdf", "epub", "txtbig", "txtgbk", "fb2sec", "fb2img"):
        src = fixtures[key]
        dst = fixtures["device_%s_path" % key]
        adb("-s", dev.serial, "push", src, dst, timeout=120)


# --- 2026-12-05 CI 补齐:本地 mock 服务(opds/ai),L1/L2 轮次自动起停(FN-76/77/78/79) ---
def _lan_ip():
    """设备经 WiFi 回连 PC 的局域网 IP(udp connect 不发包取路由源地址)。"""
    import socket
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))
        return s.getsockname()[0]
    except Exception:
        return "127.0.0.1"
    finally:
        s.close()


class _ToolMock(object):
    """cases.yaml <name>.{script,port} 声明的本地 mock 服务。端口已被占用视为复用。"""

    def __init__(self, script, port):
        self.script = script
        self.port = int(port)
        self.proc = None

    def alive(self):
        import socket
        try:
            socket.create_connection(("127.0.0.1", self.port), 0.5).close()
            return True
        except Exception:
            return False

    def ensure(self):
        """返回 True=本轮新启动,False=复用已有实例;失败返回 False 且 alive()=False。"""
        if self.alive():
            return False
        self.proc = subprocess.Popen([sys.executable, self.script, str(self.port)],
                                     cwd=os.path.dirname(self.script),
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(10):
            if self.alive():
                return True
            time.sleep(0.5)
        return False

    def stop(self):
        if self.proc is None:
            return
        try:
            self.proc.terminate()
            self.proc.wait(timeout=5)
        except Exception:
            try:
                self.proc.kill()
            except Exception:
                pass
        self.proc = None

def case_list(level):
    """返回 [(case_id, name, fn, extra_kwargs)]，按层级选择用例模块。"""
    if level.upper() == "L0":
        from cases.ui import tc_smoke as tc
        return [(cid, name, fn, {}) for cid, name, fn in tc.ALL]
    if level.upper() == "L1":
        from cases.ui import tc_function as tc
        return [(cid, name, fn, kw or {}) for cid, name, fn, kw in tc.ALL]
    if level.upper() == "L2":
        from cases.ui import tc_special as tc
        return [(cid, name, fn, kw or {}) for cid, name, fn, kw in tc.ALL]
    raise ValueError("未知层级 " + level)


def run_level(dev, level, apk_path, cfg, fixtures, run_dir, case_filter=None):
    version = get_version(dev)
    dev.results.append(dict(case_id="ENV", name="版本确认", status="PASS", ms=0, attempts=1,
                            layer="env", priority="-",
                            note="versionName=%s pkg=%s" % (version, dev.pkg),
                            evidence=""))
    cases = case_list(level)
    # 用例级禁用开关:cases.yaml case_meta.<ID>.enabled=false 的用例不执行(如 FN-25 外网依赖)
    meta = (cfg or {}).get("case_meta") or {}
    disabled = [c[0] for c in cases if not (meta.get(c[0]) or {}).get("enabled", True)]
    if disabled:
        log("[%s] 禁用用例(enabled=false): %s" % (dev.serial, ",".join(disabled)))
        cases = [c for c in cases if c[0] not in disabled]
    if case_filter:
        want = set(c.strip().upper() for c in case_filter.split(",") if c.strip())
        cases = [c for c in cases if c[0].upper() in want]
        log("[%s] --cases 过滤: %d 例" % (dev.serial, len(cases)))
    dev.progress_total = len(cases)
    for cid, name, fn, kw in cases:
        kw = dict(kw)
        argnames = fn.__code__.co_varnames[:fn.__code__.co_argcount]
        if "fixtures" in argnames:
            kw.setdefault("fixtures", dict(fixtures))
        if "cfg" in argnames:
            kw.setdefault("cfg", cfg)
        if cid == "SM-01":
            dev.run_case(cid, name, fn, apk_path=apk_path, **kw)
            push_fixtures(dev, fixtures)
        elif cid == "SM-04":
            kw.setdefault("pdf_path", fixtures["device_pdf_path"])
            dev.run_case(cid, name, fn, **kw)
        elif cid == "SM-05":
            kw.setdefault("epub_path", fixtures["device_epub_path"])
            dev.run_case(cid, name, fn, **kw)
        else:
            dev.run_case(cid, name, fn, **kw)
    return version


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--level", default="L0", choices=["L0", "L1", "L2"])
    ap.add_argument("--serial", action="append", help="指定设备 serial，可多次")
    ap.add_argument("--avd", action="store_true", help="使用 AVD 模拟器（UI 层）")
    ap.add_argument("--flavor", default="pro", choices=["pro", "fdroid"])
    ap.add_argument("--apk", help="显式指定 APK 路径")
    ap.add_argument("--cases", help="只跑指定用例（逗号分隔，如 FN-10,FN-12；ENV 版本确认保留）")
    ap.add_argument("--serial-exec", action="store_true", help="设备间串行执行（调试）")
    ap.add_argument("--reset", action="store_true",
                    help="轮次前 pm clear 清数据 + 重装 + 授权 + Pro 解锁 + 重推基准书（全量回归金标准；"
                         "三协议凭据需一次性重新入库，网络用例首轮多 ~3 分钟）")
    ap.add_argument("--no-install", action="store_true",
                    help="跳过安装（快速单用例调试；设备版本与待测 APK 不一致时仅告警）")
    args = ap.parse_args()
    if args.reset and args.no_install:
        ap.error("--reset 与 --no-install 互斥")

    devices_cfg = json.load(open(os.path.join(CFG_DIR, "devices.json"), encoding="utf-8"))
    cases_cfg = load_yaml(os.path.join(CFG_DIR, "cases.yaml"))

    if args.avd:
        devices = devices_cfg.get("avd_devices", [])
        if not devices:
            print("config 中未配置 avd_devices"); sys.exit(1)
        layer_tag = "ui-avd"
    else:
        devices = devices_cfg["devices"]
        layer_tag = "ui-device"
    if args.avd and devices:
        # 模拟器 serial 端口(5554/5556...)每次启动可能漂移:配置 serial 不在线时
        # 自动改绑当前在线的 emulator-*(2026-09-23,MedicineAVD 实测 5556 上线)
        # 注意必须在 --serial 过滤之前改绑,否则过滤直接把唯一设备滤空
        _, devout = adb("devices")
        online = [l.split()[0] for l in devout.splitlines()
                  if l.strip().startswith("emulator-") and l.strip().endswith("device")]
        for m in devices:
            if m.get("serial") not in online and online:
                log("[avd] 配置 serial %s 不在线,自动改绑 %s" % (m.get("serial"), online[0]))
                m["serial"] = online[0]
    if args.serial:
        devices = [d for d in devices if d["serial"] in args.serial]
    if not devices:
        print("没有匹配的设备"); sys.exit(1)

    pkg = devices_cfg["flavors"][args.flavor]["applicationId"]
    run_id = "%s_%s_%s" % (datetime.now().strftime("%Y%m%d-%H%M%S"), args.level.upper(), layer_tag)
    run_dir = os.path.join(ROOT, "results", run_id)
    os.makedirs(run_dir, exist_ok=True)
    sys.stdout = Tee(os.path.join(run_dir, "run.log"))
    with open(os.path.join(ROOT, "results", "LATEST.txt"), "w") as f:
        f.write(run_id)

    log("运行标识: %s | flavor=%s pkg=%s level=%s devices=%s" %
        (run_id, args.flavor, pkg, args.level, [d["serial"] for d in devices]))
    fixtures = devices_cfg["fixtures"]

    # --- mock 服务:opds(FN-76 内网 OPDS)/ai(FN-77/78/79 固定回复),端口已被占用则复用 ---
    mocks = []
    if args.level.upper() in ("L1", "L2"):
        ip = _lan_ip()
        for name in ("opds_mock", "ai_mock"):
            sec = cases_cfg.get(name) or {}
            script, port = sec.get("script"), sec.get("port")
            if not script or not port:
                continue
            m = _ToolMock(os.path.join(ROOT, script), port)
            started = m.ensure()
            if m.alive():
                fixtures[name + "_url"] = "http://%s:%d" % (ip, port)
                if name == "ai_mock":
                    fixtures["ai_mock_url"] = "http://%s:%d/v1" % (ip, port)
                    fixtures["ai_mock_model"] = sec.get("model", "howread-test-model")
                mocks.append(m)
                log("[mock] %s %s http://%s:%d" % (name, "started" if started else "reused", ip, port))
            else:
                log("[mock] ⚠ %s 启动失败,相关用例将按缺依赖处理" % name)
        if mocks:
            import atexit
            atexit.register(lambda: [m.stop() for m in mocks])


    def worker(meta):
        try:
            dev = Device(meta["serial"], meta, args.flavor, pkg, cases_cfg, run_dir=run_dir)
        except Exception as e:
            log("[%s] 设备不可用,本机用例记为 SKIP: %s" % (meta["serial"], e))
            return dict(serial=meta["serial"], meta=meta, flavor=args.flavor, version="offline",
                        results=[dict(case_id="ENV", name="设备连接", status="SKIP", ms=0, attempts=1,
                                      layer="env", priority="P0", note="device not online: %s" % e,
                                      evidence="")])
        dev.wake_unlock()
        abilist = dev.shell("getprop ro.product.cpu.abilist").strip()
        apk = args.apk or find_apk(args.flavor, abilist)
        if not apk:
            log("[%s] 找不到匹配 ABI(%s) 的 APK" % (meta["serial"], abilist))
            dev.results.append(dict(case_id="ENV", name="APK 选择", status="FAIL", ms=0, attempts=1,
                                    layer="env", priority="P0", note="no apk for abi " + abilist,
                                    evidence=""))
            return dict(serial=meta["serial"], meta=meta, flavor=args.flavor,
                        version="?", results=dev.results)
        log("[%s] APK: %s" % (meta["serial"], apk))
        prepare_device(dev, args.flavor, apk, args, fixtures)
        ver = run_level(dev, args.level, apk, cases_cfg, fixtures, run_dir, case_filter=args.cases)
        return dict(serial=meta["serial"], meta=meta, flavor=args.flavor, version=ver,
                    results=dev.results)

    if args.serial_exec:
        runs = [worker(m) for m in devices]
    else:
        with ThreadPoolExecutor(max_workers=len(devices)) as ex:
            runs = list(ex.map(worker, devices))

    report_path = write_report(runs, os.path.join(run_dir, "report.md"),
                               meta=dict(run_id=run_id, level=args.level, flavor=args.flavor))
    total = sum(len(r["results"]) for r in runs)
    npass = sum(1 for r in runs for c in r["results"] if c["status"] == "PASS")
    nskip = sum(1 for r in runs for c in r["results"] if c["status"] == "SKIP")
    nfail = total - npass - nskip
    log("报告: %s" % report_path)
    log("结果: %d PASS / %d FAIL / %d SKIP（共 %d）" % (npass, nfail, nskip, total))
    sys.exit(0 if nfail == 0 else 2)


if __name__ == "__main__":
    main()
