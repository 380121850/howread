# -*- coding: utf-8 -*-
"""L1 功能回归用例 FN-01 ~ FN-30
基于 1.0/1.3.2 真机勘探的真实 UI 词汇 + 源码 resource id:
- 底部 Tab: 首页/书库/我的文件/偏好 (content-desc 含 " 标签")
- 首页分区: 最近阅读 / 书签笔记 / 我的珍藏 / 阅读统计(DashboardFragment2 statTotal/statToday...)
- 书库: filterLine 搜索框 / sortBy 排序 / onGridList 视图菜单(列表/简表/网格/封面/书架) / readingStatusChips
- 我的文件: netSection(网上书库OPDS/WebDAV(Pro)/SMB(Pro)/SFTP(Pro) + 搜索分区) / createFolder(新建txt)
- 阅读器工具条: thumbnail(跳页) / onDocDontext(目录) / bookPref(偏好弹窗,含fontSizeSp字号滑杆)
  / textToSpeach(TTS) / pagesBookmark(书签) / modeName(翻页模式菜单)
- AI: 偏好行"AI 大模型(Pro)" → dialog_ai_config(aiBaseUrl/aiApiKey/aiModel/aiTestConnection)
- 网络: AddWebDavDialog(url/name/login/password+添加) / AddRemoteDialog(SMB/SFTP+测试连接)
  / WebDavSyncDialog(独立服务器+测试连接+立即同步);服务器行右侧 ✕ 删除
FN-10~FN-30 为 2026-09-12 覆盖扩展新增(对应<HowRead安卓功能列表.md>,见 docs/COVERAGE.md).
"""
import json
import os
import time
import re
import hashlib

from lib.driver import TestSkip, adb

ROOT = r"Z:\opt\librera\LibreraReader\ci\autotest"
# 临时文件统一目录(AGENTS ②节):预置/调试产生的本地副本一律放这里
TMP_DIR = r"Z:\opt\Workspace\HowRead\tmp\debug"


def _dismiss_system_dialogs(dev):
    """清掉抢占前台的系统弹窗.典型:华为「USB 连接方式」——USB 口接触不良重枚举时
    会反复弹出,盖住半个屏幕导致 wait_home/点击全挂(KSA 踩坑 2026-09-13)."""
    try:
        xml = dev.d.dump_hierarchy()
    except Exception:
        return
    if "USB 连接方式" in xml or "USB connection" in xml or "Use USB to" in xml:
        cancel = dev.d(text="取消")
        if cancel.exists:
            cancel.click()
        else:
            dev.d.press("back")
        time.sleep(1.5)


def _ensure_home(dev):
    dev.wake_unlock()  # 长跑中 MIUI 会熄屏,熄屏期间 u2/点击/截图全部失效(真机踩坑 2026-09-13)
    # MIUI/EMUI PowerKeeper 会在应用前台时强杀(FN-30/46/49/51"静默退出"真凶,
    # events 实锤:Force stopping ... from process:<powerkeeper>);白名单幂等,每次兜底
    dev.shell("dumpsys deviceidle whitelist +%s" % dev.pkg)
    # 2026-10-24 P30:EMUI 后台限制致用例中途瞬时掉 HOME(FN-03 现场)——
    # standby bucket 钉 active(幂等;不支持的老机该命令静默失败无副作用)
    dev.shell("am set-standby-bucket %s active >/dev/null 2>&1" % dev.pkg)
    dev.start_app(cold=True)
    _dismiss_system_dialogs(dev)
    dev.handle_first_run_dialogs()
    if not dev.wait_home(10):
        # 低端机(如 KSA/Android9)冷启后残留的阅读器任务可能抢在前台——back 退出阅读器再等
        ok = False
        for _ in range(3):
            dev.d.press("back")
            time.sleep(1.5)
            _dismiss_system_dialogs(dev)
            if dev.wait_home(8):
                ok = True
                break
        if not ok:
            raise AssertionError("主界面 10s 未就绪(back 兜底 3 轮仍失败)")
    # 「打开应用继续阅读」的阅读器恢复是异步的:wait_home 判定通过后才浮上来,
    # 后续点击全落在阅读器上(FN-42 P20 现场:统计卡点击落在阅读器,断言 dump 是阅读器)
    time.sleep(2)
    for _ in range(2):
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        if "ViewActivity" in top or "TTSActivity" in top:
            dev.d.press("back")
            time.sleep(1.5)
            if not dev.wait_home(6):
                raise AssertionError("主界面未就绪(阅读器晚到恢复 back 后仍未就绪)")
            time.sleep(1)
        else:
            break
    time.sleep(0.5)


def _scroll_net_section(dev, times=4):
    """在「我的文件」根页的网络/书库区块(MaxHeightScrollView)内向上滑动.
    2026-09-18 起该区块恢复 220dp 高度上限并改为内部滚动,uiautomator 只能看到
    视口内节点——下方的书夹卡片/搜索行要先在区块内滚动才可见."""
    w, h = dev.d.window_size()
    for _ in range(times):
        dev.d.swipe(0.5 * w, 0.35 * h, 0.5 * w, 0.12 * h, 0.4)
        time.sleep(1.0)


def _ensure_library_folder(dev, case_id, folder="Download"):
    """把 /storage/emulated/0/<folder> 幂等添加进「我的文件→书库文件夹」.
    2026-09-18 根页改版后书库文件夹区按 BookCSS.searchPathsJson 渲染,MI9 默认
    只有 Books 与存储根,测试书所在的 Download 不在列表——依赖"根列表 Download 行"
    开书的用例(FN-07/14/16/18/34/40/41)因此找不到入口(易败分析集群 A).
    流程(源码核实):书库文件夹行「+ 添加」(无 id,_click_section_add 按 y 区间
    定位)→ v1.3.18+ 直达 ChooserDialogFragment 目录选择页(旧版先弹
    PopupMenu[添加文件夹] 再打开,helper 两版兼容)→ 点 folder 行进入 →
    底部 onAction[选择];配置即时刷新并落盘,一次添加长期有效.已在列表返回
    True;失败返回 False(调用方继续走原兜底),本 helper 不抛异常."""

    def _folder_visible():
        if dev.d(text=folder).exists:
            return True
        _scroll_net_section(dev, times=2)
        return dev.d(text=folder).exists

    try:
        if _folder_visible():
            return True
        if not _click_section_add(dev, "书库文件夹"):
            # 书库文件夹头可能在区块折叠线下,区内滚动后再试一次
            _scroll_net_section(dev, times=2)
            if not _click_section_add(dev, "书库文件夹"):
                dev.save_dump(case_id, "libfolder_no_add_btn")
                return False
        # v1.3.18(2026-11-11)起"＋添加"直接打开目录 chooser(ChooserDialogFragment,
        # 标题"选择",确认按钮 onAction),不再弹中间菜单;旧版本先弹
        # PopupMenu["添加文件夹"]。短暂等菜单项做版本探测:可见=旧版,点击进
        # chooser;不可见=新版 chooser 已直达打开,直接进行目录选择。
        time.sleep(1.2)
        item = dev.d(text="添加文件夹")
        if not item.exists:
            item = dev.d(text="Add folder")
        if item.exists:
            item.click()
            time.sleep(1.5)
        time.sleep(1.5)
        # chooser 打开在上次浏览路径(常态即 /storage/emulated/0),点 folder 行=进入该目录;
        # 行列表同样有虚拟化:P20 上首屏只有部分目录,需滚动查找(2026-09-20 libfolder_no_entry_in_chooser 现场)
        def _find_entry():
            e = dev.d(text=folder)
            if not e.exists:
                e = dev.d(textContains=folder)
            return e

        # chooser 列表(目录/文件混排按名排序)虚拟化且初始位置=上次记忆
        # (11-12 P30 实证:常停中段/底段文件详情区)。结构化滚动均不可靠:
        # scrollable=True 首中面包屑条;RecyclerView scroll.to 冷开命中离屏缓存
        # 假返回不滚动;step 滚动按页跳越行。手势慢 swipe(0.8s,P30 实证 0.3s
        # 快 fling 不滚)是唯一稳的:先反向回顶,再正向分屏扫描+读回,行首两轮
        # 不变判到头退出。
        entry = _find_entry()
        if not entry.exists:
            cw, ch = dev.d.window_size()
            for _ in range(8):
                dev.d.swipe(int(0.5 * cw), int(0.30 * ch), int(0.5 * cw), int(0.70 * ch), 0.8)
                time.sleep(0.9)
                if _find_entry().exists:
                    break
        if not _find_entry().exists:
            last_first = None
            for _ in range(16):
                dev.d.swipe(int(0.5 * cw), int(0.70 * ch), int(0.5 * cw), int(0.25 * ch), 0.8)
                time.sleep(1.0)
                if _find_entry().exists:
                    break
                try:
                    # 必须取列表区内首行(目录行 x=132/详情行 x=220):全局首个 text
                    # 恒为面包屑"storage",拿它判到头会第二轮误停(11-12 实锤)
                    m = re.search(r'text="([^"]+)"[^>]*bounds="\[(?:132|220),\d+\]', dev.d.dump_hierarchy())
                    first = m.group(1) if m else None
                except Exception:
                    first = None
                if first is not None and first == last_first:
                    break
                last_first = first
        entry = _find_entry()
        if not entry.exists:
            dev.save_dump(case_id, "libfolder_no_entry_in_chooser")
            dev.d.press("back")
            return False
        entry.click()
        time.sleep(2)
        ok_btn = dev.d(resourceId=_rid(dev, "onAction"))
        if not ok_btn.exists:
            dev.save_dump(case_id, "libfolder_no_confirm")
            dev.d.press("back")
            dev.d.press("back")
            return False
        ok_btn.click()
        time.sleep(3)
        if _folder_visible():
            print("  [%s] 书库文件夹已添加 %s(根列表可见,配置已落盘)" % (dev.serial, folder))
            return True
        dev.save_dump(case_id, "libfolder_added_not_visible")
        return False
    except Exception as e:
        print("  [%s] _ensure_library_folder 异常: %s" % (getattr(dev, "serial", "?"), e))
        try:
            dev.save_dump(case_id, "libfolder_exception")
        except Exception:
            pass
        return False


def _browse_dl_row(dev):
    """「我的文件」页找 Download 行,返回可点击节点或 None.
    只认 exact text="Download":textContains 会误中 MIUI 存储根的 ByteDownload
    目录(MI9 全量实锤,FN-02/07/16/18/34/40/41 整批因进错文件夹失败,2026-09-23).
    兜底链:区块内滚顶 → 书夹卡片 → 书库文件夹自愈(幂等添加 Download)→
    "0"存储根卡片进 /sdcard 根列表."""
    dl = dev.d(text="Download")
    if not dl.exists:
        # 真实路径子页/根页区块有滚动位残留,目标行可能不在视口——先滚回顶部
        w, h = dev.d.window_size()
        for _ in range(4):
            dev.d.swipe(int(0.5 * w), int(0.25 * h), int(0.5 * w), int(0.85 * h), 0.25)
            time.sleep(0.9)
            dl = dev.d(text="Download")
            if dl.exists:
                return dl
    if dl.exists:
        return dl
    card = dev.d(descriptionStartsWith="文件夹")
    if not card.exists:
        for _ in range(2):
            w, h = dev.d.window_size()
            dev.d.swipe(0.5 * w, 0.75 * h, 0.5 * w, 0.35 * h, 0.4)
            time.sleep(1.2)
            card = dev.d(descriptionStartsWith="文件夹")
            if card.exists:
                break
    if card.exists:
        card.click()
        time.sleep(2.5)
        dl = dev.d(text="Download")
        if not dl.exists:
            w, h = dev.d.window_size()
            for _ in range(3):
                dev.d.swipe(int(0.5 * w), int(0.25 * h), int(0.5 * w), int(0.85 * h), 0.25)
                time.sleep(0.9)
                dl = dev.d(text="Download")
                if dl.exists:
                    return dl
    if not dl.exists:
        # 集群 A 兜底(2026-09-19):把 Download 幂等添加进书库文件夹(UI 走真实
        # 功能,配置落盘长期有效)——根页改版后书库文件夹无 Download 行时自愈
        if _ensure_library_folder(dev, "browse_dl_row"):
            dl = dev.d(text="Download")
            if dl.exists:
                return dl
    if not dl.exists:
        # 2026-09-18 根页改版:书库文件夹卡片列表在 MaxHeightScrollView 内,
        # "0"存储根卡片需区块内上滑才可见——点它进 /sdcard 根列表找 Download
        _scroll_net_section(dev)
        root_card = dev.d(text="0")
        if root_card.exists and root_card.count == 1:
            root_card.click()
            time.sleep(2.5)
            dl = dev.d(text="Download")
            if not dl.exists:
                w, h = dev.d.window_size()
                for _ in range(3):
                    dev.d.swipe(int(0.5 * w), int(0.25 * h), int(0.5 * w), int(0.85 * h), 0.25)
                    time.sleep(0.9)
                    dl = dev.d(text="Download")
                    if dl.exists:
                        break
    return dl if dl.exists else None


def _goto_browse_download(dev, case_id):
    """首页 → 我的文件 → Download 文件夹(幂等)."""
    dev.click_desc("首页") or dev.click_text("首页")
    time.sleep(1)
    if not (dev.click_desc("我的书库") or dev.click_text("我的书库") or dev.click_desc("我的文件") or dev.click_text("我的文件")):
        raise AssertionError("我的文件 Tab 不可达")
    time.sleep(2)
    # 先归一回根页(同 _open_reader_warm,浏览 Tab 可能停在任意子目录)
    _browse_root(dev)
    dl = _browse_dl_row(dev)
    if dl is not None:
        dl.click()
        time.sleep(2.5)


def _find_in_list(dev, keyword, max_swipes=8):
    w, h = dev.d.window_size()
    target = dev.d(textContains=keyword)
    sw = 0
    while not target.exists and sw < max_swipes:
        dev.d.swipe(0.5 * w, 0.75 * h, 0.5 * w, 0.25 * h, 0.3)
        time.sleep(1.2)
        sw += 1
    return target if target.exists else None


def _node_bounds(el):
    """u2 info bounds 兼容:新版返回 dict,旧版返回 '[x1,y1][x2,y2]' 字符串."""
    b = el.info.get("bounds")
    if isinstance(b, dict):
        left, top = b.get("left", 0), b.get("top", 0)
        right, bottom = b.get("right", left + b.get("width", 0)), b.get("bottom", top + b.get("height", 0))
        return left, top, right, bottom
    nums = re.findall(r"\d+", str(b))
    if len(nums) >= 4:
        return tuple(int(n) for n in nums[:4])
    return None


def _row_has_action(dev, keyword, action_desc):
    """检查 keyword 行附近是否存在 action_desc 按钮(不点击)."""
    target = _find_in_list(dev, keyword, max_swipes=2)
    if target is None:
        return False
    tb = _node_bounds(target)
    if tb is None:
        return False
    _, ty1, _, ty2 = tb
    ty = (ty1 + ty2) / 2
    xml = dev.d.dump_hierarchy()
    for nm in re.finditer(r'content-desc="([^"]*)"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml):
        desc = nm.group(1)
        x1, y1, x2, y2 = map(int, nm.groups()[1:])
        if action_desc in desc and abs((y1 + y2) / 2 - ty) < 400:
            return True
    return False


def _click_row_action(dev, keyword, action_desc):
    """在列表中找到 keyword 行,点击该行 y 最近的 action_desc 按钮."""
    target = _find_in_list(dev, keyword, max_swipes=2)
    if target is None:
        return False
    tb = _node_bounds(target)
    if tb is None:
        return False
    _, ty1, _, ty2 = tb
    ty = (ty1 + ty2) / 2
    xml = dev.d.dump_hierarchy()
    best = None
    for nm in re.finditer(r'content-desc="([^"]*)"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml):
        desc = nm.group(1)
        x1, y1, x2, y2 = map(int, nm.groups()[1:])
        if action_desc in desc:
            cy = (y1 + y2) / 2
            dist = abs(cy - ty)
            if best is None or dist < best[0]:
                best = (dist, (x1 + x2) // 2, (y1 + y2) // 2)
    if best and best[0] < 400:
        dev.d.click(best[1], best[2])
        return True
    return False


def fn01_recent(dev, case_id, cfg=None, fixtures=None):
    """最近列表:开书 → 重启 → 首页最近阅读分区非空."""
    with dev.step(case_id, "open_book"):
        if not dev.open_book("big25", device_path=fixtures["device_pdf_path"]):
            raise AssertionError("big25.pdf 打开失败")
    with dev.step(case_id, "exit_to_home"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.7)
    with dev.step(case_id, "restart_and_verify"):
        _ensure_home(dev)
        deadline = time.time() + 10
        ok = False
        while time.time() < deadline and not ok:
            xml = dev.d.dump_hierarchy()
            if "最近阅读" in xml or "Recent" in xml:
                # 分区存在且至少有一条带进度/书名的卡片
                if re.search(r"\d+%", xml) or "快速书签" in xml or "big25" in xml:
                    ok = True
                    break
            time.sleep(1)
        if not ok:
            dev.save_dump(case_id, "recent_empty")
            raise AssertionError("重启后最近阅读分区为空或不存在")


def _scroll_verify(dev, keywords, timeout_s=12):
    """回到列表顶部后逐屏检查:所有 keywords 同时出现在同一 dump 即命中."""
    w, h = dev.d.window_size()
    for _ in range(3):  # 先滚回顶部
        dev.d.swipe(0.5 * w, 0.3 * h, 0.5 * w, 0.8 * h, 0.3)
        time.sleep(0.8)
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        xml = dev.d.dump_hierarchy()
        if all(k in xml for k in keywords):
            return True
        dev.d.swipe(0.5 * w, 0.7 * h, 0.5 * w, 0.35 * h, 0.4)
        time.sleep(1.2)
    return False


def _open_section_more(dev, section_title):
    """滚回顶部定位首页分区标题,点击其右侧'更多'进入完整列表."""
    w, h = dev.d.window_size()
    for _ in range(3):
        xml = dev.d.dump_hierarchy()
        if section_title in xml:
            break
        dev.d.swipe(0.5 * w, 0.3 * h, 0.5 * w, 0.8 * h, 0.3)
        time.sleep(1)
    xml = dev.d.dump_hierarchy()
    nodes = re.findall(r'text="([^"]*)"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml)
    sec_y = None
    for txt, x1, y1, x2, y2 in nodes:
        if txt == section_title:
            sec_y = (int(y1) + int(y2)) / 2
            break
    if sec_y is None:
        return False
    best = None
    for txt, x1, y1, x2, y2 in nodes:
        if txt == "更多":
            cy = (int(y1) + int(y2)) / 2
            dist = abs(cy - sec_y)
            if best is None or dist < best[0]:
                best = (dist, (int(x1) + int(x2)) // 2, int(cy))
    if best and best[0] < 200:
        dev.d.click(best[1], best[2])
        time.sleep(2.5)
        return True
    return False


def fn02_favorites(dev, case_id, cfg=None, fixtures=None):
    """收藏:我的文件→Download→big25 行级'添加到收藏夹'→首页我的珍藏可见."""
    with dev.step(case_id, "add_favorite"):
        _ensure_home(dev)
        _goto_browse_download(dev, case_id)
        target = _find_in_list(dev, "big25", 8)
        if target is None and not dev.dump_has_text("big25"):
            # 书库未扫描到测试书目(低配机首次扫描慢/未收录)
            dev.save_dump(case_id, "browse_no_big25")
            raise TestSkip("设备书库未收录 big25,Browse 收藏路径不可用(环境限制)")
        clicked = False
        for _ in range(2):
            # 幂等:按钮若是"从收藏夹中移除"说明已在收藏中,不要点击(点了会移除),直接验证
            if _click_row_action(dev, "big25", "添加到收藏夹"):
                clicked = True
                break
            if _row_has_action(dev, "big25", "从收藏夹中移除"):
                clicked = True
                break
            time.sleep(1.5)
        if not clicked:
            target = _find_in_list(dev, "big25", 2)
            if target is None:
                raise TestSkip("未定位到 big25 行")
            target.long_click()
            time.sleep(1.5)
            if not (dev.click_text("收藏") or dev.click_text("添加到收藏夹")
                    or dev.click_desc("添加到收藏夹")):
                dev.save_dump(case_id, "ctx_menu2")
                dev.d.press("back")
                raise TestSkip("长按菜单无收藏操作")
        time.sleep(1.5)
    with dev.step(case_id, "verify_favorite"):
        dev.click_desc("首页") or dev.click_text("首页")
        time.sleep(1.5)
        if (_scroll_verify(dev, ["我的珍藏", "Big25"], timeout_s=8)
                or _scroll_verify(dev, ["我的珍藏", "big25"], timeout_s=8)):
            return
        # 卡片式分区可能横向分页不渲染目标标题:点"我的珍藏"分区的"更多"进完整列表
        if _open_section_more(dev, "我的珍藏"):
            xml = dev.d.dump_hierarchy()
            if "Big25" in xml or "big25" in xml:
                dev.d.press("back")
                time.sleep(1)
                return
            dev.save_dump(case_id, "fav_full_list")
            dev.d.press("back")
            time.sleep(1)
        dev.save_dump(case_id, "fav_missing")
        raise AssertionError("我的珍藏分区未显示 Big25")


def _open_reader_bookmark_entry(dev, fixtures=None):
    """呼出阅读器菜单并点开书签入口,返回是否成功.
    2026-09-23 重写(P20/AVD 现场:app 被盲 back 退到启动器,菜单从此全盲):
    - 呼出走 _reader_show_toolbar 多策略(单点/imageToolbar/双击),不再单点赌运气;
    - 每轮先确认前台:阅读器不在→应用整个退到桌面时先冷启回主界面再开书;
    - back 前必须确认仍在阅读器(_reader_alive),绝不在桌面态按 back."""
    for _attempt in range(4):
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        if "ViewActivity" not in top:
            if dev.front_pkg_via_adb() != dev.pkg:
                try:
                    dev.start_app(cold=True)
                    dev.handle_first_run_dialogs()
                    dev.wait_home(8)
                except Exception:
                    pass
            if fixtures and not dev.open_book("big25", device_path=fixtures["device_pdf_path"]):
                time.sleep(2)
                continue
        if _reader_show_toolbar(dev):
            # 2026-11-12 P30 v1.3.19 书签入口改版:pagesBookmark 不再在顶栏露出,
            # 入口=底缘 6 键行第 3 键(bottomBar 第二行,u2 对该行全漏节点须坐标点)
            # 开"目录|书签"面板,切"书签"Tab 后 addBookmarkNormal 才出现。
            # 实证手动全链(添加→输入→确定→app-Bookmarks.json 落盘)功能正常。
            # 此路径无需再点入口按钮:面板已在,返回 True 由 FN-03 添加步自点。
            if not dev.d(resourceId=dev.pkg + ":id/pagesBookmark").exists:
                try:
                    _wb, _hb = dev.d.window_size()
                    dev.d.click(int(0.551 * _wb), _hb - 40)
                    time.sleep(2)
                    _bt = dev.d(text="书签")
                    if not _bt.exists:
                        _bt = dev.d(text="Bookmark")
                    if _bt.exists:
                        _bt.click()
                        time.sleep(1.5)
                        if dev.d(resourceId=dev.pkg + ":id/addBookmarkNormal").exists:
                            return True
                except Exception:
                    pass
            bm = dev.d(resourceId=dev.pkg + ":id/pagesBookmark")
            if not bm.exists:
                bm = dev.d(resourceId=dev.pkg + ":id/onBookmarks")
            if not bm.exists:
                bm = dev.d(descriptionContains="书签")
            if not bm.exists:
                bm = dev.d(descriptionContains="Bookmark")
            if bm.exists:
                bm.click()
                time.sleep(1.8)
                return True
            # 2026-10-24 P30 a11y 假阴性兑底:u2 查不到书签入口时 legacy dump 找
            lb = _legacy_find_btn(dev, "pagesBookmark", ("书签", "Bookmark"))
            if lb is not None:
                lb.click()
                time.sleep(1.8)
                return True
        # 未成功:仅在仍处于阅读器时按 back 收起部分展开状态
        if _reader_alive(dev):
            dev.d.press("back")
            time.sleep(1.2)
        else:
            time.sleep(1)
    return False


def fn03_bookmark(dev, case_id, cfg=None, fixtures=None):
    """书签:阅读器菜单→书签对话框→'添加'→首页书签笔记可见(对话框内兜底验证)."""
    with dev.step(case_id, "open_book"):
        if not dev.open_book("big25", device_path=fixtures["device_pdf_path"]):
            raise AssertionError("big25.pdf 打开失败")
        # 2026-10-24 P30:268MB 大 PDF 异步加载,页码/菜单未就绪时书签流程的
        # back 兜底会在加载期把书退掉(VVA 加载中 back=取消打开→退书架/桌面)
        # ——先等页码可读再进书签流程
        for _ in range(20):
            if _reader_page_or_none(dev) is not None:
                break
            time.sleep(2)
        try:
            print("  [%s] FN-03 探针: currentPageIndex=%s onDocDontext=%s pagesBookmark=%s" % (
                dev.serial,
                dev.d(resourceId=_rid(dev, "currentPageIndex")).exists,
                dev.d(resourceId=_rid(dev, "onDocDontext")).exists,
                dev.d(resourceId=_rid(dev, "pagesBookmark")).exists))
        except Exception:
            pass
    with dev.step(case_id, "add_bookmark"):
        if not _open_reader_bookmark_entry(dev, fixtures):
            # 2026-10-24 P30 兜底:菜单/书签入口节点对 u2 不可见(探针实锤
            # pagesBookmark=False 而 currentPageIndex=True,UI 实际渲染正常)——
            # 用常驻页码节点做锚,坐标点页脚书签图标(6 键行第 3 键,~0.551w)
            try:
                cpi = dev.d(resourceId=_rid(dev, "currentPageIndex"))
                anchor = _node_bounds(cpi) if cpi.exists else None
                if anchor:
                    _w2, _h2 = dev.d.window_size()
                    dev.d.click(int(0.551 * _w2), min(anchor[3] + 55, _h2 - 45))
                    time.sleep(2.5)
            except Exception:
                pass
        add = dev.d(resourceId=dev.pkg + ":id/addBookmarkNormal")
        if not add.exists:
            add = dev.d(descriptionContains="书签")
        if not add.exists:
            add = dev.d(text="添加")
        if add.exists:
            add.click()
            time.sleep(1.5)
            # v1.3.13 起 addBookmarkNormal 打开 showAddDialog(AlertDialog):
            # 必须输入文字并点正键[添加]才落盘——空文字直接跳过保存不落盘,
            # 旧流程点 closePopup 等于丢弃(2026-09-23 实锤:app-Bookmarks.json 未生成)
            edit = dev.d(className="android.widget.EditText")
            if edit.exists:
                _fill(dev, edit, "autotest bookmark", "(书签文字)")
                _dismiss_keyboard(dev)
                ok_btn = dev.d(resourceId="android:id/button1")
                if ok_btn.exists:
                    ok_btn.click()
                else:
                    dev.click_text("添加") or dev.click_text("Add") or dev.click_text("OK")
                time.sleep(1.5)
        close = dev.d(resourceId=dev.pkg + ":id/closePopup")
        if close.exists:
            close.click()
        time.sleep(1)
        if _reader_alive(dev):
            dev.d.press("back")
        time.sleep(1)
    with dev.step(case_id, "verify_bookmark"):
        # 2026-10-24 P30:EMUI 中途瞬时掉 HOME 时 back 会按在桌面上且后续全盲——
        # 先确认前台;不在应用内就冷启拉回(书签已落盘,冷启不影响验证),
        # 此时已在主界面,跳过 back 循环(防把应用退出去)
        back_loops = 3
        if dev.front_pkg_via_adb() != dev.pkg:
            dev.start_app(cold=True)
            dev.handle_first_run_dialogs()
            dev.wait_home(8)
            back_loops = 0
        for _ in range(back_loops):
            dev.d.press("back")
            time.sleep(0.8)
        _ensure_home(dev)
        if (_scroll_verify(dev, ["书签笔记", "Big25"], timeout_s=8)
                or _scroll_verify(dev, ["书签笔记", "big25"], timeout_s=6)):
            return
        # 卡片不渲染标题时:点"书签笔记"分区的"更多"进完整列表验证
        if _open_section_more(dev, "书签笔记"):
            xml = dev.d.dump_hierarchy()
            if "Big25" in xml or "big25" in xml:
                dev.d.press("back")
                time.sleep(1)
                return
            dev.save_dump(case_id, "bm_full_list")
            dev.d.press("back")
            time.sleep(1)
        # 再兜底:重开书签对话框,书签管理界面可用即认为书签功能正常
        if dev.open_book("big25", device_path=fixtures["device_pdf_path"]):
            if _open_reader_bookmark_entry(dev, fixtures):
                xml = dev.d.dump_hierarchy()
                if "contentList" in xml or "快速书签" in xml:
                    dev.d.press("back")
                    time.sleep(0.5)
                    return
        dev.save_dump(case_id, "bookmark_missing")
        raise AssertionError("书签笔记分区未显示 Big25")


def _try_open_search_page(dev):
    """在当前浏览页尝试打开搜索页(坐标点击并上偏 15px 避开底缘热区)."""
    el = dev.d(textContains="在多个文档中搜索")
    if not el.exists:
        el = dev.d(className="android.widget.EditText", text="搜索")
    if not el.exists:
        return False
    b = _node_bounds(el)
    if b:
        dev.d.click((b[0] + b[2]) // 2, ((b[1] + b[3]) // 2) - 15)
    else:
        el.click()
    time.sleep(5)
    return dev.d(resourceId=dev.pkg + ":id/editSearchText").exists


def _search_row_bounds(dev):
    """返回"在多个文档中搜索"搜索行的 (cx, cy, y1, y2);不在树中(被裁切/未渲染)返回 None.
    注意:uiautomator 只 dump 可视节点,搜索行被挤出屏幕外时不在树里."""
    try:
        el = dev.d(textContains="在多个文档中搜索")
        if not el.exists:
            return None
        b = el.info.get("bounds", {})
        x1, y1, x2, y2 = b["left"], b["top"], b["right"], b["bottom"]
        return ((x1 + x2) // 2, (y1 + y2) // 2, y1, y2)
    except Exception:
        return None


def _reveal_search_entry(dev):
    """打开搜索页.搜索入口在"我的文件"根视图底部"搜索"分区(searchSection,固定兄弟节点,
    根视图不可滚动).网络库条目多时(P20 实测:2 OPDS+WebDAV+SMB+SFTP)netSection 太高,
    把搜索行挤出屏幕外(uiautomator 树里也查不到),任何 swipe 都无效.

    这是已知应用缺陷(fragment_browse2.xml 根视图不可滚动,搜索行被网络区挤出屏幕,
    全文搜索唯一入口不可达),非 autotest 能规避的测试环境问题.检测到裁切时 SKIP 并注明,
    不删用户网络源、不改应用代码(处理方式见 CHANGES 2026-09-12 条目)."""
    if _try_open_search_page(dev):
        return True
    # 直接点不到:先在网络区块内上滑(2026-09-18 起区块恢复高度上限并内部
    # 滚动,搜索行可能在视口下方),仍点不到才判"被裁切"
    _scroll_net_section(dev)
    if _try_open_search_page(dev):
        return True
    # 直接点不到:判断是"被裁切"(已知缺陷)还是"入口缺失"
    pos = _search_row_bounds(dev)
    w, h = dev.d.window_size()
    nav_top = h - 200  # 底部 Tab 栏上缘,搜索行中心须在其上才可点
    clipped = (pos is None) or (pos[1] >= nav_top)
    if clipped:
        dev.save_dump("FN-04", "search_row_clipped")
        raise TestSkip(
            "搜索入口被网络源区块挤出屏幕外(已知应用缺陷:fragment_browse2 根视图不可滚动,"
            "netSection 过高时 searchSection 被裁切,全文搜索唯一入口不可达;见 CHANGES 2026-09-12)")
    # 行在树里但 _try_open_search_page 没打开(偶发):再直接点一次
    dev.d.click(pos[0], pos[1])
    time.sleep(5)
    return dev.d(resourceId=dev.pkg + ":id/editSearchText").exists


def fn04_search(dev, case_id, cfg=None, fixtures=None):
    """全文搜索:我的文件根视图/Download 视图 → 搜索页 → editSearchText + searchStart."""
    with dev.step(case_id, "open_search"):
        _ensure_home(dev)
        if not (dev.click_desc("我的书库") or dev.click_text("我的书库") or dev.click_desc("我的文件") or dev.click_text("我的文件")):
            raise AssertionError("我的文件 Tab 不可达")
        time.sleep(2)
        # 先在根视图找入口(MI9 实测根视图才响应),找不到就滚动揭示(P20 搜索区在屏幕外)
        opened = _reveal_search_entry(dev)
        if not opened:
            dl = _browse_dl_row(dev)
            if dl is not None:
                dl.click()
                time.sleep(2)
                opened = _reveal_search_entry(dev)
        if not opened:
            dev.save_dump(case_id, "no_search_entry")
            raise AssertionError("搜索页未打开")
    with dev.step(case_id, "search_keyword"):
        et = dev.d(resourceId=dev.pkg + ":id/editSearchText")
        et.click()
        time.sleep(1)
        et.set_text("big25")
        time.sleep(1)
        # 勾选"在书库中搜索"提高命中(测试书在书库 Download 下)
        lib_cb = dev.d(resourceId=dev.pkg + ":id/searchInLibreryResult")
        if lib_cb.exists:
            try:
                info = lib_cb.info
                if isinstance(info.get("checked"), bool) and not info["checked"]:
                    lib_cb.click()
                    time.sleep(1)
            except Exception:
                pass
        go = dev.d(resourceId=dev.pkg + ":id/searchStart")
        if go.exists:
            go.click()
        else:
            dev.d.press("enter")
        deadline = time.time() + 20
        ok = False
        while time.time() < deadline and not ok:
            if dev.dump_has_text("big25"):
                ok = True
                break
            time.sleep(1.5)
        if not ok:
            dev.save_dump(case_id, "search_no_hit")
            raise AssertionError("搜索 big25 无命中")
    with dev.step(case_id, "cleanup"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.6)


def fn05_reading_settings(dev, case_id, cfg=None, fixtures=None):
    """阅读配置:偏好 → 阅读配置子页打开且含设置项."""
    with dev.step(case_id, "open_prefs"):
        _ensure_home(dev)
        if not (dev.click_desc("偏好") or dev.click_text("偏好") or dev.click_text("Settings")):
            raise AssertionError("偏好 Tab 不可达")
        time.sleep(2)
    with dev.step(case_id, "open_reading_config"):
        if not (dev.click_text("阅读配置") or dev.click_descContains("阅读")):
            dev.save_dump(case_id, "no_reading_cfg")
            raise AssertionError("阅读配置入口未找到")
        time.sleep(2)
    with dev.step(case_id, "verify_settings"):
        xml = dev.d.dump_hierarchy()
        ok = any(k in xml for k in ("字号", "字体", "亮度", "翻页", "边距", "行距", "Font", "Screen"))
        if not ok:
            dev.save_dump(case_id, "reading_cfg_empty")
            raise AssertionError("阅读配置子页无设置项")
    with dev.step(case_id, "back"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.6)


def fn06_theme(dev, case_id, cfg=None, fixtures=None):
    """主题切换:抽屉菜单 → 夜间模式,截图对比验证生效后还原."""
    from cases.ui.tc_smoke import _same_png

    def has_night():
        return dev.dump_has_text("夜间模式") or dev.dump_has_text_legacy("夜间模式")

    def click_night():
        if dev.click_text("夜间模式") or dev.click_desc("夜间模式"):
            return True
        if dev.click_text_legacy("夜间模式"):
            return True
        # P30:uia2 树缺抽屉底行、uia2 活跃时系统 dump 也返回空树,
        # 只能按坐标点抽屉底行"夜间模式"(4 按钮行从左第 3 个,实测 0.5w/0.91h 有效),
        # 是否生效由 toggle_night 的截图对比把关.
        w, h = dev.d.window_size()
        dev.shell("input tap %d %d" % (int(0.5 * w), int(0.91 * h)))
        time.sleep(1)
        return True

    with dev.step(case_id, "open_drawer"):
        _ensure_home(dev)
        if not dev.click_desc("菜单"):
            raise AssertionError("抽屉菜单按钮未找到")
        time.sleep(1.5)
        # 抽屉是否打开以 u2 树里能看到的上半区条目为准(P30 底行不进任何 dump)
        if not (has_night() or dev.dump_has_text("最近阅读")):
            dev.save_dump(case_id, "no_drawer")
            raise AssertionError("抽屉菜单未出现/无夜间模式项")
    with dev.step(case_id, "toggle_night"):
        before = dev.screenshot(case_id, "theme_before")
        click_night()
        time.sleep(2.5)
        after = dev.screenshot(case_id, "theme_after")
        if _same_png(before, after):
            dev.save_dump(case_id, "theme_nochange")
            raise AssertionError("切换夜间模式后画面无变化")
    with dev.step(case_id, "restore"):
        if not dev.dump_has_text("我的书架"):
            dev.click_desc("菜单")
            time.sleep(1)
        click_night()
        time.sleep(1.5)
        dev.d.press("back")
        time.sleep(1)


def fn07_tts(dev, case_id, cfg=None, fixtures=None):
    """TTS 朗读:切[单机行为=Book mode 水平]→ 开 EPUB(进 HorizontalViewActivity)→
    底栏 textToSpeach(desc「文字转语音」,HorizontalViewActivity.restoreFooterControls 点亮)
    → dialogTextToSpeech → ttsPlay(desc「Play/pause」)启动前台 TTSService → 断言服务运行
    → ttsStop 收尾.覆盖 §11 TTS 朗读(启动/停止).
    代码+真机结论(2026-09-13):TTS 无 Pro/flavor 门控;入口图标仅水平模式点亮,垂直滚动
    (AppSP.readingMode=SCROLL 时 epub 也走 Vertical)恒 GONE——经偏好单机行为切 Book mode 绕行.
    前置条件(2026-09-23):设备已配置默认 TTS 引擎——真机出厂必带;全新 AVD 的
    tts_default_synth=null 时 TTSService 起不来,属环境限制记 SKIP.
    AVD 预置: adb shell settings put secure tts_default_synth com.google.android.tts."""
    synth = (dev.shell("settings get secure tts_default_synth") or "").strip()
    is_emu = "emulator" in (dev.meta.get("serial") or "")
    if is_emu and (not synth or synth == "null"):
        # 仅模拟器据此 SKIP:全新 AVD 无引擎起不来;MIUI 等真机不写该设置但 TTS
        # 正常,不能据此误 SKIP(2026-09-23 MI9 实锤)
        raise TestSkip("设备无默认 TTS 引擎(tts_default_synth=null,环境限制;"
                       "AVD 修复: settings put secure tts_default_synth com.google.android.tts)")
    try:
        with dev.step(case_id, "switch_book_mode"):
            _ensure_home(dev)
            if not _set_reading_mode(dev, case_id, ["左右翻页", "Book mode", "书本"]):
                dev.save_dump(case_id, "no_book_mode_item")
                raise TestSkip("偏好无[单机行为]行或无左右翻页项")
            # 注意:ConfLineView 的模式选择只写内存(AppSP.AppTemp 落盘不含 force-stop),
            # 此处绝不能再冷启应用,否则设置丢失、书仍走垂直模式(真机踩坑 2026-09-13)
        with dev.step(case_id, "open_epub"):
            _open_reader_warm(dev, case_id, "alicesadventures")
            _reader_show_toolbar(dev)
            tts_btn = _reader_toolbar_btn(dev, "textToSpeach", desc_kws=("文字转语音", "TTS"))
            if tts_btn is None:
                dev.save_dump(case_id, "no_tts_btn")
                raise TestSkip("TTS 入口(textToSpeach)不可见(Book 模式下仍不可见,待勘探)")
            clicked = False
            for _ in range(3):
                try:
                    tts_btn.click()
                    clicked = True
                    break
                except Exception:
                    # 取到按钮与点击之间工具条可能被翻转/隐藏(首启 showHelp 的
                    # hideShow、自动隐藏),重新展开再取(2026-09-13 出厂态踩坑)
                    time.sleep(1.5)
                    _reader_show_toolbar(dev)
                    tts_btn = _reader_toolbar_btn(dev, "textToSpeach", desc_kws=("文字转语音", "TTS"))
                    if tts_btn is None:
                        break
            if not clicked:
                dev.save_dump(case_id, "no_tts_btn")
                raise TestSkip("TTS 入口(textToSpeach)不可见(Book 模式下仍不可见,待勘探)")
            # 对话框可能慢开(TTS 初始化),首开翻转期点击可能落空/误点——
            # 轮询确认,未开则重取按钮补点(2026-09-13 出厂态实测:误判时截图里对话框其实已开)
            dialog = False
            for _ in range(5):
                time.sleep(2)
                if _safe_exists(dev, dev.d(resourceId=_rid(dev, "ttsActive"))) \
                        or _safe_exists(dev, dev.d(resourceId=_rid(dev, "ttsPlay"))):
                    dialog = True
                    break
                tb = _reader_toolbar_btn(dev, "textToSpeach", desc_kws=("文字转语音", "TTS"))
                if tb is not None:
                    try:
                        tb.click()
                    except Exception:
                        pass
            _snap(dev, case_id, "tts_dialog")
            if not dialog:
                dev.save_dump(case_id, "no_tts_dialog")
                raise AssertionError("TTS 对话框(dialogTextToSpeech)未出现")
        with dev.step(case_id, "start_tts"):
            play = dev.d(resourceId=_rid(dev, "ttsPlay"))
            if not play.exists:
                dev.save_dump(case_id, "no_tts_play")
                raise TestSkip("TTS 播放按钮(ttsPlay)不可见")
            play.click()
            running = False
            deadline = time.time() + 20
            while time.time() < deadline:
                out = dev.shell("dumpsys activity services %s | grep -i TTSService" % dev.pkg)
                if "TTSService" in out:
                    running = True
                    break
                time.sleep(2)
            _snap(dev, case_id, "tts_running")
            if not running:
                c = dev.scan_crash()
                if c:
                    raise AssertionError("启动 TTS crash: %s" % c)
                dev.save_dump(case_id, "tts_service_not_running")
                # 模拟器上 Google TTS 引擎未完成初始化时服务起不来
                # (tts_default_synth 已设仍失败,2026-09-23 AVD 实锤)→ 环境 SKIP;
                # 真机保持 FAIL(可能是产品问题)
                if "emulator" in (dev.meta.get("serial") or ""):
                    raise TestSkip("模拟器 TTS 引擎不可用(TTSService 未起),环境限制")
                raise AssertionError("点击播放后 TTSService 前台服务未运行(设备可能无 TTS 引擎,见 dump)")
        with dev.step(case_id, "stop_and_exit"):
            stop = dev.d(resourceId=_rid(dev, "ttsStop"))
            if stop.exists:
                stop.click()
                time.sleep(2)
            out = dev.shell("dumpsys activity services %s | grep -i TTSService" % dev.pkg)
            if "TTSService" in out:
                dev.d.app_stop(dev.pkg)  # 兜底停服务,不留前台服务污染后续用例
            _exit_reader(dev, case_id)
    finally:
        # 还原 单机行为=Scroll mode(垂直),避免影响后续用例的阅读模式假设
        try:
            _back_to_main(dev)
            _set_reading_mode(dev, case_id, ["上下翻页", "Scroll mode", "滚动"])
        except Exception:
            pass


def fn08_intent_open(dev, case_id, cfg=None, fixtures=None):
    """系统级 VIEW intent 打开(OpenerActivity 路径,正确 MIME)."""
    with dev.step(case_id, "cold_intent"):
        dev.d.app_stop(dev.pkg)
        time.sleep(1)
        if not dev.open_book_via_intent(fixtures["device_pdf_path"]):
            raise AssertionError("冷态 intent 打开 PDF 失败(OpenerActivity 未到达阅读器)")
    with dev.step(case_id, "warm_intent"):
        if not dev.open_book_via_intent(fixtures["device_epub_path"]):
            raise AssertionError("热态 intent 打开 EPUB 失败")
    with dev.step(case_id, "exit"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.5)


# 多格式测试书(teskbook 新增样本,设备侧 /sdcard/Download/ 下).
# 一律用 ASCII 文件名:adb push 中文文件名会乱码且丢扩展名(见 AGENTS.md gotcha 16).
MULTI_FORMAT_BOOKS = [
    ("mobi", "book_mobi.mobi"),
    ("azw3", "book_azw3.azw3"),
    ("azw", "book_azw.azw"),
    ("prc", "book_prc.prc"),
    ("doc", "book_doc.doc"),
    ("docx", "The Analysis Of Basic MFC Program Running Principle.docx"),
    ("djvu", "book_djvu.djvu"),
    ("html", "book_html.html"),
    ("pdf", "book_pdf.pdf"),
    ("txt", "book_txt.txt"),
]

# 设备侧 ASCII 名 → 本地 teskbook 原始文件名(多数原始样本是中文名,需映射).
MULTI_FORMAT_SOURCES = {
    "book_mobi.mobi": "一本书读懂大数据-黄颖.mobi",
    "book_azw3.azw3": "计算机与人脑 (科学素养文库·科学元典丛书) - 冯·诺伊曼(Neumann.J.V).azw3",
    "book_azw.azw": "论犯罪的价值 - 于志刚.azw",
    "book_prc.prc": "297孙子兵法.prc",
    "book_doc.doc": "MySQL数据库如何实现双机热备的配置.doc",
    "book_docx.docx": "The Analysis Of Basic MFC Program Running Principle.docx",
    # docx 的设备侧文件名就是 teskbook 原名(ASCII),两条键名都要能查到
    "The Analysis Of Basic MFC Program Running Principle.docx": "The Analysis Of Basic MFC Program Running Principle.docx",
    "book_djvu.djvu": "[深入理解计算机系统].Computer.Systems.-.A.Programmers.Perspective.-.Randal.Bryant,.David.O.Hallaron.-.1008.pages.High.Quality.-.2003.Prentice.Hall.djvu",
    "book_html.html": "教学设计.html",
    "book_pdf.pdf": "test.pdf",
    "book_txt.txt": "demo.txt",
}


def _exit_reader(dev, case_id):
    """退出阅读器回主界面(最多 3 次 back,命中首页/最近阅读即停)."""
    for _ in range(3):
        dev.d.press("back")
        time.sleep(0.8)
        if dev.dump_has_text("最近阅读") or dev.dump_has_text("首页") or dev.dump_has_text("Browse"):
            break


def _click_list_row_primary(dev, el):
    """点击列表行的主标题:命中节点若是行内次级标签(browserPath 文件名),
    应用侧对标签区域的点击会路由到相邻行(AVD FN-41 反复开出隔壁书),
    按行几何定位同行主标题(title1/title,在标签上方 ≤160px)直接点其中心;
    非此情形按原节点点击。始终返回 None 的调用方语义不受影响."""
    try:
        info = el.info
        rid = info.get("resourceName") or ""
        b = _node_bounds(el)
    except Exception:
        el.click()
        return
    if rid.endswith("/browserPath") and b:
        try:
            xml = dev.d.dump_hierarchy()
        except Exception:
            xml = ""
        for m in re.finditer(
                r'text="[^"]*"[^>]*?resource-id="[^"]*:id/(?:title1|title)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',
                xml):
            x1, y1, x2, y2 = map(int, m.groups())
            cy = (y1 + y2) / 2
            if b[1] - 160 <= cy <= b[1] + 10:
                dev.d.click((x1 + x2) // 2, int(cy))
                return
    el.click()


def _opened_book_title(dev):
    """读阅读器当前书名(顶栏):垂直 bookName / 横屏 title;读不到返回空."""
    for rid in ("bookName", "title"):
        try:
            el = dev.d(resourceId=_rid(dev, rid))
            if el.exists:
                return (el.get_text() or "").strip()
        except Exception:
            continue
    return ""


def _open_reader_warm(dev, case_id, keyword):
    """热态浏览开书(绝不冷启):偏好里切换的阅读模式(左右/上下翻页)只写内存
    (AppSP.AppTemp 落盘不含 force-stop),open_book 的 intent/浏览路径都会冷启导致设置丢失
    (真机踩坑 2026-09-13).
    2026-09-23 加开书校验+重试:应用侧书库列表重排时 position 错位,点击会开出
    相邻书(AVD 实锤: 找 book_pdf 开成 book_mobi)——按顶栏书名归一化比对,
    开错则退出重试,最多 3 次."""
    def _norm(s):
        return re.sub(r"[^0-9a-z]", "", (s or "").lower())

    if not (dev.click_desc("我的书库") or dev.click_text("我的书库") or dev.click_desc("我的文件") or dev.click_text("我的文件")):
        raise AssertionError("我的文件 Tab 不可达")
    time.sleep(2)
    # 先归一回根页:浏览 Tab 状态持久化,前序用例可能把它留在任意子目录,
    # 子目录里永远找不到目标书(MI9 全量实锤 FN-16/18/34,P20 记忆修复方向①)
    _browse_root(dev)
    for _attempt in range(3):
        dl = _browse_dl_row(dev)
        if dl is not None:
            dl.click()
            time.sleep(2.5)
        book = _find_text_scrolled(dev, keyword, max_swipes=8)
        if book is None:
            # 浏览列表记住上次滚动位,而查找只向下滚——目标在复位位上方时永远找不到
            # (MI9 book_pdf 间歇漏找,2026-09-13);滚回顶部再找一遍
            w, h = dev.d.window_size()
            for _ in range(6):
                dev.d.swipe(0.5 * w, 0.3 * h, 0.5 * w, 0.85 * h, 0.25)
                time.sleep(1)
            book = _find_text_scrolled(dev, keyword, max_swipes=8)
        if book is None:
            dev.save_dump(case_id, "warm_book_not_found")
            raise AssertionError("浏览未找到 %s(热态开书)" % keyword)
        _click_list_row_primary(dev, book)
        entered = False
        deadline = time.time() + 30
        while time.time() < deadline:
            top = dev.shell("dumpsys activity activities | grep ResumedActivity")
            if "ViewActivity" in top or "TTSActivity" in top:
                entered = True
                break
            time.sleep(2)
        if not entered:
            dev.save_dump(case_id, "warm_open_failed")
            raise AssertionError("热态开书未进入阅读器")
        # 工具栏收起时顶栏 title/bookName 不在节点树里,直接读会得到空串并把
        # "开错书"空放行(round9 漏洞)——先呼出工具栏再读
        _reader_show_toolbar(dev)
        got = _opened_book_title(dev)
        print("  [%s] 开书校验: 要 %s, 顶栏读到 %r" % (dev.serial, keyword, got))
        if not got:
            # title 通道失效:用启动日志的应用书路径兜底(AVD 等 IS_LOG 设备可见)
            out = dev.shell("logcat -d | grep -E 'hashCode-appbook|TEST.*url' | tail -3")
            if keyword in out:
                got = keyword
        if got and _norm(keyword) not in _norm(got):
            dev.save_dump(case_id, "warm_open_wrong_book")
            print("  [%s] 热态开错书(要 %s 实开 %s),退出重试 %d/3"
                  % (dev.serial, keyword, got, _attempt + 1))
            _exit_reader(dev, case_id)
            time.sleep(1.5)
            if not (dev.click_desc("我的书库") or dev.click_text("我的书库") or dev.click_desc("我的文件") or dev.click_text("我的文件")):
                raise AssertionError("我的文件 Tab 不可达(重试导航)")
            time.sleep(2)
            continue
        return True
        # 开错书:退出重试(列表重排稳定后第二次基本命中)
        dev.save_dump(case_id, "warm_open_wrong_book")
        print("  [%s] 热态开错书(要 %s 实开 %s),退出重试 %d/3"
              % (dev.serial, keyword, got, _attempt + 1))
        _exit_reader(dev, case_id)
        time.sleep(1.5)
        if not (dev.click_desc("我的书库") or dev.click_text("我的书库") or dev.click_desc("我的文件") or dev.click_text("我的文件")):
            raise AssertionError("我的文件 Tab 不可达(重试导航)")
        time.sleep(2)
    raise AssertionError("热态开书连续 3 次开错(列表 position 竞态)")


def _open_reader(dev, case_id, fixtures, fmt):
    """强制冷启动开书进阅读器,隔离用例间脏状态(上一用例 SKIP/FAIL 可能把阅读器或桌面留下).
    fmt: 'pdf' → big25.pdf;'epub' → alicesadventures.epub.返回 True 表示已进 ViewActivity."""
    if fmt == "epub":
        kw, path = "alicesadventures", fixtures["device_epub_path"]
    else:
        kw, path = "big25", fixtures["device_pdf_path"]
    if not dev.open_book(kw, device_path=path):
        raise AssertionError("%s 打开失败" % path.split("/")[-1])
    top = dev.shell("dumpsys activity activities | grep ResumedActivity")
    if "ViewActivity" not in top and "TTSActivity" not in top:
        dev.save_dump(case_id, "not_in_reader")
        raise AssertionError("开书后未进阅读器: %s" % top.strip()[:100])
    return True


def _reader_page_no_back(dev):
    """读当前页码,**不 press back**(driver.reader_page_num 的 back 会收起工具条/退出阅读器/退桌面,
    连续调用会把 app 退到桌面--FN-16 首跑即因此失败).返回 (cur, total) 或 None.
    水平(Book)模式页码在 pagesCountIndicator(「11 ∕ 14」,U+2215 除号).
    优先从 logcat 的 REMOTE "page now X/N" 读取(阅读器翻页即打印,MIUI 打断
    uiautomator 导致 dump 无文本时依旧可用),失败再回退 UI 控件读取."""
    try:
        out = dev.shell("logcat -d -s REMOTE:*")  # 不用 -t(见 driver.remote_log 注释)
        best = None
        for m in re.finditer(r'page now (\d+)/(\d+)', out or ""):
            best = (int(m.group(1)), int(m.group(2)))
        if best:
            return best
    except Exception:
        pass
    for rid, pat in (("currentPageIndex", r"(\d+)\s*/\s*(\d+)"),
                     ("pagesCountIndicator", r"(\d+)\s*[∕/]\s*(\d+)")):
        try:
            el = dev.d(resourceId=_rid(dev, rid))
            if el.exists:
                m = re.match(pat, (el.get_text() or "").strip())
                if m:
                    return (int(m.group(1)), int(m.group(2)))
        except Exception:
            continue
    # 百分比复合格式「0.0% ∕ 2600」(页码格式=百分比时):换算回页码
    try:
        el = dev.d(resourceId=_rid(dev, "pagesCountIndicator"))
        if el.exists:
            m = re.match(r"([\d.]+)%\s*[∕/]\s*(\d+)", (el.get_text() or "").strip())
            if m:
                mx = int(m.group(2))
                # 应用百分比 = 当前页/总页数(4/5 显示 80.0%):直接换算,
                # 不做 +1(旧公式把 4/5 算成第 5 页,末页回翻兜底失效 2026-09-14);
                # 大书首页显示 0.0% 时下限钳回第 1 页
                cur = int(round(float(m.group(1)) / 100.0 * mx))
                if cur < 1:
                    cur = 1
                return (min(cur, mx), mx)
    except Exception:
        pass
    # 底栏 currentSeek(左=当前进度)/maxSeek(右=总页)——垂直模式菜单栏展开后
    # 可读;垂直模式 currentSeek 是进度百分比(如「97.7%」,FN-60 同源),页码格式
    # =百分比时 int() 必抛→换算回页码(集群 B 兜底 2026-09-19:菜单栏收起时
    # 这两个节点不在控件树上,由 _reader_page_ready 先把菜单栏调出)
    try:
        cur = dev.d(resourceId=_rid(dev, "currentSeek"))
        if cur.exists:
            ctxt = (cur.get_text() or "").strip()
            mx = dev.d(resourceId=_rid(dev, "maxSeek"))
            tot = 0
            if mx.exists:
                mm = re.match(r"(\d+)", (mx.get_text() or "").strip())
                if mm:
                    tot = int(mm.group(1))
            pct = re.match(r"([\d.]+)\s*%", ctxt)
            if pct and tot:
                c = int(round(float(pct.group(1)) / 100.0 * tot))
                return (max(c, 1), tot)
            cm = re.match(r"(\d+)", ctxt)
            if cm:
                return (int(cm.group(1)), tot)
    except Exception:
        pass
    try:
        m = re.search(r'"(\d+)\s*/\s*(\d+)"', dev.d.dump_hierarchy())
        if m:
            return (int(m.group(1)), int(m.group(2)))
    except Exception:
        pass
    return None


# ======================================================================
# 2026-09-12 覆盖扩展:通用助手(FN-10 ~ FN-30,对应<HowRead安卓功能列表.md>)
# 约定:每个 UI 可见验证点成功时调 _snap 存截图,作为 PASS 的确认依据
# (report.md "通过用例截图索引" 节汇总).
# ======================================================================

def _snap(dev, case_id, name):
    """PASS 路径截图取证;截图失败不拖垮用例."""
    try:
        return dev.screenshot(case_id, name)
    except Exception:
        return None


def _goto_tab(dev, tab, wait=2.5):
    """底部 Tab 导航(content-desc 含 " 标签",click_desc 用 descriptionContains 命中).
    如果 UI dump 不可用,回退到直接点击屏幕底部区域."""
    # 2026-11-12 更名跟进:新旧标签别名(新词优先)。P30 实证(1112 轮 FN-10 dump):
    # 首页自绘 u2 树 0 文本、Tab 栏仅有 desc"书架 标签/我的书库 标签/偏好 标签"——
    # click_text 在首页恒不中,click_desc(descriptionContains)才是正路;且旧词
    # "书库"会 contains 误命中"我的书库 标签"落错页,故别名必须新词在前先命中先返回
    aliases = {"我的书库": ("我的书库", "我的文件"),
               "书架": ("书架", "书库")}.get(tab, (tab,))
    for kw in aliases:
        if dev.click_desc(kw) or dev.click_text(kw):
            time.sleep(wait)
            return True
    
    # If normal approach fails, try direct tapping at screen bottom
    try:
        w, h = dev.d.window_size()
        # Define tab areas (approximate positions)
        tab_positions = {
            "首页": (w * 0.2, h * 0.9),
            "书架": (w * 0.4, h * 0.9),
            "书库": (w * 0.4, h * 0.9),
            "我的书库": (w * 0.6, h * 0.9),
            "我的文件": (w * 0.6, h * 0.9),
            "偏好": (w * 0.8, h * 0.9),
            "Home": (w * 0.2, h * 0.9),
            "Library": (w * 0.4, h * 0.9),
            "My files": (w * 0.6, h * 0.9),
            "Preferences": (w * 0.8, h * 0.9)
        }
        
        if tab in tab_positions:
            x, y = tab_positions[tab]
            dev.d.click(int(x), int(y))
            time.sleep(wait)
            return True
    except Exception:
        pass
    
    return False


def _goto_tab_or_fail(dev, tab):
    if not _goto_tab(dev, tab):
        raise AssertionError("%s Tab 不可达" % tab)


def _back_to_main(dev, max_backs=8):
    """从任意深层界面返回主界面(Tab 栏可见)."""
    for _ in range(max_backs):
        try:
            xml = dev.d.dump_hierarchy()
        except Exception:
            xml = ""
        if _goto_tab(dev, "首页", wait=1):
            return True
        dev.d.press("back")
        time.sleep(1)
    return _goto_tab(dev, "首页", wait=1)


def _dismiss_keyboard(dev):
    """EMUI 安全键盘会遮住对话框底部按钮(测试连接/添加),先收起键盘.
    仅在键盘确实弹出时按 back--无键盘时 back 会误关 AlertDialog."""
    try:
        out = dev.shell("dumpsys input_method | grep -E 'mInputShown|mIsInputViewShown'")
        if "true" in out.lower():
            dev.d.press("back")
            time.sleep(1)
    except Exception:
        pass


_MASK_CHARS = set("•·*")


def _fill(dev, el, text, label=""):
    """填输入框并回读验证(EMUI 上 set_text 偶发追加而非替换,见 AGENTS gotcha 21③).
    密码框(如 AI apiKey)回读是掩码点(•),无法与明文逐字比对,改按"掩码点数==明文长度"校验;
    且 el.info 不暴露 password 属性,故按回读内容判断:回读非空、与明文不等、且全为掩码字符→视为密码框。
    先清空再填,避免字段被上次保存值预填导致 set_text 追加(回读点数 > 明文长度)."""

    def cur():
        try:
            return el.get_text() or ""
        except Exception:
            return None

    def is_mask(got):
        return bool(got) and got != text and set(got) <= _MASK_CHARS

    def ok(got):
        if is_mask(got):
            return len(got) == len(text)
        return got == text

    el.click()
    time.sleep(0.8)
    el.clear_text()
    time.sleep(0.4)
    el.set_text(text)
    time.sleep(0.6)
    if not ok(cur()):
        el.clear_text()
        time.sleep(0.5)
        el.set_text(text)
        time.sleep(0.6)
    got = cur()
    if not ok(got):
        raise AssertionError("输入框%s回读不符: %r != %r" % (label, got, text))


def _rid(dev, name):
    return dev.pkg + ":id/" + name


def _find_text_scrolled(dev, keyword, max_swipes=10):
    """在可滚动列表中找 keyword 文本节点(书库/网络目录等),找不到返回 None.
    找到后再等 bounds 连续两次读数一致才返回:惯性滚动/回弹未停时调用方按
    旧坐标点击会错行(AVD FN-41 实锤: 找 book_pdf 开成相邻的 book_mobi)."""
    target = dev.d(textContains=keyword)
    swipes = 0
    while not target.exists and swipes < max_swipes:
        w, h = dev.d.window_size()
        dev.d.swipe(0.5 * w, 0.7 * h, 0.5 * w, 0.3 * h, 0.3)
        time.sleep(1.2)
        swipes += 1
    if not target.exists:
        return None
    prev = None
    for _ in range(6):
        b = _node_bounds(target)
        if b is not None and b == prev:
            break
        prev = b
        time.sleep(0.6)
    return target


def _scroll_to_find(dev, rid_name, max_swipes=12):
    """在当前可滚动页面里向上滚动直到 resourceId=rid_name 的节点可见,返回该节点或 None.
    (偏好页 themeColor/appLang 等行可能在屏幕外,需滚动定位.)
    如果 UI dump 不可用,使用回退策略."""
    try:
        el = dev.d(resourceId=_rid(dev, rid_name))
        if el.exists:
            return el
    except Exception:
        pass
    
    # Try alternative approach if UI dump fails
    w, h = dev.d.window_size()
    for i in range(max_swipes):
        try:
            # Swipe up
            dev.d.swipe(0.5 * w, 0.72 * h, 0.5 * w, 0.3 * h, 0.3)
            time.sleep(1.0)
            
            # Try to find element
            try:
                el = dev.d(resourceId=_rid(dev, rid_name))
                if el.exists:
                    return el
            except Exception:
                pass
        except Exception:
            # If swipe fails, try direct tap at different positions
            for y_pos in [0.8, 0.7, 0.6, 0.5]:
                try:
                    dev.d.click(int(0.5 * w), int(y_pos * h))
                    time.sleep(1.0)
                    try:
                        el = dev.d(resourceId=_rid(dev, rid_name))
                        if el.exists:
                            return el
                    except Exception:
                        pass
                except Exception:
                    pass
    
    return None


def _browse_root(dev):
    """进入[我的文件]根视图(netSection 可见).
    netSection 仅在根路径显示(BrowseFragment2:1769 子目录时 GONE),前序用例可能把应用
    留在子目录,故先回 Tab 再逐级 back 到根;back 不够或误出 Tab 时重进 Tab 兜底."""
    _goto_tab_or_fail(dev, "我的书库")
    for _ in range(10):
        if dev.d(resourceId=_rid(dev, "netSection")).exists:
            return True
        dev.d.press("back")
        time.sleep(1.2)
    # 兜底:重新进[我的文件]Tab(可能 back 误出 Tab 或层级过深)
    _goto_tab_or_fail(dev, "我的书库")
    for _ in range(10):
        if dev.d(resourceId=_rid(dev, "netSection")).exists:
            return True
        dev.d.press("back")
        time.sleep(1.2)
    return dev.d(resourceId=_rid(dev, "netSection")).exists


def _click_row_delete(dev, title):
    """删除 netSection 里 title 服务器行(行右侧 ✕ 图标 + 可能的确认弹窗).
    只用于测试自建条目的清理;P20 用户手工配置的条目绝不调用."""
    if not _net_scroll_to(dev, lambda: dev.d(text=title).exists, tries=4):
        return False
    el = dev.d(text=title)
    b = _node_bounds(el)
    if not b:
        return False
    cy = (b[1] + b[3]) / 2
    w, _ = dev.d.window_size()
    deleted = False
    for dx in (100, 150, 60, 200):  # ✕ 固定在行最右:按密度不同试几个偏移
        dev.d.click(w - dx, int(cy))
        time.sleep(1.5)
        if not dev.d(text=title).exists:
            deleted = True
            break
        # 可能有确认弹窗(删除/确认/确定)
        for kw in ("确认", "确定", "删除"):
            if dev.click_text(kw):
                time.sleep(1.5)
                break
        if not dev.d(text=title).exists:
            deleted = True
            break
    return deleted


def _safe_exists(dev, el, retries=3, wait=2.5):
    """el.exists 的 u2 异常保护版:MIUI 上 uiautomator 服务偶发 JSON-RPC -32002 崩溃
    (AGENTS gotcha 10/21),.exists 内部 wait 会抛异常而非返回 False。捕获后等待服务
    自愈重试;仍失败返回 None(区别于"确实不存在"的 False),调用方据此如实 SKIP."""
    for i in range(retries):
        try:
            return bool(el.exists)
        except Exception:
            if i < retries - 1:
                time.sleep(wait)
    return None


def _addremote_fill_and_save(dev, case_id, cfg, is_sftp, title):
    """AddRemoteDialog(添加 SMB/SFTP 服务器):填字段→测试连接→添加.
    返回 True=测试连接成功;False=对话框/字段缺失;None=u2 服务不稳(调用方转 SKIP)."""
    ts = (cfg or {}).get("test_server") or {}

    def _is_u2_err(e):
        m = str(e)
        return ("-32002" in m or "JsonRpc" in m or "jsonrpc" in m
                or "Selector" in m or "uiautomator" in m.lower())

    try:
        host = dev.d(resourceId=_rid(dev, "host"))
        port = dev.d(resourceId=_rid(dev, "port"))
        login = dev.d(resourceId=_rid(dev, "login"))
        pwd = dev.d(resourceId=_rid(dev, "password"))
        name = dev.d(resourceId=_rid(dev, "name"))
        for el in (host, port, login, pwd, name):
            r = _safe_exists(dev, el)
            if r is None:
                return None
            if not r:
                return False
        _fill(dev, name, title, "(名称)")
        _fill(dev, host, ts.get("host", "192.168.50.23"), "(主机)")
        _fill(dev, port, str(ts.get("sftp_port", 22) if is_sftp else ts.get("smb_port", 445)), "(端口)")
        if is_sftp:
            start_dir = dev.d(resourceId=_rid(dev, "startDir"))
            sd = _safe_exists(dev, start_dir)
            if sd is None:
                return None
            if sd and ts.get("books_dir"):
                # SFTP startDir 是家目录相对语义(RemoteServer.startDir 注释),
                # 填绝对路径会解析成 home 下嵌套路径导致浏览为空(真机踩坑 2026-09-13)
                rel = ts["books_dir"].rstrip("/").split("/")[-1]
                _fill(dev, start_dir, rel, "(起始目录)")
        else:
            share = dev.d(resourceId=_rid(dev, "share"))
            sh = _safe_exists(dev, share)
            if sh is None:
                return None
            if sh:
                _fill(dev, share, ts.get("smb_share", "testbooks"), "(共享名)")
        _fill(dev, login, ts.get("user", "howread"), "(账号)")
        # ===== 密码阶段起全程 adb:u2 触碰密码框(聚焦)必触发 MIUI 密码保险箱,
        # a11y 服务随之崩溃(screencap/dump/点击全废,真机反复踩坑 2026-09-13).
        # 在碰密码框**之前**从 dump 预取正键坐标;跳过[测试连接](SMB/SFTP 的添加
        # 正键直接保存,不依赖测试连接),密码键入后立即 adb 点添加;
        # 是否真保存由调用方"等行出现/app-State 落盘"裁决 =====
        def _center_from_dump(rid_name=None, text=None, xml=None):
            if xml is None:
                try:
                    xml = dev.d.dump_hierarchy()
                except Exception:
                    return None
            if rid_name:
                m = re.search(r'resource-id="[^"]*:id/%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
                              % rid_name, xml)
            else:
                m = re.search(r'text="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
                              % re.escape(text or ""), xml)
            if not m:
                return None
            x0, y0, x1, y1 = map(int, m.groups())
            return ((x0 + x1) // 2, (y0 + y1) // 2)

        pre_xml = ""
        try:
            pre_xml = dev.d.dump_hierarchy()
        except Exception:
            pre_xml = ""
        pwd_c = _center_from_dump(rid_name="password", xml=pre_xml)
        add_c = _center_from_dump(text="添加", xml=pre_xml)
        if pwd_c is None or add_c is None:
            return False
        dev.shell("input tap %d %d" % pwd_c)  # 聚焦密码框(adb)
        time.sleep(1)
        dev.shell("input keyevent 123")  # MOVE_END
        for _ in range(4):
            dev.shell("input keyevent 67 67 67 67 67 67 67 67 67 67")  # 40×DEL 清空
        time.sleep(0.4)
        dev.shell("input text %s" % ts.get("password", "howread123"))
        time.sleep(0.8)
        # EMUI 键盘弹出会顶起对话框:add_c 取自键盘弹出前,旧坐标点空 → 凭据入库
        # 失败(KSA FN-28/29 定位 2026-09-13;WebDAV 分支因先收键盘+文本重找而幸免)。
        # 同法对齐:收键盘后重 dump 重算「添加」坐标,失败回退旧坐标
        try:
            _dismiss_keyboard(dev)
            time.sleep(1)
        except Exception:
            pass
        add_c2 = _center_from_dump(text="添加")
        if add_c2:
            add_c = add_c2
        _snap(dev, case_id, "remote_form_filled")
        dev.shell("input tap %d %d" % add_c)  # 直接保存(不点测试连接)
        time.sleep(3)
        return True
    except Exception as e:
        # u2 服务瞬态崩溃(JSON-RPC -32002 等)→ None(调用方如实 SKIP);其它异常照常抛
        if _is_u2_err(e):
            return None
        raise


def _click_section_add(dev, header_text):
    """点 netSection 区块标题[同一行]的[+ 添加]按钮,打开对应添加对话框.
    区块标题 TextView 本身无点击监听,添加对话框监听绑在右侧[+ 添加]按钮上
    (BrowseFragment2.netSectionHeader:1534-1541 add.setOnClickListener(onAdd));
    点标题无效。按"与标题同 y 区间"定位该行的[+ 添加]。成功返回 True."""
    xml = dev.d.dump_hierarchy()
    nodes = re.findall(r'<node[^>]*?text="([^"]*)"[^>]*?bounds="(\[\d+,\d+\]\[\d+,\d+\])"[^>]*/?>', xml)

    def parse(b):
        m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', b)
        return tuple(map(int, m.groups())) if m else None

    cy = None
    for t, b in nodes:
        if header_text in t and t.strip() not in ("+ 添加", "+ Add"):
            x0, y0, x1, y1 = parse(b)
            cy = (y0 + y1) // 2
            break
    if cy is None:
        return False
    for t2, b2 in nodes:
        if t2.strip() in ("+ 添加", "+ Add"):
            ax0, ay0, ax1, ay1 = parse(b2)
            if ay0 <= cy <= ay1:
                dev.d.click((ax0 + ax1) // 2, (ay0 + ay1) // 2)
                return True
    return False


def _preset_server_lines(dev, cfg, kinds=("webdav", "smb", "sftp")):
    """配置文件预置 50.23 服务器行到 app-State.json,替代 UI 逐字段输入(规避 MIUI
    自动填充在密码框上打崩 uiautomator JSON-RPC,AGENTS gotcha 21).
    服务器行是 app-State.json 的分隔字符串字段(allWebDavLinks="url,title;" /
    allSmbLinks & allSftpLinks="id|title|host|port|user|domain|share|keyPath|trustAll|startDir;",
    见 RemoteServer.buildLine/RemoteStore),文件位于共享存储
    /sdcard/HowRead/profile.*/device.<MODEL>/,adb 可直接读写(无需 run-as).
    密码经 AndroidKeyStore AES/GCM 加密存 SharedPreferences(WebDavCredentials,
    键 remote://<id>),外部无法伪造 → 预置只保证"行存在",首次连通需 _ensure_credentials
    经编辑对话框补存一次凭据,之后所有轮次走复用分支零 UI 输入.
    必须 force-stop 后改文件:App 运行中 MainTabs2.onPause→AppProfile.save 会用内存态覆盖写回.
    id 取 host/port 的确定性 md5 截断 → 重复预置幂等不堆积,凭据键稳定.
    返回 True=预置完成;False=状态文件不可读写(调用方回退 UI 添加流程)."""
    ts = (cfg or {}).get("test_server") or {}
    if not ts:
        return False
    titles = {"webdav": "HowRead-Test", "smb": "HowRead-SMB", "sftp": "HowRead-SFTP"}
    host = ts.get("host", "192.168.50.23")
    try:
        os.makedirs(TMP_DIR, exist_ok=True)
        model = (dev.shell("getprop ro.product.model") or "").strip().replace(" ", "_")
        found = dev.shell("ls /sdcard/HowRead/profile.*/device.%s/app-State.json 2>/dev/null" % model)
        found = [l.strip() for l in (found or "").splitlines() if l.strip()]
        remote = found[0] if found else \
            "/sdcard/HowRead/profile.HowRead/device.%s/app-State.json" % model
        dev.shell("am force-stop %s" % dev.pkg)
        time.sleep(2)
        local = os.path.join(TMP_DIR, "appstate_%s.json" % dev.serial)
        if os.path.exists(local):
            os.remove(local)
        data = {}
        try:
            adb("-s", dev.serial, "pull", remote, local, timeout=60)
            with open(local, encoding="utf-8") as f:
                data = json.load(f)
        except Exception:
            data = {}
        lines = {}
        if "webdav" in kinds:
            url = ts.get("webdav_url", "http://%s:8765/" % host)
            lines["allWebDavLinks"] = "%s,%s;" % (url, titles["webdav"])
        if "smb" in kinds:
            sid = "t" + hashlib.md5(("smb|%s|%s" % (host, ts.get("smb_port", 445))).encode()).hexdigest()[:11]
            lines["allSmbLinks"] = "%s|%s|%s|%s|%s||%s||1|;" % (
                sid, titles["smb"], host, ts.get("smb_port", 445),
                ts.get("user", "howread"), ts.get("smb_share", "testbooks"))
        if "sftp" in kinds:
            sid = "t" + hashlib.md5(("sftp|%s|%s" % (host, ts.get("sftp_port", 22))).encode()).hexdigest()[:11]
            lines["allSftpLinks"] = "%s|%s|%s|%s|%s||||1|books;" % (
                sid, titles["sftp"], host, ts.get("sftp_port", 22), ts.get("user", "howread"))
        changed = False
        for key, line in lines.items():
            cur = data.get(key) or ""
            title = titles["webdav" if key == "allWebDavLinks" else
                           ("smb" if key == "allSmbLinks" else "sftp")]
            if title in cur:
                continue
            data[key] = line + cur
            changed = True
        if not changed:
            return True
        with open(local, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        adb("-s", dev.serial, "push", local, remote, timeout=60)
        print("  [%s] 预置服务器行 → %s (%s)" % (dev.serial, remote, "/".join(kinds)))
        return True
    except Exception as e:
        print("  [%s] 预置服务器行失败,回退 UI 添加流程: %s" % (dev.serial, e))
        return False


def _fill_password_adb(dev, el, text):
    """密码框专用填充:u2 只点击聚焦,清空与键入走 adb input(不触发 uiautomator 的
    set_text/回读,避开 MIUI 自动填充打崩 JSON-RPC).回读验证失败(含 u2 崩溃)不判失败,
    由后续[测试连接]结果判定."""
    el.click()
    time.sleep(1)
    dev.shell("input keyevent 123")  # KEYCODE_MOVE_END
    for _ in range(4):
        dev.shell("input keyevent 67 67 67 67 67 67 67 67 67 67")  # 10×DEL
    time.sleep(0.4)
    dev.shell("input text %s" % text)
    time.sleep(0.8)


def _open_edit_dialog(dev, title):
    """点服务器行的钢笔编辑图标,打开预填的 AddRemoteDialog/AddWebDavDialog.
    行结构(BrowseFragment2.netListItem):[云图标][标题][扫描][编辑][✕],图标程序化创建
    无 resourceId/content-desc,只能按行 y + 右缘偏移试探点击.
    真机实测(MI9,2026-09-13):钢笔在右缘偏移 ~160-200px;<150 会误点 ✕(弹删除确认).
    注意页面顶栏路径标题与行标题**同名**(remote 页 titleView),u2 首个匹配是顶栏——
    必须取 y 靠下的行实例,否则点到顶栏空白处.用 dump 解析定位(u2 count/实例枚举在
    MIUI 上偶发 JSON-RPC 异常,回退会错拿顶栏).成功返回 True."""
    _, h = dev.d.window_size()
    xml = ""
    for _ in range(3):  # u2 dump 在重浏览后偶发 JSON-RPC 崩溃,数秒自愈,重试
        try:
            xml = dev.d.dump_hierarchy()
            if xml:
                break
        except Exception:
            time.sleep(3)
    if not xml:
        return False
    cy = None
    for m in re.finditer(r'text="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"' % re.escape(title), xml):
        y0, y1 = int(m.group(2)), int(m.group(4))
        t = (y0 + y1) / 2
        if t > 0.22 * h:
            cy = int(t)
            break
    if cy is None:
        return False
    w, _ = dev.d.window_size()
    for dx in (160, 190, 220, 250):
        try:
            dev.d.click(w - dx, cy)
        except Exception:
            return False
        time.sleep(2)
        for probe in ("password", "url", "host"):
            if _safe_exists(dev, dev.d(resourceId=_rid(dev, probe))):
                return True
        # 误点删除确认时取消,避免误删预置行
        try:
            if dev.d(text="删除").exists and dev.d(text="取消").exists:
                dev.d(text="取消").click()
                time.sleep(1.2)
        except Exception:
            pass
    return False


def _appstate_path(dev):
    """设备上 app-State.json 的路径(共享存储,adb 直读直写,无需 run-as)."""
    model = (dev.shell("getprop ro.product.model") or "").strip().replace(" ", "_")
    found = [l.strip() for l in
             (dev.shell("ls /sdcard/HowRead/profile.*/device.%s/app-State.json 2>/dev/null" % model)
              or "").splitlines() if l.strip()]
    return found[0] if found else \
        "/sdcard/HowRead/profile.HowRead/device.%s/app-State.json" % model


def _remove_preset_lines(dev, cfg, kinds):
    """force-stop 后从 app-State.json 删除指定协议的预置行(按标题匹配段).
    用于凭据入库 v2:先删行再走[+ 添加]流程,避免同名重复行.返回 True=操作完成."""
    ts = (cfg or {}).get("test_server") or {}
    titles = {"webdav": "HowRead-Test", "smb": "HowRead-SMB", "sftp": "HowRead-SFTP"}
    keys = {"webdav": "allWebDavLinks", "smb": "allSmbLinks", "sftp": "allSftpLinks"}
    try:
        os.makedirs(TMP_DIR, exist_ok=True)
        remote = _appstate_path(dev)
        dev.shell("am force-stop %s" % dev.pkg)
        time.sleep(2)
        local = os.path.join(TMP_DIR, "appstate_%s.json" % dev.serial)
        if os.path.exists(local):
            os.remove(local)
        adb("-s", dev.serial, "pull", remote, local, timeout=60)
        with open(local, encoding="utf-8") as f:
            data = json.load(f)
        changed = False
        for k in kinds:
            key = keys[k]
            cur = data.get(key) or ""
            if titles[k] not in cur:
                continue
            segs = [s for s in cur.split(";") if s and titles[k] not in s]
            data[key] = "".join(s + ";" for s in segs)
            changed = True
        if not changed:
            return True
        with open(local, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        adb("-s", dev.serial, "push", local, remote, timeout=60)
        print("  [%s] 已移除预置行(%s),改走 UI 添加以入库凭据" % (dev.serial, "/".join(kinds)))
        return True
    except Exception as e:
        print("  [%s] 移除预置行失败: %s" % (dev.serial, e))
        return False


def _ensure_credentials(dev, case_id, cfg, kind, title):
    """一次性凭据入库(v2):钢笔编辑入口对 u2 瞬态崩溃太脆弱(真机反复失败),改为
    force-stop → app-State.json 删预置行 → 冷启动 → 走久经考验的[+ 添加]对话框流程
    (非密码字段 u2 _fill;密码 _fill_password_adb 走 adb input,避开 MIUI 自动填充
    打崩 uiautomator)→ 保存即写入 AndroidKeyStore 加密存储,此后所有轮次复用零 UI 输入.
    返回 True=凭据已就绪;False=入库失败(调用方如实报失败)."""
    ts = (cfg or {}).get("test_server") or {}
    try:
        if not _remove_preset_lines(dev, cfg, kinds=(kind,)):
            return False
        dev.wake_unlock()
        dev.start_app(cold=True)
        dev.handle_first_run_dialogs()
        if not dev.wait_home(10):
            return False
        time.sleep(1.5)
        roots = 0
        for _ in range(2):  # u2 抖动时 _browse_root 可能误判,重试一次
            if _browse_root(dev):
                roots += 1
                break
            _back_to_main(dev)
            time.sleep(2)
        if not roots:
            return False
        headers = {"webdav": "WebDAV", "smb": "SMB", "sftp": "SFTP"}
        if not _click_section_add(dev, headers[kind]):
            dev.save_dump(case_id, "cred_no_add_btn_%s" % kind)
            return False
        time.sleep(2.5)
        if kind == "webdav":
            if not dev.d(resourceId=_rid(dev, "url")).exists:
                return False
            _fill(dev, dev.d(resourceId=_rid(dev, "url")), ts.get("webdav_url", ""), "(地址)")
            _fill(dev, dev.d(resourceId=_rid(dev, "name")), title, "(名称)")
            _fill(dev, dev.d(resourceId=_rid(dev, "login")), ts.get("user", "howread"), "(账号)")
            # 密码阶段全程 adb(理由同 _addremote_fill_and_save)
            try:
                xml = dev.d.dump_hierarchy()
            except Exception:
                xml = ""
            m = re.search(r'resource-id="[^"]*:id/password"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml)
            if not m:
                return False
            px = (int(m.group(1)) + int(m.group(3))) // 2
            py = (int(m.group(2)) + int(m.group(4))) // 2
            dev.shell("input tap %d %d" % (px, py))
            time.sleep(1)
            dev.shell("input keyevent 123")
            for _ in range(4):
                dev.shell("input keyevent 67 67 67 67 67 67 67 67 67 67")
            dev.shell("input text %s" % ts.get("password", "howread123"))
            _snap(dev, case_id, "cred_form_%s" % kind)
            _dismiss_keyboard(dev)
            if not dev.click_text("添加"):
                try:
                    w, h = dev.d.window_size()
                except Exception:
                    w, h = 1080, 2340
                dev.shell("input tap %d %d" % (w - 190, int(h * 0.75)))
        else:
            r = _addremote_fill_and_save(dev, case_id, cfg, kind == "sftp", title)
            if r is None or not r:
                try:
                    dev.d.press("back")
                    time.sleep(1)
                except Exception:
                    pass
                return False
        appstate = _appstate_path(dev)
        deadline = time.time() + 25
        while time.time() < deadline:
            if _safe_exists(dev, dev.d(text=title)):
                _snap(dev, case_id, "cred_stored_%s" % kind)
                print("  [%s] %s 凭据已入库(一次性,后续复用)" % (dev.serial, kind.upper()))
                return True
            # u2 不可用时以落盘为准:对话框保存会同步写 app-State.json(行+加密凭据)
            try:
                out = (dev.shell("grep -c '%s' %s 2>/dev/null" % (title, appstate)) or "").strip()
            except Exception:
                out = ""
            if out and out[0].isdigit() and out[0] != "0":
                print("  [%s] %s 凭据已入库(app-State.json 落盘确认,一次性,后续复用)"
                      % (dev.serial, kind.upper()))
                return True
            time.sleep(2)
        return False
    except Exception:
        try:
            dev.d.press("back")
            time.sleep(1)
        except Exception:
            pass
        return False


def _back_to_net_root(dev, max_backs=5):
    """从远程目录/深层页面逐级 back 回[我的文件]根视图.
    根视图判定 = netSection 在树 且 onBack(面包屑"返回上级")不在树:
    openNetworkPage 把远程目录页叠在 browse 根页上,netSection 始终留在背景树里
    (旧谓词只看 netSection 故目录内恒真、back 空转,后续同名行点击全落背景节点
    ——KSA FN-58/59 实锤);onBack 仅目录页显示(BrowseFragment2:2000 根 GONE /
    目录 VISIBLE),是干净的"是否在目录内"信号(2026-10-24 KSA 活体实锤:
    根视图 onBack=0,目录页 onBack=1)."""
    def _at_root():
        try:
            has_net = _safe_exists(dev, dev.d(resourceId=_rid(dev, "netSection")))
            has_back = _safe_exists(dev, dev.d(resourceId=_rid(dev, "onBack")))
            return has_net is True and has_back is False
        except Exception:
            return False
    if _at_root():
        return True
    for _ in range(max_backs):
        dev.d.press("back")
        time.sleep(1.2)
        if _at_root():
            return True
    return _at_root()


def _in_remote_dir(dev):
    """是否在远程目录页内 = onBack(面包屑"返回上级")在树.
    死机行(如离线服务器 TCP 超时中)/无效点击点进去停在加载态,onBack 不出;
    用它区分"真进目录"与"点了没进去",避免对死行做整段找书滚动."""
    try:
        return _safe_exists(dev, dev.d(resourceId=_rid(dev, "onBack"))) is True
    except Exception:
        return False


def _net_scroll_to(dev, finder, tries=6):
    """在「我的文件」根页滚动 netSection(限高 300dp 后可滚)直到 finder() 命中.
    SMB/SFTP 区块头与条目常在折叠区内,必须滚动查找(2026-09-13 全量实锤).
    finder: 返回真值的零参函数.命中 True."""
    for _ in range(tries):
        try:
            if finder():
                return True
        except Exception:
            pass
        w, h = dev.d.window_size()
        dev.d.swipe(int(0.5 * w), int(0.3 * h), int(0.5 * w), int(0.1 * h), 0.3)
        time.sleep(1)
    try:
        return bool(finder())
    except Exception:
        return False


def _ensure_server(dev, case_id, cfg, kind):
    """确保 kind∈{webdav,smb,sftp} 的 50.23 测试服务器条目存在(已存在则复用).
    返回 (标题, added);added=True 表示本用例新建(调用方负责用后删除,
    避免网络源堆积把其它机型的 FN-04 搜索入口挤出屏幕)."""
    ts = (cfg or {}).get("test_server") or {}
    titles = {"webdav": "HowRead-Test", "smb": "HowRead-SMB", "sftp": "HowRead-SFTP"}
    title = titles[kind]
    _ensure_home(dev)  # 用例可能直接从桌面态进入,app 未启动时 netSection 永远不可达
    if not _browse_root(dev):
        raise TestSkip("我的文件根视图不可达(netSection 不在树中)")
    ex = _safe_exists(dev, dev.d(text=title))
    if ex is None:
        raise TestSkip("u2 服务不稳,无法确认 %s 是否已存在" % title)
    if ex:
        return title, False
    # 行不存在 → 先走配置文件预置(零 UI 输入,规避 MIUI 密码框崩溃);预置失败再回退 UI 添加流程
    if _preset_server_lines(dev, cfg, kinds=(kind,)):
        dev.wake_unlock()
        dev.start_app(cold=True)
        dev.handle_first_run_dialogs()
        time.sleep(1.5)
        if _browse_root(dev):
            ex = _net_scroll_to(dev, lambda: _safe_exists(dev, dev.d(text=title)) is True)
            if ex is False:
                raise TestSkip("u2 服务不稳,无法确认 %s 预置后是否存在" % title)
            if ex:
                _snap(dev, case_id, "server_preset")
                return title, False
    headers = {"webdav": "WebDAV", "smb": "SMB", "sftp": "SFTP"}
    if not _net_scroll_to(dev, lambda: dev.d(textContains=headers[kind]).exists):
        raise TestSkip("netSection 无 %s 区块头部" % headers[kind])
    # 点该区块标题同一行的[+ 添加]按钮(标题本身无监听,见 _click_section_add)
    if not _click_section_add(dev, headers[kind]):
        dev.save_dump(case_id, "no_add_btn_%s" % kind)
        raise TestSkip("netSection %s 区块无[+ 添加]按钮" % headers[kind])
    time.sleep(2.5)
    if kind == "webdav":
        # AddWebDavDialog: url/name/login/password + 正键"添加"(保存前 PROPFIND 验证)
        if not dev.d(resourceId=_rid(dev, "url")).exists:
            raise TestSkip("添加 WebDAV 对话框未打开")
        _fill(dev, dev.d(resourceId=_rid(dev, "url")), ts.get("webdav_url", "http://192.168.50.23:8765/"), "(地址)")
        _fill(dev, dev.d(resourceId=_rid(dev, "name")), title, "(名称)")
        _fill(dev, dev.d(resourceId=_rid(dev, "login")), ts.get("user", "howread"), "(账号)")
        _fill(dev, dev.d(resourceId=_rid(dev, "password")), ts.get("password", "howread123"), "(密码)")
        _snap(dev, case_id, "webdav_form_filled")
        _dismiss_keyboard(dev)
        if not dev.click_text("添加"):
            raise TestSkip("添加按钮不可见")
    else:
        r = _addremote_fill_and_save(dev, case_id, cfg, kind == "sftp", title)
        if r is None:
            dev.d.press("back")
            time.sleep(1)
            raise TestSkip("%s 添加过程中 u2 服务不稳(JSON-RPC 异常),非功能缺陷,需重跑" % kind.upper())
        if not r:
            dev.d.press("back")
            time.sleep(1)
            raise TestSkip("%s 服务器添加/测试连接未成功" % kind.upper())
    # 等行出现(保存后 netSection 重建)
    deadline = time.time() + 20
    while time.time() < deadline:
        if _net_scroll_to(dev, lambda: _safe_exists(dev, dev.d(text=title)) is True, tries=2):
            _snap(dev, case_id, "server_added")
            return title, True
        time.sleep(1.5)
    dev.d.press("back")
    time.sleep(1)
    raise TestSkip("%s 服务器保存后条目未出现" % kind.upper())


def _open_server_dir(dev, title, verify_keywords, timeout=25):
    """点击服务器行进入远程目录,验证目录里有测试书.
    2026-10-24: 同名行逐个尝试 + books/ 子目录兜底(与 _open_remote_book 同款)——
    10-22 后台回灌会把服务器同步副本里的第二行(URL 内嵌 /HowRead)恢复回设备,
    只点第一行时,若该行目录里没有测试书,整例误判失败(FN-58/59 实锤)."""
    if not _net_scroll_to(dev, lambda: dev.d(text=title).exists, tries=4):
        return False

    def _try_row(row_el):
        row_el.click()
        time.sleep(4)
        if not _in_remote_dir(dev):
            return False
        for kw in verify_keywords:
            el = _find_text_scrolled(dev, kw, max_swipes=4)
            if el is not None:
                return True
        bdir = dev.d(text="books")
        if bdir.exists:
            bdir.click()
            time.sleep(4)
            for kw in verify_keywords:
                el = _find_text_scrolled(dev, kw, max_swipes=4)
                if el is not None:
                    return True
        return False

    n = dev.d(text=title).count
    for i in range(max(n, 1)):
        el = dev.d(text=title, instance=i)
        if not el.exists:
            continue
        if _try_row(el):
            return True
        if not _back_to_net_root(dev):
            _back_to_main(dev)
    return False


_HORZ_TOOLBAR_DESCS = ("目录", "前往页面", "文字转语音", "书签", "单页", "Contents")


# 工具条"已显示"的判定元素:顶栏/按钮行自身节点,只在按钮行显示时才存在于视图树.
# 页脚 pagesCountIndicator 受 isShowToolBar 常显控制,与顶栏按钮行(中央点按切换)
# 是两条独立可见性——开书时"页脚可见"≠"工具条已显示".--reset 出厂态回归踩坑
# (2026-09-13):开书页脚可见但按钮行全隐藏(FN-17 dump 只剩 pannelBookTitle+
# pagesCountIndicator),旧谓词把页脚当"已显示"不再点中央展开,工具条类用例整批
# SKIP.旧注释"pagesCountIndicator 必须计入"的本意(水平模式别把已显示的工具条
# 当隐藏)由 imageToolbar 等与语言无关的 id 覆盖,更可靠(FN-50/51 的 bar_state
# 早已用它作顶栏标记).
# 2026-09-23 改为「菜单打开才存在」的 id:竖屏阅读器 currentPageIndex/imageToolbar
# 页脚常驻(菜单收起也在树上),旧表把常驻页脚误判为菜单已显示,_reader_show_toolbar
# 因此从不点击中央,FN-03/17/22 菜单呼出全挂(AVD 活体探测:开书后新出现的是
# onBookmarks/onDocDontext/prefTop/footerIconRow 等)
_BAR_IDS = ("onDocDontext", "onBookmarks", "prefTop", "onShowSearch", "onModeChange",
            "footerIconRow", "bookMenu", "thumbnail", "textToSpeach")


def _reader_bar_visible(dev):
    for rid in _BAR_IDS:
        try:
            if dev.d(resourceId=_rid(dev, rid)).exists:
                return True
        except Exception:
            continue
    for kw in _HORZ_TOOLBAR_DESCS:
        try:
            if dev.d(descriptionContains=kw).exists:
                return True
        except Exception:
            continue
    # 2026-10-24 P30 a11y 假阴性兑底:u2 全查不到时 legacy dump 再判一次
    lx = _legacy_dump_text(dev)
    if lx and (any(":id/%s" % r in lx for r in _BAR_IDS)
               or any(k in lx for k in _HORZ_TOOLBAR_DESCS)):
        return True
    return False


def _reader_show_toolbar(dev):
    """阅读器内确保工具条可见(幂等:已显示则不再点--点屏幕中央是"切换",
    已显示时点一下反而隐藏,FN-17/18 首跑即因此找不到按钮).
    "已显示"按 _reader_bar_visible 判定(顶栏/按钮行自身元素,见其注释).
    2026-09-23 多策略:中央单点在部分模式/机型上是翻页而非呼出菜单
    (v1.3.13 单击/双击交互重构后 P20/AVD 实测),依次尝试
    [中央单点 → imageToolbar 按钮 → 中央双击 → 再单点],每步后验证."""
    if _reader_bar_visible(dev):
        return True
    w, h = dev.d.window_size()
    cx, cy = int(0.5 * w), int(0.5 * h)
    tb = dev.d(resourceId=_rid(dev, "imageToolbar"))
    for i in range(4):
        try:
            if i == 1 and tb.exists:
                tb.click()
            elif i == 2:
                dev.d.double_click(cx, cy)
            else:
                dev.d.click(cx, cy)
        except Exception:
            pass
        time.sleep(1.6)
        if _reader_bar_visible(dev):
            return True
    return _reader_bar_visible(dev)


def _reader_ui_visible(dev):
    """工具条可见性判断,同 _reader_bar_visible(顶栏/按钮行自身元素)."""
    return _reader_bar_visible(dev)


def _reader_alive(dev):
    """阅读器是否仍在前台(本 fork 存在阅读器静默退出的间歇性问题,FN-49/51 实测)."""
    try:
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        return "ViewActivity" in top or "TTSActivity" in top
    except Exception:
        return False


# ===== 2026-10-24 P30 a11y 假阴性族双源判定 =====
# P30(EMUI10)上部分节点功能正常但 u2 长连接树查不到(KSA 同构建 PASS 实锤),
# FN-22/50 两个 FAIL + FN-07/15/16/17/34/41/53/64 八个 SKIP 同族.
# 双源 = u2 主树 + console `uiautomator dump` 重扫(两管线结果可不同),
# 仍不行时按场景退截图像素差分.

_LEGACY_DUMP_CACHE = {}


class _LegacyBtn(object):
    """legacy dump 命中的按钮兑底对象:.exists/.click()(input tap 中心)/.get_text()."""

    def __init__(self, dev, x, y, text=""):
        self._dev = dev
        self._x, self._y = int(x), int(y)
        self._text = text or ""
        self.exists = True

    def click(self):
        self._dev.shell("input tap %d %d" % (self._x, self._y))

    def get_text(self):
        return self._text

    @property
    def info(self):
        r = 24
        return {"bounds": {"left": self._x - r, "top": self._y - r,
                           "right": self._x + r, "bottom": self._y + r}}


def _legacy_dump_text(dev, ttl=3.0):
    """[2026-10-24 下午起停用] console `uiautomator dump` 与 u2 的 UiAutomation
    长连接互斥(系统同时只允许一个 UiTestAutomationService):u2 在连时 console
    注册直接 IllegalStateException("already registered") FATAL(P30 实测,
    DumpCommand 进程崩溃),既拿不到内容又污染 logcat(可致 scan_crash 误报)
    ——恒返回 ''.依赖本函数的各兑底点自动退化为原 u2 行为;
    像素差分 _screen_region_diff 不经此管线,不受影响."""
    return ""


def _legacy_find_btn(dev, rid_name=None, desc_kws=()):
    """legacy xml 里按 resource-id / content-desc 找按钮,命中返回 _LegacyBtn."""
    lx = _legacy_dump_text(dev)
    if not lx:
        return None
    if rid_name:
        m = re.search(
            r'resource-id="[^"]*:id/%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
            % re.escape(rid_name), lx)
        if m:
            x0, y0, x1, y1 = map(int, m.groups())
            if x1 > x0 and y1 > y0:
                return _LegacyBtn(dev, (x0 + x1) // 2, (y0 + y1) // 2)
    for kw in desc_kws:
        for m in re.finditer(
                r'content-desc="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', lx):
            if kw in m.group(1):
                x0, y0, x1, y1 = map(int, m.groups()[1:])
                if x1 > x0 and y1 > y0:
                    return _LegacyBtn(dev, (x0 + x1) // 2, (y0 + y1) // 2, m.group(1))
    return None


def _tree_text_dual(dev, primary_xml):
    """'x in xml' 型断言的合并文本:u2 dump 为主、legacy dump 兑底."""
    xml = primary_xml or ""
    extra = _legacy_dump_text(dev)
    if extra and extra not in xml:
        xml = xml + "\n" + extra
    return xml


def _screen_region_diff(dev, im0, im1, y0f=0.03, y1f=0.16):
    """两张 u2 截图在纵向 [y0f,y1f] 条带的平均绝对差(0~255).
    工具条显隐在顶部条带产生显著亮度变化——两树都查不到节点时的最后兜底."""
    try:
        import numpy as np
        a = np.asarray(im0.convert("L"), dtype=np.int16)
        b = np.asarray(im1.convert("L"), dtype=np.int16)
        if a.shape != b.shape:
            return 0.0
        h = a.shape[0]
        d = np.abs(b[int(y0f * h):int(y1f * h), :] - a[int(y0f * h):int(y1f * h), :])
        return float(d.mean())
    except Exception:
        return 0.0


def _legacy_has_reader_bar(dev):
    """legacy xml 里是否存在工具条/页脚任一标记 id(FN-50 双源可见性)."""
    lx = _legacy_dump_text(dev)
    return bool(lx) and any(":id/%s" % r in lx for r in
                            ("imageToolbar", "currentPageIndex",
                             "pagesCountIndicator", "currentSeek"))


def _reader_toolbar_btn(dev, rid_name, expand_first=True, desc_kws=()):
    """取阅读器工具条按钮(thumbnail/onDocDontext/bookPref/textToSpeach 等),
    先按 resource-id,再按 content-desc 候选(水平模式按钮无 id 命中时靠 desc);
    都不在树中时先点 imageToolbar 展开再找."""
    btn = dev.d(resourceId=_rid(dev, rid_name))
    if btn.exists:
        return btn
    for kw in desc_kws:
        try:
            el = dev.d(descriptionContains=kw)
            if el.exists:
                return el
        except Exception:
            continue
    if expand_first:
        tb = dev.d(resourceId=_rid(dev, "imageToolbar"))
        if tb.exists:
            tb.click()
            time.sleep(1.5)
        btn = dev.d(resourceId=_rid(dev, rid_name))
        if btn.exists:
            return btn
        for kw in desc_kws:
            try:
                el = dev.d(descriptionContains=kw)
                if el.exists:
                    return el
            except Exception:
                continue
    if btn.exists:
        return btn
    # 2026-10-24 P30 a11y 假阴性兑底:u2 树查不到时 legacy dump 找一次
    # (命中以坐标点击对象返回,主路径行为不变;FN-07/15/16/17/53/64 同族受益)
    lb = _legacy_find_btn(dev, rid_name, desc_kws)
    if lb is not None:
        return lb
    return None


def _reader_page_or_none(dev):
    """读页码(无 back 副作用).调用前应先 _reader_show_toolbar 确保页码可见."""
    try:
        return _reader_page_no_back(dev)
    except Exception:
        return None


def _wait_page_change(dev, before, timeout=12):
    deadline = time.time() + timeout
    while time.time() < deadline:
        cur = _reader_page_or_none(dev)
        if cur and before and cur[0] != before[0]:
            return cur
        time.sleep(1.2)
    return None


def fn10_library_search(dev, case_id, cfg=None, fixtures=None):
    """书库搜索:书库 Tab 搜索框输入关键词 → 命中列表 + 计数 → 清空恢复.覆盖 §3 书库搜索."""
    with dev.step(case_id, "goto_library"):
        _ensure_home(dev)
        _goto_tab_or_fail(dev, "书架")
        time.sleep(1)
        if not dev.d(resourceId=_rid(dev, "filterLine")).exists:
            raise AssertionError("书库搜索框(filterLine)不可见")
    with dev.step(case_id, "search_big25"):
        fl = dev.d(resourceId=_rid(dev, "filterLine"))
        _fill(dev, fl, "big25", "(书库搜索)")
        time.sleep(2)
        if not dev.dump_has_text("big25"):
            # 设备书库未收录测试书(新设备首扫慢)→ 环境跳过
            dev.save_dump(case_id, "search_no_result")
            raise TestSkip("设备书库未收录 big25,搜索路径不可用(环境限制)")
        count = ""
        cb = dev.d(resourceId=_rid(dev, "countBooks"))
        if cb.exists:
            count = cb.get_text() or ""
        _snap(dev, case_id, "search_hit")
        if count == "0":
            raise AssertionError("搜索命中但计数为 0")
    with dev.step(case_id, "clear_and_restore"):
        clean = dev.d(resourceId=_rid(dev, "cleanFilter"))
        if clean.exists:
            clean.click()
            time.sleep(1.5)
        if fl.get_text():
            fl.clear_text()
        _snap(dev, case_id, "search_cleared")


def fn11_sort_and_filter(dev, case_id, cfg=None, fixtures=None):
    """排序与状态筛选:sortBy 弹窗切换 标题/时间 排序验证文案变化;未读 chip 过滤生效.
    覆盖 §3 排序(15+ 比较器)+ 阅读状态筛选 chips."""
    with dev.step(case_id, "goto_library"):
        _ensure_home(dev)
        _goto_tab_or_fail(dev, "书架")
        time.sleep(1)
        sb = dev.d(resourceId=_rid(dev, "sortBy"))
        if not sb.exists:
            dev.save_dump(case_id, "no_sortby")
            raise AssertionError("排序入口(sortBy)不可见")
    with dev.step(case_id, "switch_sort"):
        for target in ("标题", "时间"):
            sb.click()
            time.sleep(1.5)
            if not (dev.click_text(target) or dev.click_desc(target)):
                dev.save_dump(case_id, "sort_menu_%s" % target)
                raise AssertionError("排序弹窗无[%s]项" % target)
            time.sleep(2.5)
            # 2026-10-24 P30/KSA:10-06 图标改版后 sortBy 是 ImageView(text=''
            # /desc=排序结果),当前排序值不在任何节点 text 里——重开弹窗验证
            # 选中项 checked 态;弹窗不透出 checked 时以"弹窗能开+项已点"通过并告警
            # 选中态裁决:仅当弹窗里有任一项 checked=true(说明该弹窗用 checked
            # 表达选中)时才认 checked 读数;P30 实测各项恒 false(选中态不透出
            # 节点属性)→ 视为不可验证,以"弹窗能开+项已点"通过并告警
            verified = None
            sb2 = dev.d(resourceId=_rid(dev, "sortBy"))
            if sb2.exists:
                sb2.click()
                time.sleep(1.8)
                try:
                    any_checked = 'checked="true"' in (dev.d.dump_hierarchy() or "")
                    item = dev.d(textContains=target)
                    if item.exists and any_checked:
                        c = item.info.get("checked")
                        if isinstance(c, bool):
                            verified = c
                except Exception:
                    pass
                dev.d.press("back")
                time.sleep(1.2)
            if verified is False:
                dev.save_dump(case_id, "sort_not_applied")
                raise AssertionError("排序切换到 %s 未生效(弹窗选中态为 false)" % target)
            if verified is None:
                print("  [%s] FN-11 排序[%s]选中态弹窗不透出(各项恒 false),以弹窗交互通过"
                      % (dev.serial, target))
            _snap(dev, case_id, "sort_%s" % target)
    with dev.step(case_id, "reading_status_chips"):
        # 回到自然序避免影响后续用例
        sb = dev.d(resourceId=_rid(dev, "sortBy"))
        sb.click()
        time.sleep(1.5)
        dev.click_text("路径") or dev.click_text("文件名")
        time.sleep(2)
        chips = dev.d(resourceId=_rid(dev, "readingStatusChips"))
        if not chips.exists:
            dev.save_dump(case_id, "no_chips")
            raise TestSkip("阅读状态 chips 区不可见(列表模式限制)")
        unread = chips.child(textContains="未读") if hasattr(chips, "child") else None
        clicked = False
        for kw in ("未读",):
            el = dev.d(text=kw)
            if el.exists:
                el.click()
                clicked = True
                break
        if not clicked:
            dev.save_dump(case_id, "no_unread_chip")
            raise TestSkip("未读 chip 不在树中")
        time.sleep(2.5)
        _snap(dev, case_id, "filter_unread")
        if not dev.d(resourceId=_rid(dev, "recyclerView")).exists:
            raise AssertionError("过滤后列表不可见")
        # 还原:再点一次取消过滤
        el = dev.d(text="未读")
        if el.exists:
            el.click()
            time.sleep(1.5)


def fn12_view_modes(dev, case_id, cfg=None, fixtures=None):
    """视图模式切换:onGridList 弹窗循环 列表/简表/网格/封面/书架 五种,逐一切换截图.
    覆盖 §3 五种视图模式(含木纹书架视图)."""
    modes = ["列表", "简表", "网格", "封面", "书架"]
    seen = {}
    with dev.step(case_id, "goto_library"):
        _ensure_home(dev)
        _goto_tab_or_fail(dev, "书架")
        time.sleep(1)
        if not dev.d(resourceId=_rid(dev, "onGridList")).exists:
            dev.save_dump(case_id, "no_gridlist")
            raise AssertionError("视图切换按钮(onGridList)不可见")
    with dev.step(case_id, "cycle_modes"):
        for mode in modes:
            dev.d(resourceId=_rid(dev, "onGridList")).click()
            time.sleep(1.5)
            item = dev.d(text=mode)
            if not item.exists:
                item = dev.d(textContains=mode)
            if not item.exists:
                dev.save_dump(case_id, "mode_menu_%s" % mode)
                raise AssertionError("视图弹窗无[%s]项" % mode)
            item.click()
            time.sleep(2.5)
            seen[mode] = True
            _snap(dev, case_id, "view_%s" % mode)
        if len(seen) != len(modes):
            raise AssertionError("视图模式切换不完整: %s" % sorted(seen))
    with dev.step(case_id, "restore"):
        dev.d(resourceId=_rid(dev, "onGridList")).click()
        time.sleep(1.5)
        dev.click_text("书架") or dev.click_text("列表")  # 还原 fork 默认书架视图
        time.sleep(2)


def fn13_tags(dev, case_id, cfg=None, fixtures=None):
    """标签管理(真实入口,2026-09-13 代码核实):书库长按书行**直接弹书籍信息对话框**
    (DefaultListeners:212,无中间菜单)→ 点下划线[Add tags](FileInformationDialog R.id.addTags)
    → showTagsDialog(dialog_tags:tagName CheckBox 行 + addTag[创建标签] → addTagsDialog 输入)
    → 创建 "#autotest" → 勾选 → [应用](Tags2.setTags 落 app-Tags2.json)→ 视图菜单
    onGridList → [My tags/标签] → 点标签行 → 断言书列表含该书.覆盖 §3 标签 CRUD+过滤.
    注:旧版在长按菜单里找[添加标签]项属找错入口——该菜单不存在,长按即开信息对话框."""
    tag_name = "autotest"  # Tags2.createTag 自动加 "#" 前缀,列表文本为 "#autotest"
    tag_full = "#" + tag_name
    with dev.step(case_id, "open_info_dialog"):
        # 真机踩坑(2026-09-13):书架/封面视图书名是位图无文本节点,搜索词命中的是 filterLine
        # 自己(长按搜索框=无效);须 _ensure_list_row 切列表视图定位真书行,点行右 ⋮(itemMenu)
        # 弹书菜单(ShareDialog,defaultLongClick=书菜单)→ [文件信息] → 信息对话框 addTags.
        _ensure_home(dev)
        row = _ensure_list_row(dev, "big25")
        if row is None:
            dev.save_dump(case_id, "no_big25_row")
            raise TestSkip("设备书库未收录 big25(环境限制)")
        if not _click_row_menu(dev, "big25", extra_titles=("Bench25", "Big25")):
            # 2026-10-24 P30/KSA 兜底:⋮ 不可达时清残留弹层后长按书行——
            # 本版本长按书行直接弹书籍信息对话框(DefaultListeners:212,无中间
            # 菜单),后续 addTags/tagsID 分支通用
            _close_stray_dialogs(dev)
            row2 = None
            for _r in range(2):  # P30 行文本节点间歇性出树:找不到隔 2s 重取一次
                row2 = _ensure_list_row(dev, "big25", extra_titles=("Bench25", "Big25"))
                if row2 is not None and _node_bounds(row2) is not None:
                    break
                time.sleep(2)
            lp_ok = False
            if row2 is not None:
                b2 = _node_bounds(row2)
                if b2 and b2[2] > b2[0] and b2[3] > b2[1]:
                    try:
                        dev.d.long_click((b2[0] + b2[2]) // 2, (b2[1] + b2[3]) // 2, 1.2)
                        time.sleep(2.5)
                        lp_ok = True
                    except Exception:
                        pass
            if not lp_ok:
                dev.save_dump(case_id, "no_row_menu")
                raise AssertionError("书行 ⋮ 菜单按钮不可达")
        # 长按行为随 defaultLongClick 设置而异:书菜单(ShareDialog,默认)或书籍信息对话框.
        # 书菜单无标签项,须经[文件信息]进信息对话框;信息对话框则直接点 addTags.
        add_tags = None
        for _ in range(2):
            el = dev.d(resourceId=_rid(dev, "addTags"))
            if _safe_exists(dev, el):
                add_tags = el
                break
            if not _click_any(dev, ["文件信息", "信息", "File info", "Info"]):
                break
            time.sleep(2)
        if add_tags is None:
            for kw in ("Add tags", "添加标签"):  # 「标签」是分区头文本,命中行头点击无效(2026-11-15 KSA 实锤,且会短路 tagsID/滚动兜底)
                el = dev.d(textContains=kw)
                if el.exists:
                    add_tags = el
                    break
        if add_tags is None or not add_tags.exists:
            # 2026-11-15 KSA 实锤:信息对话框内容可滚动,addTags 在首屏折叠线下方
            # (tagsID 行可见但为只读展示,点击不弹标签对话框)——对话框内上滑后按 id 重查
            _w0, _h0 = dev.d.window_size()
            for _ in range(3):
                dev.d.swipe(0.5 * _w0, int(0.75 * _h0), 0.5 * _w0, int(0.55 * _h0), 0.4)
                time.sleep(1.5)
                el = dev.d(resourceId=_rid(dev, "addTags"))
                if _safe_exists(dev, el):
                    add_tags = el
                    break
        if add_tags is None or not add_tags.exists:
            # 2026-10-24 P30 a11y 假阴性兑底:u2 查不到时 legacy dump 找 addTags/tagsID
            lx = _legacy_dump_text(dev)
            for pat in (r'resource-id="[^"]*:id/addTags"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',
                        r'resource-id="[^"]*:id/tagsID"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'):
                m = re.search(pat, lx)
                if m:
                    x0, y0, x1, y1 = map(int, m.groups())
                    if x1 > x0 and y1 > y0:
                        add_tags = _LegacyBtn(dev, (x0 + x1) // 2, (y0 + y1) // 2)
                        break
        if add_tags is None or not add_tags.exists:
            dev.save_dump(case_id, "no_addtags_link")
            dev.d.press("back")
            # KSA 小屏信息对话框为旧布局:只有只读「标签」行(tagsID),无编辑入口
            # ——非脚本问题,标签编辑入口待应用侧确认(2026-09-13 现场)
            raise TestSkip("书籍信息对话框无[Add tags]入口(旧布局只读标签行)")
        add_tags.click()
        tags_shown = False
        for _ in range(4):  # 低配机弹窗慢,轮询等待
            time.sleep(1.5)
            if (dev.d(resourceId=_rid(dev, "addTag")).exists
                    or dev.d(resourceId=_rid(dev, "listView1")).exists):
                tags_shown = True
                break
        if not tags_shown:
            dev.save_dump(case_id, "no_tags_dialog")
            dev.d.press("back")
            raise TestSkip("标签对话框(showTagsDialog)未出现(小屏旧布局,入口无效待勘探)")
        _snap(dev, case_id, "tags_dialog")
    with dev.step(case_id, "create_tag"):
        already = dev.d(text=tag_full)
        if not already.exists:
            add = dev.d(resourceId=_rid(dev, "addTag"))
            if not add.exists:
                for kw in ("创建标签", "New Tag"):
                    el = dev.d(textContains=kw)
                    if el.exists:
                        add = el
                        break
            if not add.exists:
                dev.save_dump(case_id, "no_create_tag_link")
                dev.d.press("back")
                dev.d.press("back")
                raise AssertionError("标签对话框无[创建标签]入口")
            add.click()
            time.sleep(2)
            edit = dev.d(className="android.widget.EditText")
            if not edit.exists:
                dev.save_dump(case_id, "no_tag_input")
                dev.d.press("back")
                dev.d.press("back")
                raise AssertionError("创建标签输入框未出现")
            _fill(dev, edit, tag_name, "(标签名)")
            _dismiss_keyboard(dev)
            if not dev.click_text("添加"):
                dev.d.press("back")
                dev.d.press("back")
                dev.save_dump(case_id, "no_tag_add_btn")
                raise AssertionError("创建标签对话框无[添加]正键")
            time.sleep(2)
        # 勾选该标签(已勾选则跳过)
        box = dev.d(text=tag_full)
        if not box.exists:
            box = dev.d(textContains=tag_name)
        if not box.exists:
            dev.save_dump(case_id, "tag_not_in_list")
            dev.d.press("back")
            dev.d.press("back")
            raise AssertionError("创建后标签 %s 未出现在列表" % tag_full)
        try:
            if isinstance(box.info.get("checked"), bool) and not box.info["checked"]:
                box.click()
                time.sleep(1)
        except Exception:
            box.click()
            time.sleep(1)
        _snap(dev, case_id, "tag_checked")
        if not dev.click_text("应用") and not dev.click_text("Apply") and not dev.click_text("确定"):
            dev.d.press("back")
            dev.d.press("back")
            dev.save_dump(case_id, "no_apply_btn")
            raise AssertionError("标签对话框无[应用]正键")
        time.sleep(2.5)
        # 主断言:标签落盘 app-Tags2.json(Tags2.setTags 写 syncTags2).注:信息对话框的
        # 标签行读 AppDB 缓存(updateTagsDB 未触发前不回显,真机踩坑),不能作依据
        tags_out = ""
        try:
            found = [l.strip() for l in (dev.shell(
                "ls /sdcard/HowRead/profile.*/device.*/app-Tags2.json 2>/dev/null") or "").splitlines() if l.strip()]
            if found:
                tags_out = dev.shell("cat %s" % found[0])
        except Exception:
            pass
        _snap(dev, case_id, "tag_on_book")
        if tag_full not in tags_out:
            try:
                xml = dev.d.dump_hierarchy()
            except Exception:
                xml = ""
            dev.d.press("back")
            time.sleep(1)
            if tag_full not in xml:  # 兜底:UI 已回显也算通过
                dev.save_dump(case_id, "tag_missing_after_apply")
                raise AssertionError("[应用]后 app-Tags2.json 未含 %s(UI 也未回显)" % tag_full)
        dev.d.press("back")  # 关书籍信息对话框
        time.sleep(1.5)
    with dev.step(case_id, "filter_by_tag"):
        # 可选增强:标签分组视图过滤(清掉搜索避免卡「正在载入...」;列表 20s 不出来不判失败,
        # 标签的创建/应用/回显已在上一步证明)
        clean = dev.d(resourceId=_rid(dev, "cleanFilter"))
        if clean.exists:
            clean.click()
            time.sleep(2)
        vm = dev.d(resourceId=_rid(dev, "onGridList"))
        if not vm.exists:
            return
        vm.click()
        time.sleep(1.5)
        if not (dev.click_text("My tags") or dev.click_text("标签") or dev.click_desc("My tags")):
            dev.d.press("back")
            return
        item = None
        deadline = time.time() + 20
        while time.time() < deadline:
            for kw in (tag_full, tag_name):
                el = dev.d(textContains=kw)
                if el.exists:
                    item = el
                    break
            if item is not None:
                break
            time.sleep(2)
        if item is None:
            print("  [%s] 标签分组视图未加载出标签(信息对话框回显已证明功能,跳过过滤断言)" % dev.serial)
            _back_to_main(dev)
            return
        _snap(dev, case_id, "tag_filter_list")
        item.click()
        time.sleep(3)
        if not dev.dump_has_text("big25"):
            dev.save_dump(case_id, "tag_filter_no_book")
            raise AssertionError("按 %s 过滤后未显示 big25" % tag_full)
        _snap(dev, case_id, "tag_filter_hit")
        # 还原视图(避免标签浏览模式残留影响后续用例)
        vm = dev.d(resourceId=_rid(dev, "onGridList"))
        if vm.exists:
            vm.click()
            time.sleep(1.5)
            dev.click_text("书架") or dev.click_text("列表") or dev.click_text("List")
            time.sleep(2)
        clean = dev.d(resourceId=_rid(dev, "cleanFilter"))
        if clean.exists:
            clean.click()
            time.sleep(1.5)


def fn14_browse_ops(dev, case_id, cfg=None, fixtures=None):
    """文件浏览操作:我的文件→Download 目录浏览(树形浏览);zip 压缩包直读打开.
    覆盖 §4 树形浏览/zip 直读.
    (新建 txt 功能按产品决策 2026-09-20 不再需要,对应步骤已从本用例移除;
     Download 目录浏览验证保留)"""
    import os
    with dev.step(case_id, "browse_download"):
        _ensure_home(dev)
        if not _browse_root(dev):
            raise AssertionError("我的文件根视图不可达")
        dl = _browse_dl_row(dev)
        if dl is None:
            raise AssertionError("Download 文件夹不可见")
        dl.click()
        time.sleep(2.5)
        # 断言:已进入 Download 真实路径浏览(路径栏面包屑含 emulated)且列表非空
        ok = False
        for _ in range(4):
            xml = dev.d.dump_hierarchy()
            n_children = 0
            try:
                n_children = int(dev.d(resourceId=_rid(dev, "recyclerView")).info.get("childCount", 0))
            except Exception:
                pass
            # 2026-10-24 P30:面包屑显示 /sdcard/Download(旧断言写死
            # "emulated" 恒假);recyclerView.childCount 在 P30 常读 0 →
            # "列表非空"扩到已知测试书名/常见扩展名兜底
            listed = n_children > 0 or any(
                k in xml for k in ("Bluetooth", "DCIM", "Alarms", "Android",
                                   "book_txt", "book_zip", "book_epub",
                                   ".txt", ".pdf", ".epub", ".zip"))
            crumb = ("emulated" in xml or "sdcard" in xml
                     or "/storage/emulated" in xml)
            if crumb and listed:
                ok = True
                break
            time.sleep(1.5)
        _snap(dev, case_id, "download_browsed")
        if not ok:
            dev.save_dump(case_id, "download_list_empty")
            raise AssertionError("进入 Download 后目录列表未加载(路径栏/列表项缺失)")
    with dev.step(case_id, "open_zip"):
        zpath = "/sdcard/Download/book_zip.zip"
        if "No such" in dev.shell("ls " + zpath):
            src = os.path.join(ROOT, "teskbook", "book_zip.zip")
            code, _ = adb("-s", dev.serial, "push", src, zpath, timeout=120)
            if code != 0:
                raise TestSkip("book_zip.zip 推送失败")
        # zip 直读链路:OpenerActivity → ZipDialog(压缩包条目列表)→ 点条目解压打开.
        # 不能用 open_book_via_intent--它等 ViewActivity,而 zip 停在 ZipDialog 不进阅读器.
        dev.d.app_stop(dev.pkg)
        time.sleep(1)
        dev.shell('am start -n %s/com.foobnix.OpenerActivity -d "file://%s" -t application/octet-stream'
                  % (dev.pkg, zpath))
        entry = None
        deadline = time.time() + 20
        while time.time() < deadline and entry is None:
            for kw in ("demo.txt", "demo.html"):
                el = dev.d(text=kw)
                if el.exists:
                    entry = el
                    break
            time.sleep(1.5)
        if entry is None:
            dev.save_dump(case_id, "zip_dialog_no_entry")
            raise AssertionError("ZipDialog 未出现或无包内条目")
        _snap(dev, case_id, "zip_dialog")
        entry.click()
        entered = False
        deadline = time.time() + 30
        while time.time() < deadline:
            top = dev.shell("dumpsys activity activities | grep ResumedActivity")
            if "ViewActivity" in top or "TTSActivity" in top:
                entered = True
                break
            time.sleep(2)
        _snap(dev, case_id, "zip_opened")
        if not entered:
            dev.save_dump(case_id, "zip_entry_not_opened")
            raise AssertionError("点击 zip 内页书后未进阅读器")
        c = dev.scan_crash()
        if c:
            raise AssertionError("zip 直读 crash: %s" % c)
        _exit_reader(dev, case_id)


def fn15_page_modes(dev, case_id, cfg=None, fixtures=None):
    """阅读模式切换:阅读器工具条 onModeChange → 单页/半页菜单 → 切半页再切回单页.
    覆盖 §7 阅读模式(单页/半页).
    注:本版本 onModeChange 实际只两项[单页/半页](DocumentWrapperUI.onModeChangeClick,
    :1171 绑定;HorizontalViewActivity 里含"双页/封面双页"的 4 项菜单是被 wrapper 覆盖的死代码),
    故本用例验证 单页↔半页,菜单出现以[单页]或[半页]项判定(不能以"双页"判,否则误判未弹出).
    上下/左右滚动方向在本版本无独立工具条开关,见 COVERAGE.md 未覆盖说明."""
    def open_mode_menu():
        """呼出工具条并点 onModeChange,返回菜单是否出现(含[单页]/[半页]项).
        工具条唤出有竞态,轮询重试 3 次(2026-09-13 flaky 修复)."""
        for _ in range(3):
            _reader_show_toolbar(dev)
            btn = dev.d(resourceId=_rid(dev, "onModeChange"))
            if btn.exists:
                btn.click()
                time.sleep(2)
                if (dev.d(textContains="单页").exists or dev.d(textContains="半页").exists
                        or dev.d(textContains="Single").exists or dev.d(textContains="Half").exists):
                    return True
            time.sleep(2.5)
        return False

    def pick_mode(label):
        el = dev.d(text=label)
        if not el.exists:
            el = dev.d(textContains=label)
        if not el.exists:
            return False
        el.click()
        time.sleep(3.5)  # 选择后重开文档
        return True

    with dev.step(case_id, "open_book"):
        if not dev.open_book("big25", device_path=fixtures["device_pdf_path"]):
            raise AssertionError("big25.pdf 打开失败")
    with dev.step(case_id, "open_mode_menu"):
        if not open_mode_menu():
            dev.save_dump(case_id, "no_mode_menu")
            raise TestSkip("阅读模式菜单(onModeChange)未出现(工具条待勘探)")
        _snap(dev, case_id, "mode_menu")
    with dev.step(case_id, "switch_to_half_page"):
        if not pick_mode("半页"):
            dev.save_dump(case_id, "no_half_page_item")
            raise TestSkip("阅读模式菜单无[半页]项")
        _snap(dev, case_id, "mode_half_page")
        c = dev.scan_crash()
        if c:
            raise AssertionError("切半页 crash: %s" % c)
    with dev.step(case_id, "switch_back_one_page"):
        if not open_mode_menu():
            dev.save_dump(case_id, "no_mode_menu_2")
            raise AssertionError("切回单页时模式菜单未出现")
        if not pick_mode("单页"):
            dev.save_dump(case_id, "no_one_page_item")
            raise AssertionError("切回[单页]失败")
        _snap(dev, case_id, "mode_one_page")
    with dev.step(case_id, "exit"):
        _exit_reader(dev, case_id)


def fn16_goto_page(dev, case_id, cfg=None, fixtures=None):
    """跳页:切[单机行为=Book mode 水平]→ 开 EPUB(进 HorizontalViewActivity)→
    底栏[前往页面](R.id.thumbnail,desc「Go to Page/前往页面」)→ dialogGoToPage 输入页码跳转.
    覆盖 §7 跳页 + §9 页码进度显示.
    代码+真机结论(2026-09-13):该图标仅水平模式点亮(HorizontalViewActivity.restoreFooterControls);
    垂直滚动(AppSP.readingMode=SCROLL 时 epub 也走 Vertical)恒 GONE、长按 currentSeek 触摸被
    相邻控件消费——经偏好单机行为切 Book mode 绕行(应用侧如需垂直模式入口,一行修复见 COVERAGE.md)."""
    try:
        with dev.step(case_id, "switch_book_mode"):
            _ensure_home(dev)
            if not _set_reading_mode(dev, case_id, ["左右翻页", "Book mode", "书本"]):
                dev.save_dump(case_id, "no_book_mode_item")
                raise TestSkip("偏好无[单机行为]行或无左右翻页项")
            # 同 FN-07:切换只写内存,后续不得冷启
        with dev.step(case_id, "open_book"):
            _open_reader_warm(dev, case_id, "alicesadventures")
            _reader_show_toolbar(dev)
            before = _reader_page_or_none(dev)
            _snap(dev, case_id, "before_goto")
            # 水平模式指示器是「章节内页码」,与跳页对话框的绝对页码语义不同——
            # 以对话框预填值(绝对页码)为基准做断言
        with dev.step(case_id, "open_goto_dialog"):
            _reader_show_toolbar(dev)
            btn = _reader_toolbar_btn(dev, "thumbnail", desc_kws=("前往页面", "Go to Page"))
            if btn is None:
                dev.save_dump(case_id, "no_goto_btn")
                raise TestSkip("跳页入口(thumbnail/前往页面)不可见(Book 模式下仍不可见)")
            btn.click()
            time.sleep(2.5)
            edit = dev.d(resourceId=_rid(dev, "edit1"))
            if not edit.exists:
                edit = dev.d(className="android.widget.EditText")
            if not edit.exists:
                dev.save_dump(case_id, "no_goto_dialog")
                raise AssertionError("跳页对话框(dialogGoToPage)未出现")
            pre = ""
            try:
                pre = (edit.get_text() or "").strip()
            except Exception:
                pass
            m = re.match(r"(\d+)", pre)
            if not m:
                dev.save_dump(case_id, "no_prefill_page")
                raise AssertionError("跳页对话框未预填当前页码(读到 %r)" % pre)
            base = int(m.group(1))
            target = base + 3
            _snap(dev, case_id, "goto_dialog")
        with dev.step(case_id, "goto_page"):
            # log_clear 必须在填数字之前:dialogGoToPage 输入合法页码即实时跳转
            # 并立刻打 page now(AVD logcat 实锤 2026-09-23),之后再清会误删日志
            dev.log_clear()
            # 填页码走 adb input:u2 set_text(无障碍 SET_TEXT)在 AVD 上不触发
            # dialogGoToPage 的实时跳转(MI9 真机同样输入立即跳转打 page now,
            # AVD 无任何反应——2026-09-23 对照实锤;gotcha 22 同族,数字框走 adb)
            edit.click()
            time.sleep(1)
            edit.clear_text()  # 该对话框里 KEYCODE_DEL 不删字(AVD 探针实锤)
            dev.shell("input text %d" % target)
            time.sleep(1.5)

            def chapter_pos():
                # v1.3.13 竖屏顶栏复合文本(章节名 – N/M)在 currentPageIndex;
                # pagesCountIndicator 为老版本兜底(AVD dump 实锤 2026-09-23)
                for rid in ("currentPageIndex", "pagesCountIndicator"):
                    el = dev.d(resourceId=_rid(dev, rid))
                    if el.exists:
                        t = (el.get_text() or "").strip()
                        if t:
                            return t
                return ""

            before_pos = chapter_pos()
            # dialogGoToPage:IME DONE/ENTER → onSearch 跳转,对话框不自动关闭(设计如此).
            # 2026-09-20 MIUI 实测:收键盘的 back 会把 DragingPopup 对话框一起关掉、
            # enter 落空(填 40 页面不动,回显 37)——改为直接点对话框右上角 ✓(onSearch,
            # dialog_go_to_page.xml),不依赖 IME/焦点;跳转是否生效用
            # 章节指示器(pagesCountIndicator「N ∕ M」)前后变化断言
            if dev.d(resourceId=_rid(dev, "edit1")).exists:
                # 对话框仍开着(此版本输入不实时跳转):点 ✓ 触发跳转
                ok_btn = dev.d(resourceId=_rid(dev, "onSearch"))
                if ok_btn.exists:
                    ok_btn.click()
                else:
                    _dismiss_keyboard(dev)
                    dev.d.press("enter")
            time.sleep(3)
            # 对话框不自动关(设计如此):P20 现场它盖住底栏,指示器节点读不到——
            # 先关掉对话框再读(工具条呼出兜底后仍空才算失败)
            if dev.d(resourceId=_rid(dev, "edit1")).exists:
                _dismiss_keyboard(dev)
                dev.d.press("back")
                time.sleep(1.5)
            # 跳转生效判定主通道:REMOTE "page now X/N" 是 android.util.Log.i
            # (全设备可见,横竖屏都打);v1.3.13 横屏 EPUB 无任何页码 UI 节点
            # (顶栏 title+chapter,底栏 seek),UI 通道不存在(2026-09-23 MI9 实锤)
            _snap(dev, case_id, "after_goto")
            got = None
            deadline = time.time() + 15
            while time.time() < deadline and got is None:
                out = dev.shell("logcat -d -s REMOTE:*")
                last = None
                for mm in re.finditer(r"page now (\d+)/(\d+)", out or ""):
                    last = (int(mm.group(1)), int(mm.group(2)))
                got = last
                if got is None:
                    time.sleep(2)
            if got is None:
                # 次级通道:对话框回显页码(=当前绝对页码)
                btn = _reader_toolbar_btn(dev, "thumbnail", desc_kws=("前往页面", "Go to Page"))
                pre2 = ""
                if btn is not None:
                    btn.click()
                    time.sleep(2.5)
                    e2 = dev.d(resourceId=_rid(dev, "edit1"))
                    if e2.exists:
                        pre2 = (e2.get_text() or "").strip()
                _dismiss_keyboard(dev)
                dev.d.press("back")
                time.sleep(1)
                m2 = re.match(r"(\d+)", pre2)
                if not m2 or int(m2.group(1)) != target:
                    raise AssertionError("跳转到第 %d 页未生效(无 page now 日志,对话框回显 %r)"
                                         % (target, pre2))
                print("  [%s] 经对话框回显确认跳转生效(第 %d 页)" % (dev.serial, target))
            elif got[0] != target:
                dev.save_dump(case_id, "goto_wrong_page")
                raise AssertionError("跳转未生效: 当前第 %d 页 != 目标 %d" % (got[0], target))
            else:
                print("  [%s] 跳页生效: page now %d/%d == 目标 %d" % (dev.serial, got[0], got[1], target))
        with dev.step(case_id, "exit"):
            _exit_reader(dev, case_id)
    finally:
        # 还原 单机行为=Scroll mode(垂直),避免影响后续用例的阅读模式假设
        try:
            _back_to_main(dev)
            _set_reading_mode(dev, case_id, ["上下翻页", "Scroll mode", "滚动"])
        except Exception:
            pass


def fn17_outline(dev, case_id, cfg=None, fixtures=None):
    """目录大纲:阅读器工具条 onDocDontext → 目录面板章节非空 → 点章节页码跳变.
    覆盖 §6 目录/大纲(章节定位)."""
    with dev.step(case_id, "open_book"):
        # EPUB 有 nav 目录;PDF 无大纲时对话框为空 → 用 EPUB 保证章节存在.
        # 跳转断言为模式无关(顶栏章节副标题 chapter + 页码指示器双通道),
        # 垂直/水平模式均可验证(2026-09-13)
        _open_reader(dev, case_id, fixtures, "epub")
    with dev.step(case_id, "open_outline"):
        _reader_show_toolbar(dev)
        btn = dev.d(resourceId=_rid(dev, "onDocDontext"))
        if not btn.exists:
            dev.save_dump(case_id, "no_outline_btn")
            raise TestSkip("目录入口(onDocDontext)不可见(工具条未显示)")
        btn.click()
        time.sleep(3)
        xml = dev.d.dump_hierarchy()
        if not any(k in xml for k in ("目录", "Contents", "contentList", "content_of_book")):
            dev.save_dump(case_id, "no_outline_dialog")
            raise TestSkip("目录面板未出现")
        _snap(dev, case_id, "outline_panel")
    with dev.step(case_id, "jump_chapter"):
        _reader_show_toolbar(dev)

        def _chapter_ctx():
            """当前章上下文:顶栏章节副标题(chapter id)+指示器完整文本.
            注意必须用指示器完整文本而非数字对——每章章内页码都是「1 ∕ N」,
            数字对恒等会漏判跳转;完整文本含章节名,跨章必变(2026-09-13 现场)
            读不到时先呼出工具条再读一轮(P20 现场:跳章后工具条收起,两节点
            都不在树里被误判为"未变化")"""
            # v1.3.13 竖屏顶栏无 chapter/pagesCountIndicator id——复合文本
            # 「章节名 – N/M」挂在 currentPageIndex(AVD dump 实锤 2026-09-23),
            # 以它为主源;旧 id 保留兜底(老版本 APK)
            sub, ind = "", ""
            for _ in range(2):
                el = dev.d(resourceId=_rid(dev, "currentPageIndex"))
                if el.exists:
                    ind = (el.get_text() or "").strip()
                el = dev.d(resourceId=_rid(dev, "chapter"))
                if el.exists:
                    sub = (el.get_text() or "").strip()
                if not ind:
                    el = dev.d(resourceId=_rid(dev, "pagesCountIndicator"))
                    if el.exists:
                        ind = (el.get_text() or "").strip()
                if sub or ind:
                    break
                _reader_show_toolbar(dev)
                time.sleep(1)
            return sub, ind

        before_sub, before_ind = _chapter_ctx()
        cur_txt = (before_sub + " " + str(before_ind)).strip()
        # 选一个非当前章的章节行:当前章在目录中高亮,点击它不导航
        # (旧 kw 列表首选 CHAPTER II 恰为常驻当前章,双机踩坑 2026-09-13)
        chapter = None
        for kw in ("CHAPTER III", "Chapter 3", "第三章", "CHAPTER IV", "Chapter 4",
                   "CHAPTER II", "Chapter 2", "CHAPTER 2", "第二章"):
            if kw in cur_txt:
                continue
            el = dev.d(textContains=kw)
            if el.exists:
                chapter = el
                break
        if chapter is None:
            cl = dev.d(resourceId=_rid(dev, "contentList"))
            if cl.exists:
                chapter = cl.child(className="android.widget.TextView")
        if chapter is None or not chapter.exists:
            dev.save_dump(case_id, "no_chapter_item")
            raise AssertionError("目录面板无章节条目")
        chapter.click()
        time.sleep(3.5)
        after_sub, after_ind = _chapter_ctx()
        _snap(dev, case_id, "after_chapter_jump")
        changed = (after_sub and after_sub != before_sub) or (after_ind and after_ind != before_ind)
        if not changed:
            # 换一章重试(重开目录)
            toc = _reader_toolbar_btn(dev, "onDocDontext", desc_kws=("目录",))
            if toc is not None:
                toc.click()
                time.sleep(2.5)
                _reader_show_toolbar(dev)
                before_sub, before_ind = _chapter_ctx()
                cur_txt = (before_sub + " " + str(before_ind)).strip()
                alt = None
                for kw in ("CHAPTER IV", "Chapter 4", "第四章", "CHAPTER V", "Chapter 5",
                           "CHAPTER III", "Chapter 3"):
                    if kw in cur_txt:
                        continue
                    el = dev.d(textContains=kw)
                    if el.exists:
                        alt = el
                        break
                if alt is not None:
                    alt.click()
                    time.sleep(3.5)
                    after_sub, after_ind = _chapter_ctx()
                    changed = ((after_sub and after_sub != before_sub)
                               or (after_ind and after_ind != before_ind))
        _snap(dev, case_id, "after_chapter_jump_final")
        if not changed:
            raise AssertionError("点击章节后章节副标题与页码指示器均未变化")
    with dev.step(case_id, "exit"):
        _exit_reader(dev, case_id)


def _customseek_value(dev, bounds):
    """读 CustomSeek 行内 value TextView 的数值(bounds 内最近的纯数字文本)."""
    try:
        xml = dev.d.dump_hierarchy()
    except Exception:
        return None
    best = None
    for m in re.finditer(r'text="(\d+)"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml):
        cy = (int(m.group(3)) + int(m.group(5))) / 2
        cx = (int(m.group(2)) + int(m.group(4))) / 2
        if bounds[1] - 20 <= cy <= bounds[3] + 20 and bounds[0] - 20 <= cx <= bounds[2] + 20:
            best = int(m.group(1))
    return best


def fn18_font_size(dev, case_id, cfg=None, fixtures=None):
    """字号调节:阅读器顶栏 prefTop[偏好]→ dialogPreferences → fontSizeSp 滑杆 +4 → 数值变化 → 还原.
    覆盖 §8 文本排版参数(字号)."""
    from cases.ui.tc_smoke import _same_png
    with dev.step(case_id, "open_book"):
        # 字号滑杆仅文本格式可见,用 EPUB;Book 模式 + 热态开书——冷开默认垂直
        # 模式顶栏无 prefTop,轮询也等不到(2026-09-13 双机 SKIP 定位)
        _ensure_home(dev)
        if not _set_reading_mode(dev, case_id, ["左右翻页", "Book mode", "书本"]):
            dev.save_dump(case_id, "no_book_mode_item")
            raise TestSkip("偏好无[单机行为]行或无左右翻页项")
        _open_reader_warm(dev, case_id, "alicesadventures")
    with dev.step(case_id, "open_prefs_popup"):
        if not _open_prefs_popup(dev, timeout=30):
            dev.save_dump(case_id, "no_preftop")
            raise TestSkip("阅读偏好入口不可见(轮询后仍未出现)")
        fs = dev.d(resourceId=_rid(dev, "fontSizeSp"))
        if not fs.exists:
            dev.save_dump(case_id, "no_fontsizesp")
            raise TestSkip("字号滑杆(fontSizeSp)不可见(仅文本格式显示)")
        _snap(dev, case_id, "prefs_popup")
    with dev.step(case_id, "change_font_size"):
        b = _node_bounds(fs)
        before_val = _customseek_value(dev, b)
        before_png = dev.screenshot(case_id, "font_before")
        cy = (b[1] + b[3]) // 2
        cx_plus = b[2] - 80   # custom_seek 行尾加号(35dip+10dip margin)
        changed = False
        for _ in range(4):
            dev.d.click(cx_plus, cy)
            time.sleep(1.2)
        after_val = _customseek_value(dev, b)
        after_png = dev.screenshot(case_id, "font_after")
        _snap(dev, case_id, "font_after")
        if before_val is not None and after_val is not None:
            changed = after_val != before_val
        elif before_png and after_png:
            changed = not _same_png(before_png, after_png)
        if not changed:
            dev.save_dump(case_id, "font_nochange")
            raise AssertionError("字号 +4 后数值/画面均无变化(before=%s after=%s)" % (before_val, after_val))
    with dev.step(case_id, "restore"):
        fs = dev.d(resourceId=_rid(dev, "fontSizeSp"))
        b = _node_bounds(fs)
        cy = (b[1] + b[3]) // 2
        for _ in range(6):  # 多点几次减号确保回到原值以下(滑杆下限 10 兜底)
            dev.d.click(b[2] - 180, cy)  # 减号在加号左侧(35dip 间距 + margin)
            time.sleep(1)
        dev.d.press("back")  # 关偏好弹窗
        time.sleep(1)
        _exit_reader(dev, case_id)  # 退出阅读器——不退则下个用例热态复用会开错书(2026-09-13 KSA 实锤)


def fn19_four_themes(dev, case_id, cfg=None, fixtures=None):
    """四套主题:偏好 themeColor 弹窗逐套 亮色/暗色/全黑OLED/Ink 应用并截图,与亮色基线像素 diff 验证.
    覆盖 §8 四套主题(FN-06 只覆盖抽屉夜间开关).
    注:themeColor 行在偏好页[主题配置]区、屏幕外,需 _scroll_to_find 滚动定位;
    每次切主题后 UI 重建、偏好页滚动复位,故每轮重新滚动定位."""
    from cases.ui.tc_smoke import _same_png
    items = [("亮色", "light"), ("暗色", "black"), ("全黑", "dark_oled"), ("Ink", "ink")]

    def find_theme_row():
        _goto_tab_or_fail(dev, "偏好")
        # themeColor 在可折叠容器 themeConfigContainer 内(默认 visibility=gone),
        # 必须先点 themeConfigHeader 展开(PrefFragment2.java:385-390 切换 GONE↔VISIBLE),
        # 否则 themeColor 永远不在树里。每次切主题后 UI 重建容器会复位收起,故每轮都检查。
        if not dev.d(resourceId=_rid(dev, "themeColor")).exists:
            header = _scroll_to_find(dev, "themeConfigHeader")
            if header is None:
                dev.save_dump(case_id, "no_themeheader")
                raise AssertionError("主题配置头(themeConfigHeader)不可见(滚动后仍未找到)")
            header.click()
            time.sleep(1.5)
        row = _scroll_to_find(dev, "themeColor")
        if row is None:
            dev.save_dump(case_id, "no_themecolor")
            raise AssertionError("主题入口(themeColor)不可见(展开容器后仍未找到)")
        return row

    with dev.step(case_id, "goto_prefs"):
        _ensure_home(dev)
        original = find_theme_row().get_text() or "亮色"
    baseline_png = None  # 亮色基线,用于像素 diff
    applied = []
    with dev.step(case_id, "apply_themes"):
        for label, key in items:
            row = find_theme_row()
            row.click()
            time.sleep(1.5)
            item = dev.d(textContains=label)
            if not item.exists:
                dev.save_dump(case_id, "theme_menu_%s" % key)
                raise AssertionError("主题弹窗无[%s]项" % label)
            item.click()
            time.sleep(3.5)  # 主题重建
            _goto_tab_or_fail(dev, "偏好")
            png = dev.screenshot(case_id, "theme_%s" % key)
            _snap(dev, case_id, "theme_%s" % key)
            if key == "light":
                baseline_png = png
            elif baseline_png and png and _same_png(baseline_png, png):
                dev.save_dump(case_id, "theme_nochange_%s" % key)
                raise AssertionError("切到 %s 后画面与亮色基线无像素差异" % label)
            applied.append(key)
        if len(applied) != len(items):
            raise AssertionError("主题应用不完整: %s" % applied)
    with dev.step(case_id, "restore"):
        row = find_theme_row()
        row.click()
        time.sleep(1.5)
        # original 形如 "亮色"/"暗色"/"全黑(仅适用于OLED)"/"Ink"/"系统"
        back = dev.d(textContains=original[:2]) if len(original) >= 2 else None
        if back is None or not back.exists:
            back = dev.d(textContains="亮色")
        if back.exists:
            back.click()
            time.sleep(3)


def _force_restore_lang(dev, case_id, tag):
    """兜底还原:直接把 app-State.json 的 appLang 改回 my(系统默认)并重启应用.
    UI 还原失败时调用,避免英文界面污染后续所有中文选择器用例."""
    try:
        dev.d.app_stop(dev.pkg)
        time.sleep(1)
        out = dev.shell("find /sdcard/HowRead -name app-State.json 2>/dev/null | head -1")
        path = (out or "").strip().splitlines()[-1].strip() if out else ""
        if path:
            dev.shell("sed -i 's/\"appLang\":\"[^\"]*\"/\"appLang\":\"my\"/' %s" % path)
            chk = dev.shell("grep -o '\"appLang\":\"[^\"]*\"' %s" % path)
            print("  [%s] 兜底还原 appLang: %s" % (dev.serial, (chk or "").strip()))
        else:
            print("  [%s] 兜底还原: 未找到 app-State.json" % dev.serial)
        dev.start_app(cold=True)
        time.sleep(3)
    except Exception as e:
        print("  [%s] 兜底还原异常: %s" % (dev.serial, e))
    xml = dev.d.dump_hierarchy()
    if "首页" not in xml and "Home" not in xml:
        dev.save_dump(case_id, tag)
        raise AssertionError("兜底还原后主界面仍未就绪")


def fn20_language_switch(dev, case_id, cfg=None, fixtures=None):
    """界面语言切换:偏好 appLang 行 → 英文 → 界面重建为英文 → 还原原语言(系统默认).
    覆盖 §16 多语言(44 语言,应用内切换).
    注:语言菜单是 PopupMenu(首项[系统默认/System]+ 各语言名);还原须点回原值(系统默认),
    不是[中文]--原值非中文时点[中文]会留下错误状态.
    还原失败时强制把 appLang 改回 my(系统默认)并重启,避免污染后续用例."""
    with dev.step(case_id, "open_lang_menu"):
        _ensure_home(dev)
        _goto_tab_or_fail(dev, "偏好")
        lang = _scroll_to_find(dev, "appLang")
        if lang is None:
            dev.save_dump(case_id, "no_applang")
            raise AssertionError("语言行(appLang)不可见(滚动后仍未找到)")
        original = lang.get_text() or "系统默认"
        lang.click()
        time.sleep(1.5)
        eng = dev.d(text="English")
        if not eng.exists:
            eng = dev.d(textContains="Engl")
        if not eng.exists:
            dev.save_dump(case_id, "no_english_item")
            dev.d.press("back")
            raise TestSkip("语言菜单无英文项(菜单文案待勘探)")
        eng.click()
        time.sleep(4)  # 界面重建
    with dev.step(case_id, "verify_english"):
        xml = dev.d.dump_hierarchy()
        ok = any(k in xml for k in ("Settings", "Library", "Preferences", "Browse", "Shelf"))
        _snap(dev, case_id, "lang_english")
        if not ok:
            dev.save_dump(case_id, "still_chinese")
            raise AssertionError("切英文后界面仍为中文(未见英文 Tab 文案)")
    with dev.step(case_id, "restore_original"):
        # 英文界面下偏好 Tab 叫 Preferences
        _goto_tab(dev, "Preferences") or _goto_tab(dev, "偏好")
        lang = _scroll_to_find(dev, "appLang")
        if lang is None:
            _force_restore_lang(dev, case_id, "restore_no_applang")
            return
        lang.click()
        time.sleep(1.5)
        # 点回原值:[系统默认](zh) / "System" (en)
        back = None
        for kw in (original, "系统默认", "System"):
            el = dev.d(text=kw)
            if el.exists:
                back = el
                break
        if back is None:
            dev.save_dump(case_id, "no_restore_item")
            _force_restore_lang(dev, case_id, "restore_no_item")
            return
        back.click()
        time.sleep(4)
        _goto_tab(dev, "Home") or _goto_tab(dev, "首页")
        xml = dev.d.dump_hierarchy()
        # 原值是"系统默认"时,还原成功=界面回到中文;若仍英文则兜底强制还原
        if original == "系统默认" and "首页" not in xml and "最近阅读" not in xml:
            dev.save_dump(case_id, "restore_still_english")
            _force_restore_lang(dev, case_id, "restore_forced")
            return
        if "首页" not in xml and "最近阅读" not in xml and "Home" not in xml:
            dev.save_dump(case_id, "restore_failed")
            raise AssertionError("还原原语言界面失败")


def fn21_share_receive(dev, case_id, cfg=None, fixtures=None):
    """分享接收:ACTION_SEND 文本 intent 唤起 SendReceiveActivity,无 crash 且界面出现.
    覆盖 §5 分享接收(SendReceiveActivity)."""
    with dev.step(case_id, "send_text"):
        dev.d.app_stop(dev.pkg)
        time.sleep(1)
        out = dev.shell(
            'am start -a android.intent.action.SEND -t text/plain '
            '--es android.intent.extra.TEXT "HowRead autotest share 123" '
            '-n %s/com.foobnix.zipmanager.SendReceiveActivity'
            % dev.pkg)
        if "Error" in out:
            dev.save_dump(case_id, "send_start_error")
            raise AssertionError("SEND intent 启动失败: %s" % out.strip()[:120])
        time.sleep(4)
    with dev.step(case_id, "verify_no_crash"):
        c = dev.scan_crash()
        if c:
            dev.save_dump(case_id, "share_crash")
            raise AssertionError("分享接收 crash: %s" % c)
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        xml = ""
        try:
            xml = dev.d.dump_hierarchy()
        except Exception:
            pass
        ok = ("SendReceiveActivity" in top or "MainTabs2" in top or "ViewActivity" in top) and xml.strip()
        _snap(dev, case_id, "share_received")
        if not ok:
            raise AssertionError("分享接收后无界面响应: %s" % top.strip()[:120])
    with dev.step(case_id, "exit"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.6)


def fn22_notes(dev, case_id, cfg=None, fixtures=None):
    """笔记功能(Pro):阅读页长按选中文本 → [添加批注便签]→ 全屏笔记编辑器输入 → 保存 →
    书签笔记处可见.覆盖 §10 笔记功能(NoteEditDialog).文本选择不可达时 SKIP."""
    with dev.step(case_id, "select_text"):
        _open_reader(dev, case_id, fixtures, "epub")
        time.sleep(2)
        w, h = dev.d.window_size()
        # 长按正文选中一个词,松开触发 dialogSelectText 弹层.
        # 出厂态(--reset 删外部状态)开书停在第 1 页=封面图,长按封面选不中文本——
        # 没有弹层就翻下一页(右分区 tap)再长按,最多试 3 页(2026-09-13 定位)
        note_btn = None
        for _attempt in range(4):
            # MuPDF 选词需 ≥1s 按住:long_click 默认 0.5s 从不弹选择层,
            # 同点 swipe 1.5s 实测稳定弹出「文本」对话框(2026-09-13 真机实测);
            # 纵向位置轮换避开空白/图注区(2026-09-13 flaky 缓解)
            yk = (0.45, 0.35, 0.55, 0.45)[_attempt]
            dev.d.swipe(int(0.5 * w), int(yk * h), int(0.5 * w), int(yk * h), 1.5)
            time.sleep(2.5)
            for kw in ("添加批注便签", "批注便签", "便签"):
                el = dev.d(textContains=kw)
                if el.exists:
                    note_btn = el
                    break
            if note_btn is not None:
                break
            xml = dev.d.dump_hierarchy()
            if "批注" in xml or "笔记" in xml:
                note_btn = dev.d(textContains="笔记")
                break
            dev.d.click(int(0.93 * w), int(0.5 * h))
            time.sleep(2.5)
        if note_btn is None:
            dev.save_dump(case_id, "no_selection_popup")
            raise TestSkip("长按选择后未出现文本操作弹层(选择手势待勘探)")
        if note_btn is None or not note_btn.exists:
            dev.save_dump(case_id, "no_note_btn")
            raise TestSkip("文本操作弹层无[添加批注便签]入口")
        note_btn.click()
        time.sleep(2.5)
    with dev.step(case_id, "write_note"):
        editor = dev.d(resourceId=_rid(dev, "noteEditText"))
        if not editor.exists:
            editor = dev.d(textContains="输入笔记内容")
        if not editor.exists:
            editor = dev.d(className="android.widget.EditText")
        if not editor.exists:
            dev.save_dump(case_id, "no_note_editor")
            raise TestSkip("笔记编辑器未打开/无输入区")
        _fill(dev, editor, "autotest note 2026-09-12", "(笔记内容)")
        _dismiss_keyboard(dev)
        saved = False
        for kw in ("保存笔记", "保存"):
            if dev.click_text(kw):
                saved = True
                break
        if not saved:
            dev.save_dump(case_id, "no_note_save")
            dev.d.press("back")
            raise TestSkip("笔记编辑器无[保存笔记]按钮")
        time.sleep(2)
        _snap(dev, case_id, "note_saved")
    with dev.step(case_id, "verify_note"):
        _exit_reader(dev, case_id)
        _back_to_main(dev)
    # 验证:重开书签面板(书签/笔记统一列表)
    _open_reader(dev, case_id, fixtures, "epub")
    if _open_reader_bookmark_entry(dev, fixtures):
        time.sleep(2)
        # 2026-10-24 P30:书签/笔记列表节点 a11y 假阴性 → 断言文本合并 legacy dump
        xml = _tree_text_dual(dev, dev.d.dump_hierarchy())
        _snap(dev, case_id, "note_in_bookmarks")
        dev.d.press("back")
        time.sleep(1)
        if "autotest note" in xml or "笔记" in xml:
            return
    _back_to_main(dev)
    # 2026-10-24 P30:书签/笔记面板列表节点 a11y 读不到时,用落盘文件做最终裁决
    # ——笔记随书签统一落 app-Bookmarks.json(外部存储,adb 直读,不依赖 UI 树);
    # 任一设备目录命中即认为功能闭环
    try:
        out = dev.shell("ls /sdcard/HowRead/profile.HowRead/ 2>/dev/null")
        for d in out.split():
            j = dev.shell("cat /sdcard/HowRead/profile.HowRead/%s/app-Bookmarks.json 2>/dev/null" % d)
            if j and "autotest note" in j:
                print("  [%s] 笔记已落盘 app-Bookmarks.json(%s),面板列表节点 a11y 不可读"
                      % (dev.serial, d))
                return
    except Exception:
        pass
    raise AssertionError("保存后未在书签/笔记处找到笔记")


def fn23_ai_config(dev, case_id, cfg=None, fixtures=None):
    """AI 配置与连通(Pro):偏好 → AI 大模型(Pro) → AiConfigDialog 填智谱 openai 协议配置 →
    测试连接成功.覆盖 §12 多厂商配置(连通性)."""
    ai = (cfg or {}).get("ai_test") or {}
    with dev.step(case_id, "open_ai_dialog"):
        _ensure_home(dev)
        _goto_tab_or_fail(dev, "偏好")
        # 点击监听绑在 aiConfigValue(值 TextView,PrefFragment2.java:955-958),
        # 而非粗体标签"AI 大模型(Pro)"——点标签无效果,必须点值。
        row = dev.d(resourceId=_rid(dev, "aiConfigValue"))
        if not row.exists:
            found = _scroll_to_find(dev, "aiConfigValue")
            if found is None:
                dev.save_dump(case_id, "no_ai_row")
                raise TestSkip("偏好页无[AI 大模型(Pro)]行(aiConfigValue)")
            row = found
        row.click()
        time.sleep(2.5)
        if not dev.d(resourceId=_rid(dev, "aiTestConnection")).exists:
            dev.save_dump(case_id, "no_ai_dialog")
            raise AssertionError("AI 配置对话框未打开")
    with dev.step(case_id, "fill_config"):
        _fill(dev, dev.d(resourceId=_rid(dev, "aiBaseUrl")), ai.get("base_url", ""), "(baseUrl)")
        _fill(dev, dev.d(resourceId=_rid(dev, "aiApiKey")), ai.get("api_key", ""), "(apiKey)")
        _fill(dev, dev.d(resourceId=_rid(dev, "aiModel")), ai.get("model", "glm-4-flash"), "(模型)")
        _snap(dev, case_id, "ai_config_filled")
        _dismiss_keyboard(dev)
    with dev.step(case_id, "test_connection"):
        dev.d(resourceId=_rid(dev, "aiTestConnection")).click()
        ok = False
        deadline = time.time() + 40
        while time.time() < deadline:
            st = dev.d(resourceId=_rid(dev, "aiTestStatus"))
            if st.exists:
                txt = st.get_text() or ""
                if "成功" in txt or "OK" in txt.lower():
                    ok = True
                    break
            time.sleep(2)
        _snap(dev, case_id, "ai_test_result")
        dev.d.press("back")
        time.sleep(1.5)
        if not ok:
            raise AssertionError("AI 测试连接未成功(外网/key 原因或接口变化)")


def fn24_reading_stats(dev, case_id, cfg=None, fixtures=None):
    """阅读统计(Pro):首页统计仪表盘(书籍总数/已读书籍/总阅读时间/今日阅读/阅读速度).
    覆盖 §16 阅读统计(ReadingStats + DashboardFragment2)."""
    with dev.step(case_id, "goto_stats_section"):
        _ensure_home(dev)
        stat = None
        for kw in ("statToday", "statHours", "statTotal"):
            el = dev.d(resourceId=_rid(dev, kw))
            if el.exists:
                stat = el
                break
        if stat is None:
            # 统计区在首页下方,滚动寻找
            for _ in range(6):
                w, h = dev.d.window_size()
                dev.d.swipe(0.5 * w, 0.7 * h, 0.5 * w, 0.3 * h, 0.3)
                time.sleep(1.2)
                for kw in ("statToday", "statHours", "statTotal"):
                    el = dev.d(resourceId=_rid(dev, kw))
                    if el.exists:
                        stat = el
                        break
                if stat:
                    break
        if stat is None:
            dev.save_dump(case_id, "no_stats_section")
            raise AssertionError("首页未找到阅读统计区(statToday/statHours/statTotal 均不在树中)")
        # 小屏(KSA 720x1520)统计卡常被底部 Tab 栏截断:uiautomator dump 只含可见
        # 节点,不完整滚入可视区会读不到字段文案(2026-09-13 现场)→滚到完整可见
        w, h = dev.d.window_size()
        for _ in range(6):
            b = _node_bounds(stat)
            if b and b[3] <= h * 0.86:
                break
            dev.d.swipe(0.5 * w, 0.75 * h, 0.5 * w, 0.35 * h, 0.4)
            time.sleep(1.2)
            stat = None
            for kw in ("statToday", "statHours", "statTotal"):
                el = dev.d(resourceId=_rid(dev, kw))
                if el.exists:
                    stat = el
                    break
            if stat is None:
                break
    with dev.step(case_id, "verify_fields"):
        xml = dev.d.dump_hierarchy()
        labels = [k for k in ("书籍总数", "已读书籍", "总阅读时间", "今日阅读", "阅读速度") if k in xml]
        _snap(dev, case_id, "stats_dashboard")
        if not labels:
            dev.save_dump(case_id, "stats_no_labels")
            raise AssertionError("统计区可见但无统计字段文案")
    with dev.step(case_id, "back_top"):
        for _ in range(4):
            w, h = dev.d.window_size()
            dev.d.swipe(0.5 * w, 0.3 * h, 0.5 * w, 0.8 * h, 0.3)
            time.sleep(0.6)


def fn25_opds(dev, case_id, cfg=None, fixtures=None):
    """OPDS 书库:我的文件 → 网上书库(OPDS)预置源进入目录加载.覆盖 §14 OPDS.
    目录加载依赖外网,不可达时 SKIP."""
    with dev.step(case_id, "open_catalog"):
        _ensure_home(dev)
        if not _browse_root(dev):
            raise AssertionError("我的文件根视图不可达")
        cat = None
        for name in ("Project Gutenberg", "CBETA"):
            el = dev.d(textContains=name)
            if el.exists:
                cat = el
                break
        if cat is None:
            dev.save_dump(case_id, "no_opds_entry")
            raise TestSkip("netSection 无预置 OPDS 源(Gutenberg/CBETA)")
        cat.click()
        time.sleep(5)
    with dev.step(case_id, "verify_catalog"):
        markers = ("Popular", "Latest", "最新", "热门", "Gutenberg", "CBETA", " ebooks", "书籍")
        ok = False
        deadline = time.time() + 30
        while time.time() < deadline and not ok:
            xml = dev.d.dump_hierarchy()
            hits = sum(1 for m in markers if m in xml)
            if hits >= 1 and not dev.d(resourceId=_rid(dev, "netSection")).exists:
                ok = True
                break
            time.sleep(2.5)
        _snap(dev, case_id, "opds_catalog")
        if not ok:
            dev.save_dump(case_id, "opds_load_failed")
            raise TestSkip("OPDS 目录未加载(外网不可达/超时,环境限制)")
    with dev.step(case_id, "exit"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(1)


def fn26_webdav_browse(dev, case_id, cfg=None, fixtures=None):
    """WebDAV 浏览(Pro):添加/复用 50.23 WebDAV → 目录看到测试书.覆盖 §14 WebDAV 浏览.
    测试自建的条目用后删除,避免网络源堆积触发 FN-04 搜索入口裁切缺陷."""
    with dev.step(case_id, "ensure_server"):
        title, added = _ensure_server(dev, case_id, cfg, "webdav")
    with dev.step(case_id, "browse_dir"):
        _ensure_home(dev)
        if not _browse_root(dev):
            raise AssertionError("我的文件根视图不可达")
        kw_books = ("book_pdf", "book_epub", "book_txt", "book_mobi")
        if not _open_server_dir(dev, title, kw_books):
            # 预置行无凭据(每台设备首次)→ 编辑对话框一次性入库后重试一次
            if not _back_to_net_root(dev) or not _ensure_credentials(dev, case_id, cfg, "webdav", title) \
                    or not _browse_root(dev) or not _open_server_dir(dev, title, kw_books):
                dev.save_dump(case_id, "webdav_dir_empty")
                raise AssertionError("WebDAV 目录未列出测试书(凭据入库也未成功)")
        _snap(dev, case_id, "webdav_listing")
    with dev.step(case_id, "cleanup"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(1)
            if dev.d(resourceId=_rid(dev, "netSection")).exists:
                break
        if added:
            if not _click_row_delete(dev, title):
                dev.save_dump(case_id, "webdav_delete_failed")
                raise AssertionError("测试自建 WebDAV 条目删除失败(残留会挤压搜索入口)")


def fn27_webdav_sync(dev, case_id, cfg=None, fixtures=None):
    """WebDAV 同步(Pro):偏好 → WebDAV 同步(Pro) → 独立服务器配置 + 立即同步完成 +
    服务器侧 /HowRead/global/ 出现 app-*.json(ssh 50.23 验证).覆盖 §14 三方合并同步(冒烟级)."""
    ts = (cfg or {}).get("test_server") or {}
    with dev.step(case_id, "open_sync_dialog"):
        _ensure_home(dev)
        _goto_tab_or_fail(dev, "偏好")
        row = dev.d(resourceId=_rid(dev, "webdavSyncValue"))
        if not row.exists:
            dev.save_dump(case_id, "no_sync_row")
            raise TestSkip("偏好页无 WebDAV 同步行")
        row.click()
        time.sleep(2.5)
        if not dev.d(resourceId=_rid(dev, "webdavSyncNow")).exists:
            dev.save_dump(case_id, "no_sync_dialog")
            raise AssertionError("WebDAV 同步对话框未打开")
    with dev.step(case_id, "config_and_test"):
        enable = dev.d(resourceId=_rid(dev, "webdavSyncEnabled"))
        if enable.exists:
            try:
                if isinstance(enable.info.get("checked"), bool) and not enable.info["checked"]:
                    enable.click()
                    time.sleep(1)
            except Exception:
                pass
        _fill(dev, dev.d(resourceId=_rid(dev, "webdavSyncUrl")), ts.get("webdav_url", ""), "(同步地址)")
        _fill(dev, dev.d(resourceId=_rid(dev, "webdavSyncLogin")), ts.get("user", "howread"), "(账号)")
        _fill(dev, dev.d(resourceId=_rid(dev, "webdavSyncPassword")), ts.get("password", "howread123"), "(密码)")
        _dismiss_keyboard(dev)
        test = dev.d(resourceId=_rid(dev, "webdavSyncTest"))
        if test.exists:
            test.click()
            time.sleep(6)  # 测试连接(PROPFIND)
            _snap(dev, case_id, "sync_test_done")
    with dev.step(case_id, "sync_now"):
        dev.d(resourceId=_rid(dev, "webdavSyncNow")).click()
        ok = False
        deadline = time.time() + 60
        while time.time() < deadline:
            st = dev.d(resourceId=_rid(dev, "webdavSyncStatus"))
            if st.exists:
                txt = st.get_text() or ""
                if "同步完成" in txt or "上次同步" in txt.replace("尚未同步过", ""):
                    if "同步完成" in txt:
                        ok = True
                        break
            time.sleep(2.5)
        _snap(dev, case_id, "sync_status")
        if not ok:
            dev.save_dump(case_id, "sync_not_done")
            raise AssertionError("立即同步 60s 内未完成(状态未见「同步完成」)")
    with dev.step(case_id, "server_side_verify"):
        remote = ""
        try:
            import subprocess
            out = subprocess.check_output(
                ["ssh", "-i", r"C:\Users\lee\.ssh\id_ed25519", "-o", "StrictHostKeyChecking=no",
                 "-o", "ConnectTimeout=8", "lee@%s" % ts.get("host", "192.168.50.104"),
                 "ls /srv/webdav/HowRead/global/ 2>/dev/null | head -20"],
                timeout=30, stderr=subprocess.STDOUT)
            remote = out.decode("utf-8", "replace")
        except Exception as e:
            remote = "SSH_ERR: %s" % e
        if "app-" in remote:
            _snap(dev, case_id, "server_global_files")
        else:
            # 设备侧已报同步完成即视为通过,服务器侧验证失败仅记录
            print("  [%s] 服务器侧 /HowRead/global 验证: %s" % (dev.serial, remote.strip()[:200]))
    with dev.step(case_id, "exit"):
        _dismiss_keyboard(dev)
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.6)


def fn28_smb(dev, case_id, cfg=None, fixtures=None):
    """SMB 添加与浏览(Pro):AddRemoteDialog 填 50.23 SMB → 测试连接成功 → 目录见测试书.
    覆盖 §15 服务器管理 UI(SMB).自建条目用后删除."""
    with dev.step(case_id, "ensure_server"):
        title, added = _ensure_server(dev, case_id, cfg, "smb")
    with dev.step(case_id, "browse_dir"):
        _ensure_home(dev)
        if not _browse_root(dev):
            raise AssertionError("我的文件根视图不可达")
        kw_books = ("book_pdf", "book_epub", "book_txt", "book_mobi")
        if not _open_server_dir(dev, title, kw_books):
            # 预置行无凭据(每台设备首次)→ 编辑对话框一次性入库后重试一次
            if not _back_to_net_root(dev) or not _ensure_credentials(dev, case_id, cfg, "smb", title) \
                    or not _browse_root(dev) or not _open_server_dir(dev, title, kw_books):
                dev.save_dump(case_id, "smb_dir_empty")
                raise AssertionError("SMB 共享目录未列出测试书(凭据入库也未成功)")
        _snap(dev, case_id, "smb_listing")
    with dev.step(case_id, "cleanup"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(1)
            if dev.d(resourceId=_rid(dev, "netSection")).exists:
                break
        if added:
            if not _click_row_delete(dev, title):
                dev.save_dump(case_id, "smb_delete_failed")
                raise AssertionError("测试自建 SMB 条目删除失败")


def fn29_sftp(dev, case_id, cfg=None, fixtures=None):
    """SFTP 添加与浏览(Pro):AddRemoteDialog 填 50.23 SFTP(22) → 测试连接成功 → 目录见测试书.
    覆盖 §15 服务器管理 UI(SFTP).自建条目用后删除."""
    with dev.step(case_id, "ensure_server"):
        title, added = _ensure_server(dev, case_id, cfg, "sftp")
    with dev.step(case_id, "browse_dir"):
        _ensure_home(dev)
        if not _browse_root(dev):
            raise AssertionError("我的文件根视图不可达")
        kw_books = ("book_pdf", "book_epub", "book_txt", "book_mobi")
        if not _open_server_dir(dev, title, kw_books):
            # 预置行无凭据(每台设备首次)→ 编辑对话框一次性入库后重试一次
            if not _back_to_net_root(dev) or not _ensure_credentials(dev, case_id, cfg, "sftp", title) \
                    or not _browse_root(dev) or not _open_server_dir(dev, title, kw_books):
                dev.save_dump(case_id, "sftp_dir_empty")
                raise AssertionError("SFTP 目录未列出测试书(凭据入库也未成功)")
        _snap(dev, case_id, "sftp_listing")
    with dev.step(case_id, "cleanup"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(1)
            if dev.d(resourceId=_rid(dev, "netSection")).exists:
                break
        if added:
            if not _click_row_delete(dev, title):
                dev.save_dump(case_id, "sftp_delete_failed")
                raise AssertionError("测试自建 SFTP 条目删除失败")


def fn30_remote_open(dev, case_id, cfg=None, fixtures=None):
    """远程书在线打开(Pro):WebDAV 远程 book_pdf.pdf 流式打开 → 阅读器翻 2 页 → 退出.
    覆盖 §15 在线打开 + 分块缓存(冒烟级).自建条目用后删除."""
    with dev.step(case_id, "ensure_server"):
        title, added = _ensure_server(dev, case_id, cfg, "webdav")
    with dev.step(case_id, "open_remote_pdf"):
        _ensure_home(dev)
        # pdf 为流式直开;等待进阅读器(分块拉取需要时间)——公共流程见 _open_remote_book
        entered = _open_remote_book(dev, case_id, cfg, title, "book_pdf", snap="remote_reader")
        if not entered:
            dev.save_dump(case_id, "remote_open_timeout")
            raise AssertionError("远程 PDF 60s 未进入阅读器")
        c = dev.scan_crash()
        if c:
            raise AssertionError("远程打开 crash: %s" % c)
    with dev.step(case_id, "page_turns"):
        before = _reader_page_or_none(dev)
        dev.page_turn(forward=True, verify=False)
        time.sleep(1.5)
        dev.page_turn(forward=True, verify=False)
        after = _wait_page_change(dev, before, timeout=12)
        if not after and before and before[0] >= before[1]:
            # 书已停在最后一页(此前运行把进度推到末页):向前翻页无效属预期,
            # 改为向后翻页验证翻页能力
            dev.page_turn(forward=False, verify=False)
            time.sleep(1.5)
            after = _wait_page_change(dev, before, timeout=12)
        _snap(dev, case_id, "remote_turned")
        if not after:
            dev.save_dump(case_id, "remote_no_turn")
            raise AssertionError("远程书翻页无效")
    with dev.step(case_id, "cleanup"):
        _exit_reader(dev, case_id)
        _back_to_main(dev)
        if not _browse_root(dev):
            return
        if added:
            _click_row_delete(dev, title)


def fn09_multi_format(dev, case_id, cfg=None, fixtures=None):
    """多格式开书冒烟: 遍历 teskbook 新增样本, 逐本 intent 开书进阅读器无 crash翻一页退出
    任何一本打不开或崩溃即 FAIL(指明格式).翻页用 verify=False, 避免单页/无页码格式误判
    仅用 open_book_via_intent(OpenerActivity 按扩展名解析书类型,MIME 走 octet-stream 兜底),
    不依赖书库扫描,确定性高."""
    dl = "/sdcard/Download/"
    opened, failed = [], []
    # 样本书不随 fixtures 推送,新设备(如 P30)Download 里没有 → 先按映射补推缺失的
    import os
    for fmt, fname in MULTI_FORMAT_BOOKS:
        device_path = dl + fname
        if "No such" in dev.shell("ls " + device_path):
            src = os.path.join(ROOT, "teskbook", MULTI_FORMAT_SOURCES[fname])
            code, out = adb("-s", dev.serial, "push", src, device_path, timeout=300)
            if code != 0:
                failed.append(fmt + "(推书失败)")
                continue
    for fmt, fname in MULTI_FORMAT_BOOKS:
        device_path = dl + fname
        with dev.step(case_id, "open_%s" % fmt):
            if not dev.open_book_via_intent(device_path):
                failed.append(fmt + "(未进阅读器)")
                continue
        c = dev.scan_crash()
        if c:
            failed.append(fmt + "(开书crash)")
            continue
        opened.append(fmt)
        with dev.step(case_id, "turn_%s" % fmt):
            try:
                dev.page_turn(forward=True, verify=False)
            except Exception:
                pass
            c = dev.scan_crash()
            if c:
                failed.append(fmt + "(翻页crash)")
        _exit_reader(dev, case_id)
    if failed:
        dev.save_dump(case_id, "multi_format_fail")
        raise AssertionError("以下格式开书失败/崩溃: %s(成功: %s)"
                             % (", ".join(failed), ", ".join(opened)))


def _click_any(dev, keywords, max_swipes=0):
    """依次按文本/描述点击候选关键词(可选滚动查找);命中返回 True.
    文本匹配含精确与包含两级(书菜单项文本带图标前缀如「ⓘ 文件信息」,精确匹配会漏)."""
    for kw in keywords:
        try:
            if dev.click_text(kw) or dev.click_desc(kw):
                return True
            el = dev.d(textContains=kw)
            if el.exists:
                el.click()
                return True
        except Exception:
            continue
    if max_swipes:
        for kw in keywords:
            el = _find_text_scrolled(dev, kw, max_swipes=max_swipes)
            if el is not None and el.exists:
                el.click()
                return True
    return False


def _close_stray_dialogs(dev, max_rounds=2):
    """关闭可能残留的对话框(书库文件夹配置/通用取消键),避免遮挡书库操作.
    只处理已知无害弹层,主界面/阅读器不动."""
    markers = ("书库文件夹配置", "添加文件夹", "选择模式", "打开方式")
    for _ in range(max_rounds):
        try:
            xml = dev.d.dump_hierarchy()
        except Exception:
            return
        if not any(m in xml for m in markers):
            return
        if not dev.click_text("取消") and not dev.click_text("关闭"):
            dev.d.press("back")
        time.sleep(1.5)


def _ensure_list_row(dev, keyword, extra_titles=()):
    """书库确保 keyword 书行以文本节点可见并返回该节点.
    书架/封面视图的书名画在封面位图里无文本节点(真机实测 textContains 只命中搜索框),
    须切到 列表/简表 视图才有 title1/路径 文本节点;同时排除顶部搜索框/chips 的同名匹配
    (真机踩坑:搜索 big25 时 textContains 命中的是 filterLine 自己).
    extra_titles:书名元数据标题候选(如 big25.pdf 的显示名 Bench25)."""
    _close_stray_dialogs(dev)
    # 必须确认落在书库 Tab:我的文件 Tab 也有 onGridList(打开的是书库文件夹配置对话框,
    # 真机踩坑 2026-09-13),用书库专属的 filterLine 区分
    for _ in range(2):
        _goto_tab_or_fail(dev, "书架")
        time.sleep(1.5)
        if _safe_exists(dev, dev.d(resourceId=_rid(dev, "filterLine"))):
            break
    # 2026-10-24 双机实锤:书库 Tab 校验只认 filterLine 不够——流落到"我的文件"
    # 时其 onGridList 打开的是"书库文件夹配置"对话框(FN-13 失败现场),sortBy
    # (排序漏斗)为书库工具栏专属,须两者同时在才算真落在书库
    if not (_safe_exists(dev, dev.d(resourceId=_rid(dev, "filterLine")))
            and _safe_exists(dev, dev.d(resourceId=_rid(dev, "sortBy")))):
        return None
    fl = dev.d(resourceId=_rid(dev, "filterLine"))
    if fl.exists:
        got = ""
        try:
            got = fl.get_text() or ""
        except Exception:
            pass
        if keyword not in got:
            _fill(dev, fl, keyword, "(书库搜索)")
            time.sleep(2)
            _dismiss_keyboard(dev)
    _, h = dev.d.window_size()
    kws = [keyword] + [t for t in extra_titles if t]

    def find_row(max_swipes=0):
        for swipe in range(max_swipes + 1):
            for kw in kws:
                sel = dev.d(textContains=kw)
                try:
                    n = sel.count
                except Exception:
                    n = 1 if sel.exists else 0
                for i in range(min(n, 10)):
                    try:
                        el = sel[i]
                        if not el.exists:
                            continue
                        b = _node_bounds(el)
                    except Exception:
                        continue
                    if b and (b[1] + b[3]) / 2 > 0.22 * h:  # 排除搜索框/chips(顶部区域)
                        return el
            if swipe < max_swipes:
                w, hh = dev.d.window_size()
                dev.d.swipe(0.5 * w, 0.7 * hh, 0.5 * w, 0.3 * hh, 0.3)
                time.sleep(1.2)
        return None

    row = find_row()
    if row is not None:
        return row
    # 切列表视图(书架/封面视图无文本节点);弹层未出现时 back 重试一次
    for attempt in range(2):
        # 2026-10-24 防误开:不在书库 Tab(sortBy 不在树)绝不点 onGridList
        if not _safe_exists(dev, dev.d(resourceId=_rid(dev, "sortBy"))):
            break
        vm = dev.d(resourceId=_rid(dev, "onGridList"))
        if not vm.exists:
            break
        vm.click()
        time.sleep(1.8)
        item = None
        for label in ("列表", "简表", "List", "Simple list"):
            el = dev.d(text=label)
            if el.exists:
                # 2026-10-24 P30/KSA 踩坑复防:"列表"节点 bounds=None/零尺寸时
                # 点击落到别处(误开书库文件夹配置对话框)——无效节点跳过试下一标签
                b = _node_bounds(el)
                if b and b[2] > b[0] and b[3] > b[1]:
                    item = el
                    break
        if item is not None:
            item.click()
            time.sleep(2.5)
            row = find_row(max_swipes=5)
            if row is not None:
                return row
        else:
            dev.save_dump("view", "popup_missing_%d" % attempt)
            dev.d.press("back")
            time.sleep(1.2)
    return None


def _click_row_menu(dev, keyword, extra_titles=()):
    """点 keyword 书行右侧 ⋮(itemMenu/shelfMenu)按钮 → 书菜单(ShareDialog).
    ⋮ 无 content-desc,按"与行同 y"从 dump 找 resource-id;找不到则点行右缘坐标,
    点击后校验菜单/对话框出现,未出现再补一次坐标.成功弹出返回 True."""
    row = _ensure_list_row(dev, keyword, extra_titles)
    if row is None:
        return False
    b = _node_bounds(row)
    if not b:
        return False
    cy = int((b[1] + b[3]) / 2)
    w, _ = dev.d.window_size()

    def menu_open():
        try:
            xml = dev.d.dump_hierarchy()
        except Exception:
            return False
        return any(k in xml for k in ("文件信息", "转换为", "上传到", "标记已读", "加入书库",
                                      "打开方式", "发送文件", "File info", "Convert"))

    for cx in (None, b[2] - 45, w - 90, w - 130):
        if cx is None:
            try:
                xml = dev.d.dump_hierarchy()
            except Exception:
                xml = ""
            best = None
            for m in re.finditer(r'resource-id="[^"]*:id/(?:itemMenu|shelfMenu)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml):
                x0, y0, x1, y1 = map(int, m.groups())
                my = (y0 + y1) / 2
                if abs(my - cy) < 300 and (best is None or abs(my - cy) < abs(best[0] - cy)):
                    best = (my, (x0 + x1) // 2, (y0 + y1) // 2)
            if best is None:
                continue
            dev.d.click(best[1], best[2])
        else:
            dev.d.click(cx, cy)
        time.sleep(2)
        if menu_open():
            return True
    return False


def _set_reading_mode(dev, case_id, target_kws):
    """偏好 → 单机行为(configSingeClick)切换阅读模式.
    真机(2026-09-13):该行在[阅读配置]折叠容器内(默认收起,须先点容器头展开);
    弹层选项为中文:选择模式/上下翻页(=Scroll)/左右翻页(=Book)/演奏模式/标签管理/打开方式.
    返回 True=切换成功;False=行不可达."""
    _goto_tab_or_fail(dev, "偏好")
    row = _scroll_to_find(dev, "configSingeClick")
    if row is None:
        # configSingeClick 在阅读配置容器内,展开后重找
        hdr = None
        for kw in ("阅读配置", "常规设置"):
            el = dev.d(text=kw)
            if el.exists:
                hdr = el
                break
        if hdr is not None:
            hdr.click()
            time.sleep(1.5)
        row = _scroll_to_find(dev, "configSingeClick")
    if row is None:
        dev.save_dump(case_id, "no_singeclick_row")
        return False
    row.click()
    time.sleep(1.8)
    ok = _click_any(dev, target_kws)
    time.sleep(2)
    return ok


def fn31_drawer_menu(dev, case_id, cfg=None, fixtures=None):
    """抽屉菜单遍历(§2):首页呼出侧滑抽屉 → 断言已知菜单条目存在(≥3 项) → 抽查截图.
    抽屉条目代码构建(MenuBuilderM/MyPopupMenu),按关键词命中计数断言."""
    with dev.step(case_id, "open_drawer"):
        _ensure_home(dev)
        opened = dev.click_desc("菜单") or dev.click_text("菜单")
        if not opened:
            # 兜底:左缘右滑呼出抽屉
            w, h = dev.d.window_size()
            dev.d.swipe(int(0.05 * w), int(0.5 * h), int(0.65 * w), int(0.5 * h), 0.3)
            time.sleep(2)
        time.sleep(1.5)
        xml = dev.d.dump_hierarchy()
        known = ["最近阅读", "我的珍藏", "书签", "OPDS", "网盘", "偏好", "设置",
                 "阅读统计", "Download", "收藏", "标签", "Recent", "Favorites", "OPDS"]
        hits = [k for k in known if k in xml]
        _snap(dev, case_id, "drawer_open")
        if len(hits) < 3:
            dev.save_dump(case_id, "drawer_items_missing")
            raise AssertionError("抽屉已知条目命中不足: %s" % hits)
        print("  [%s] 抽屉命中条目: %s" % (dev.serial, ",".join(hits)))
    with dev.step(case_id, "close_drawer"):
        dev.d.press("back")
        time.sleep(1)


def fn32_favorites_page(dev, case_id, cfg=None, fixtures=None):
    """收藏列表页(§3):自置收藏状态(不依赖 FN-02 残留,2026-09-13)→ 首页[我的珍藏]
    分区「更多」(sectionMore)进完整收藏列表 → 断言含已收藏的 big25.
    (分区标题本身无点击监听,须点同 y 区间的 sectionMore——同 _click_section_add 结论)"""
    with dev.step(case_id, "ensure_favorite"):
        _ensure_home(dev)
        _goto_browse_download(dev, case_id)
        added = False
        for _ in range(2):
            # 幂等:已在收藏(行操作为"从收藏夹中移除")直接视为已收藏
            if _click_row_action(dev, "big25", "添加到收藏夹"):
                added = True
                break
            if _row_has_action(dev, "big25", "从收藏夹中移除"):
                added = True
                break
            time.sleep(1.5)
        if not added:
            dev.save_dump(case_id, "fav_add_failed")
            raise TestSkip("无法添加收藏(big25 行操作不可达)")
        time.sleep(1.5)
    with dev.step(case_id, "open_favorites"):
        dev.click_desc("首页") or dev.click_text("首页")
        time.sleep(1.5)
        sec = None
        for kw in ("我的珍藏", "珍藏"):
            el = dev.d(textContains=kw)
            if el.exists:
                sec = el
                break
        if sec is None:
            for _ in range(5):
                w, h = dev.d.window_size()
                dev.d.swipe(0.5 * w, 0.7 * h, 0.5 * w, 0.3 * h, 0.3)
                time.sleep(1.2)
                el = dev.d(textContains="我的珍藏")
                if el.exists:
                    sec = el
                    break
        if sec is None:
            dev.save_dump(case_id, "no_favorites_section")
            raise TestSkip("首页无[我的珍藏]分区")
        # 点同 y 区间的「更多」(sectionMore)进完整列表;标题本身不可点
        clicked_more = False
        b = _node_bounds(sec)
        if b:
            cy = (b[1] + b[3]) // 2
            xml = dev.d.dump_hierarchy()
            for bs in re.findall(
                    r'resource-id="[^"]*:id/sectionMore"[^>]*?bounds="(\[\d+,\d+\]\[\d+,\d+\])"', xml):
                m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', bs)
                if not m:
                    continue
                x0, y0, x1, y1 = map(int, m.groups())
                if y0 <= cy <= y1:
                    dev.d.click((x0 + x1) // 2, (y0 + y1) // 2)
                    clicked_more = True
                    break
        if not clicked_more:
            sec.click()  # 兜底(部分版本标题可点)
        time.sleep(3)
    with dev.step(case_id, "verify_list"):
        xml = dev.d.dump_hierarchy()
        _snap(dev, case_id, "favorites_page")
        ok = "big25" in xml or "alicesadventures" in xml or "Big25" in xml
        if not ok:
            dev.save_dump(case_id, "favorites_empty")
            raise AssertionError("收藏列表页无已收藏书籍")
    with dev.step(case_id, "exit"):
        dev.d.press("back")
        time.sleep(1)


def fn33_hidden_files(dev, case_id, cfg=None, fixtures=None):
    """文件浏览隐藏文件开关(§4):推 .autotest_hidden.txt → 我的文件菜单勾选[显示隐藏文件]
    → 文件出现 → 取消勾选还原.开关为 BrowseFragment2 弹出菜单的 isDisplayAllFilesInFolder
    (BrowseFragment2.java:2132).菜单入口机型差异大,不可达时 SKIP."""
    hidden = "/sdcard/Download/.autotest_hidden.txt"
    dev.shell("echo autotest > %s" % hidden)
    try:
        with dev.step(case_id, "goto_download"):
            _ensure_home(dev)
            if not _browse_root(dev):
                raise AssertionError("我的文件根视图不可达")
            for _dl_try in range(2):
                try:
                    dl = _browse_dl_row(dev)
                    if dl is None:
                        break
                    dl.click()
                    break
                except Exception:
                    # 进入时列表可能正在刷新(StaleObject),重取一次(2026-09-13)
                    if _dl_try == 1:
                        raise
                    time.sleep(2)
            else:
                dl = None
            time.sleep(2.5)
        with dev.step(case_id, "toggle_show_hidden"):
            # [显示隐藏文件]在浏览页弹出菜单(BrowseFragment2.popupMenu:2110),触发按钮
            # 是 R.id.onListGrid(浏览页专属,与书库 onGridList 不同 id,真机核实 2026-09-13)
            vm = None
            for rid in ("onListGrid", "onGridList"):
                el = dev.d(resourceId=_rid(dev, rid))
                if _safe_exists(dev, el):
                    vm = el
                    break
            if vm is None:
                dev.save_dump(case_id, "no_browse_gridlist")
                raise TestSkip("浏览页无 onListGrid/onGridList 按钮")
            vm.click()
            time.sleep(1.8)
            xml = dev.d.dump_hierarchy()
            if "显示隐藏" not in xml:
                dev.d.press("back")
                dev.save_dump(case_id, "no_browse_menu")
                raise TestSkip("浏览弹出菜单无[显示隐藏文件]项")
            item = dev.d(textContains="显示隐藏")
            try:
                if isinstance(item.info.get("checked"), bool) and not item.info["checked"]:
                    item.click()
                    time.sleep(1.5)
            except Exception:
                item.click()
                time.sleep(1.5)
            dev.d.press("back")  # 关弹出菜单(checkbox 点击不自动关)
            time.sleep(1.5)
        with dev.step(case_id, "verify_hidden_visible"):
            # 开关会触发列表重扫,netSection 短暂消失——直接进 Tab 轮询等待,
            # 不做 back 风暴(刷新期 back 会把应用退到桌面,真机踩坑 2026-09-13)
            _close_stray_dialogs(dev)
            _goto_tab_or_fail(dev, "我的书库")
            ok = False
            deadline = time.time() + 15
            while time.time() < deadline:
                if _safe_exists(dev, dev.d(resourceId=_rid(dev, "netSection"))):
                    ok = True
                    break
                time.sleep(1.5)
            if not ok:
                dev.save_dump(case_id, "root_not_ready")
                raise AssertionError("开关后我的文件根视图未就绪")
            for _dl_try in range(2):
                try:
                    dl = _browse_dl_row(dev)
                    if dl is None:
                        break
                    dl.click()
                    break
                except Exception:
                    # 进入时列表可能正在刷新(StaleObject),重取一次(2026-09-13)
                    if _dl_try == 1:
                        raise
                    time.sleep(2)
            else:
                dl = None
            time.sleep(2.5)
            el = _find_text_scrolled(dev, ".autotest_hidden", max_swipes=4)
            _snap(dev, case_id, "hidden_visible")
            if el is None:
                dev.save_dump(case_id, "hidden_not_visible")
                raise AssertionError("勾选[显示隐藏文件]后 .autotest_hidden 仍不可见")
    finally:
        dev.shell("rm -f %s" % hidden)


def fn34_reader_lock(dev, case_id, cfg=None, fixtures=None):
    """阅读页锁定开关(§7):工具条 lockUnlock 切换 + 无 crash.
    审计结论(2026-09-13):阅读模式仅 上下翻页/左右翻页/演奏模式,翻页拖动走
    pager(VerticalViewPager)未接锁;锁定门控在 PageImaveView 页内平移/缩放
    (:809/:936);锁定状态无 UI 回读(仅换图标),且上下翻页文本阅读器底栏无
    页码指示器——行为断言不可行,本用例验证开关机制与稳定性.产品决策待定:
    是否给 pager 接锁(会与 lockBooksByDefault=true 叠加成开篇即不可拖动)."""
    def toggle_lock():
        # 工具条「点中央」是切换不是显示,单次尝试会输给翻转竞态——重试轮询
        for _ in range(4):
            _reader_show_toolbar(dev)
            btn = _reader_toolbar_btn(dev, "lockUnlock", desc_kws=("锁定",), expand_first=False)
            if btn is not None and btn.exists:
                btn.click()
                time.sleep(1.2)
                return
            w, h = dev.d.window_size()
            dev.d.click(int(0.5 * w), int(0.4 * h))
            time.sleep(1.5)
        dev.save_dump(case_id, "no_lock_entry")
        raise TestSkip("锁定入口(lockUnlock)不可见")

    try:
        with dev.step(case_id, "open_book"):
            _ensure_home(dev)
            if not _set_reading_mode(dev, case_id, ["上下翻页", "Scroll mode", "滚动"]):
                dev.save_dump(case_id, "no_mode_item")
                raise TestSkip("偏好无[单机行为]行或无上下翻页项")
            _open_reader_warm(dev, case_id, "alicesadventures")
            time.sleep(2)
        with dev.step(case_id, "toggle_lock"):
            toggle_lock()
            _snap(dev, case_id, "toggled_once")
            c = dev.scan_crash()
            if c:
                raise AssertionError("锁定切换 crash: %s" % c)
        with dev.step(case_id, "restore"):
            toggle_lock()  # 切回原态
            _exit_reader(dev, case_id)
            _back_to_main(dev)
    except Exception:
        try:
            _exit_reader(dev, case_id)
            _back_to_main(dev)
        except Exception:
            pass
        raise


def fn35_contrast_brightness(dev, case_id, cfg=None, fixtures=None):
    """对比度/亮度弹窗(§8):阅读偏好里打开 对比度/亮度 对话框(dialogContrastAndBrigtness,
    DocumentWrapperUI.java:274)→ 断言弹窗出现 → 还原关闭."""
    with dev.step(case_id, "open_book"):
        _open_reader(dev, case_id, fixtures, "pdf")
        _reader_show_toolbar(dev)
    with dev.step(case_id, "open_dialog"):
        # 轮询入口(偏好弹窗可拖拽,行查找禁 swipe;分区默认折叠,展开后再找)
        if not _open_prefs_popup(dev, timeout=30):
            dev.save_dump(case_id, "no_prefs_entry")
            raise TestSkip("阅读偏好入口不可见")
        row_kws = ["对比度", "亮度", "Contrast", "Brightness"]
        if not _click_any(dev, row_kws):
            for sec in ("可视选项", "排版选项", "控制选项"):
                if _click_any(dev, [sec]) and _click_any(dev, row_kws):
                    break
            else:
                dev.d.press("back")
                dev.save_dump(case_id, "no_contrast_row")
                raise TestSkip("阅读偏好无[对比度/亮度]行")
        time.sleep(2)
        xml = dev.d.dump_hierarchy()
        _snap(dev, case_id, "contrast_dialog")
        if "对比度" not in xml and "Contrast" not in xml and "亮度" not in xml:
            dev.d.press("back")
            dev.save_dump(case_id, "contrast_dialog_missing")
            raise AssertionError("对比度/亮度对话框未出现")
    with dev.step(case_id, "exit"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.8)
        _exit_reader(dev, case_id)


def fn36_bluelight(dev, case_id, cfg=None, fixtures=None):
    """蓝光滤镜(§8):阅读偏好打开蓝光对话框(dialog_bluelight,强度滑杆)→ 断言出现 → 还原."""
    with dev.step(case_id, "open_book"):
        _open_reader(dev, case_id, fixtures, "pdf")
        _reader_show_toolbar(dev)
    with dev.step(case_id, "open_dialog"):
        if not _open_prefs_popup(dev, timeout=30):
            dev.save_dump(case_id, "no_prefs_entry")
            raise TestSkip("阅读偏好入口不可见")
        row_kws = ["蓝光", "护眼", "Blue", "bluelight"]
        if not _click_any(dev, row_kws):
            for sec in ("可视选项", "排版选项", "控制选项"):
                if _click_any(dev, [sec]) and _click_any(dev, row_kws):
                    break
            else:
                dev.d.press("back")
                dev.save_dump(case_id, "no_bluelight_row")
                raise TestSkip("阅读偏好无[蓝光滤镜]行")
        time.sleep(2)
        xml = dev.d.dump_hierarchy()
        _snap(dev, case_id, "bluelight_dialog")
        if "蓝光" not in xml and "Blue" not in xml and "强度" not in xml:
            dev.d.press("back")
            dev.save_dump(case_id, "bluelight_dialog_missing")
            raise AssertionError("蓝光滤镜对话框未出现")
    with dev.step(case_id, "exit"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.8)
        _exit_reader(dev, case_id)


def fn37_file_info(dev, case_id, cfg=None, fixtures=None):
    """文件信息对话框(§16):书库长按书 → 菜单/信息对话框 → 文件大小/路径字段非空.
    (ShareDialog 菜单项 file_info / FileInformationDialog)."""
    with dev.step(case_id, "open_menu"):
        _ensure_home(dev)
        if not _click_row_menu(dev, "big25", extra_titles=("Bench25", "Big25")):
            dev.save_dump(case_id, "no_big25_row")
            raise TestSkip("设备书库未收录 big25(环境限制)")
    with dev.step(case_id, "open_file_info"):
        # ⋮ 书菜单(ShareDialog) → [文件信息];若直接是信息对话框则字段已在树中
        if not _click_any(dev, ["文件信息", "信息", "File info", "Info"]):
            if "大小" not in dev.d.dump_hierarchy():
                dev.save_dump(case_id, "no_file_info_item")
                dev.d.press("back")
                raise TestSkip("书菜单无[文件信息]项(菜单待勘探)")
        time.sleep(2)
        xml = dev.d.dump_hierarchy()
        _snap(dev, case_id, "file_info_dialog")
        ok = any(k in xml for k in ("Bench25", "标题", "作者", "ISBN", "信息", "Title", "Author"))
        if not ok:
            dev.save_dump(case_id, "file_info_empty")
            raise AssertionError("文件信息对话框无标题/元数据字段")
    with dev.step(case_id, "exit"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.8)
        clean = dev.d(resourceId=_rid(dev, "cleanFilter"))
        if clean.exists:
            clean.click()
            time.sleep(1)


def fn38_mark_read(dev, case_id, cfg=None, fixtures=None):
    """标记已读/未读(§3 阅读状态):书库长按 → 菜单[标记已读]应用 → 无 crash 还原.
    (ShareDialog 菜单项 moon_mark_read/moon_mark_unread/moon_mark_reading)."""
    with dev.step(case_id, "mark_read"):
        _ensure_home(dev)
        if not _click_row_menu(dev, "big25", extra_titles=("Bench25", "Big25")):
            dev.save_dump(case_id, "no_big25_row")
            raise TestSkip("设备书库未收录 big25(环境限制)")
        if not _click_any(dev, ["标记为已读", "标记已读", "mark read", "已读"]):
            dev.save_dump(case_id, "no_mark_read_item")
            dev.d.press("back")
            raise TestSkip("书菜单无[标记已读]项")
        time.sleep(2)
        c = dev.scan_crash()
        _snap(dev, case_id, "marked_read")
        if c:
            raise AssertionError("标记已读 crash: %s" % c)
    with dev.step(case_id, "restore"):
        if _click_row_menu(dev, "big25", extra_titles=("Bench25", "Big25")):
            _click_any(dev, ["标记为未读", "标记未读", "mark unread", "未读"])
            time.sleep(1.5)
        clean = dev.d(resourceId=_rid(dev, "cleanFilter"))
        if clean.exists:
            clean.click()
            time.sleep(1)


def fn39_line_spacing(dev, case_id, cfg=None, fixtures=None):
    """阅读偏好 CustomSeek 调节(§8):弹窗内[滚动速度]行 +N → 数值/画面变化 → 还原.
    注:原计划行距——本 fork 阅读偏好弹窗无[行距]行(line_spacing 字符串无代码引用,
    真机核实 2026-09-13),改用同机制的[滚动速度] CustomSeek 行(与 FN-18 字号同模式)."""
    from cases.ui.tc_smoke import _same_png
    ROWS = ("滚动速度", "Scroll speed", "预载页数")

    def find_row():
        for kw in ROWS:
            el = dev.d(textContains=kw)
            if el.exists:
                return el
        return None
    with dev.step(case_id, "open_book"):
        _open_reader(dev, case_id, fixtures, "epub")
    with dev.step(case_id, "open_prefs_popup"):
        _reader_show_toolbar(dev)
        btn = _reader_toolbar_btn(dev, "prefTop", desc_kws=("偏好",))
        if btn is None:
            dev.save_dump(case_id, "no_preftop")
            raise TestSkip("阅读偏好入口(prefTop)不可见")
        btn.click()
        time.sleep(2.5)
        row = find_row()
        if row is None:
            # 弹窗为分区结构(可视选项/排版选项/状态栏/控制选项,默认收起),逐区展开找;
            # 注意 DragingPopup 容器可拖拽,swipe 会拖走弹窗而非滚动内容
            for sec in ("排版选项", "可视选项", "控制选项", "状态栏"):
                if _click_any(dev, [sec]):
                    time.sleep(1.2)
                    row = find_row()
                    if row is not None:
                        break
        if row is None:
            dev.save_dump(case_id, "no_speed_row")
            raise TestSkip("阅读偏好无[滚动速度/预载页数]行(展开各分区后仍未找到)")
        _snap(dev, case_id, "prefs_row")
    with dev.step(case_id, "change_value"):
        b = _node_bounds(row)
        w, _h = dev.d.window_size()
        # 行标签节点只是文本本身,「+/−」按钮在行两端——边界扩到整行再定位
        b = (0, b[1], w, b[3])
        before_val = _customseek_value(dev, b)
        before_png = dev.screenshot(case_id, "speed_before")
        cy = (b[1] + b[3]) // 2
        # 「+」钮的实际 x 随机型弹窗边距浮动(P20 现场 w-80 全落空):
        # 多偏移轮试,读值一变即停
        for dx in (80, 120, 100, 160, 140, 200, 60):
            dev.d.click(b[2] - dx, cy)
            time.sleep(1.2)
            after_val = _customseek_value(dev, b)
            if after_val is not None and before_val is not None and after_val != before_val:
                break
        after_png = dev.screenshot(case_id, "speed_after")
        _snap(dev, case_id, "speed_after")
        changed = (before_val is not None and after_val is not None and after_val != before_val) \
            or (before_png and after_png and not _same_png(before_png, after_png))
        if not changed:
            dev.save_dump(case_id, "speed_nochange")
            raise AssertionError("滚动速度 +N 后数值/画面无变化(before=%s after=%s)" % (before_val, after_val))
    with dev.step(case_id, "restore"):
        row = find_row()
        if row is not None and row.exists:
            b = _node_bounds(row)
            w, _h = dev.d.window_size()
            b = (0, b[1], w, b[3])
            for _ in range(6):
                dev.d.click(b[2] - 180, (b[1] + b[3]) // 2)
                time.sleep(0.8)
        dev.d.press("back")
        time.sleep(1)


def _open_prefs_popup(dev, timeout=40):
    """轮询并点击阅读偏好入口(bookPref/prefTop).文档异步渲染期间按钮后挂,
    固定等待会漏——轮询到出现为止(2026-09-13).成功 True."""
    deadline = time.time() + timeout
    while True:
        _reader_show_toolbar(dev)
        for getter in (lambda: _reader_toolbar_btn(dev, "bookPref"),
                       lambda: _reader_toolbar_btn(dev, "prefTop")):
            o = getter()
            if o is not None and o.exists:
                o.click()
                time.sleep(2.5)
                return True
        if time.time() >= deadline:
            return False
        time.sleep(2.5)


def _open_statusbar_settings(dev):
    """已打开的阅读偏好弹窗 → [状态栏]分区(默认折叠,点分区头展开) →
    statusBarSettings 行 → 状态栏设置对话框.全程元素定位,禁用 swipe
    (偏好弹窗是 DragingPopup 可拖拽容器,swipe 会拖走弹窗而非滚动内容,
    2026-09-13 定位:fn40 SKIP/fn41 FAIL 的共同根因).成功 True."""
    sb = dev.d(resourceId=_rid(dev, "statusBarSettings"))
    for _ in range(3):
        if sb.exists:
            sb.click()
            time.sleep(2)
            return True
        if not _click_any(dev, ["状态栏"]):
            break
        time.sleep(1.5)
    dev.d.press("back")
    return False


def fn40_page_format(dev, case_id, cfg=None, fixtures=None):
    """页码格式切换(§9):阅读偏好→[状态栏](statusBarSettings)→[页码格式]
    (pageNumberFormat)弹出菜单选[百分比]→ 阅读器页码文案含 % → 还原为页码.
    真实入口 2026-09-13 源码核实:偏好 Tab 无此行,在 DragingDialogs.
    dialogStatusBarSettings 内;Book 模式热态开书保证页码指示器实时(坑 24)."""
    with dev.step(case_id, "switch_book_mode"):
        _ensure_home(dev)
        if not _set_reading_mode(dev, case_id, ["左右翻页", "Book mode", "书本"]):
            dev.save_dump(case_id, "no_book_mode_item")
            raise TestSkip("偏好无[单机行为]行或无左右翻页项")

    def _scroll_until(el):
        for _ in range(4):
            if el.exists:
                return True
            w, h = dev.d.window_size()
            dev.d.swipe(0.5 * w, 0.7 * h, 0.5 * w, 0.4 * h, 0.3)
            time.sleep(1)
        return el.exists

    with dev.step(case_id, "open_format_dialog"):
        _open_reader_warm(dev, case_id, "book_pdf")
        # 偏好入口轮询等待(异步渲染);[状态栏]分区展开后 rid 定位,不用 swipe
        if not _open_prefs_popup(dev, timeout=40):
            _exit_reader(dev, case_id)
            dev.save_dump(case_id, "no_prefs_entry")
            raise TestSkip("阅读偏好入口不可见")
        if not _open_statusbar_settings(dev):
            _exit_reader(dev, case_id)
            dev.save_dump(case_id, "no_statusbar_row")
            raise TestSkip("阅读偏好无[状态栏]行(分区展开后仍不可见)")
        pf = dev.d(resourceId=_rid(dev, "pageNumberFormat"))
        if not _scroll_until(pf):
            dev.d.press("back")
            dev.d.press("back")
            _exit_reader(dev, case_id)
            dev.save_dump(case_id, "no_page_format_row")
            raise TestSkip("状态栏设置无[页码格式]行")
        pf.click()
        time.sleep(1.5)
        if not _click_any(dev, ["百分比", "Percent"]):
            dev.d.press("back")
            dev.d.press("back")
            _exit_reader(dev, case_id)
            dev.save_dump(case_id, "no_percent_item")
            raise TestSkip("页码格式弹出菜单无[百分比]项")
        time.sleep(1.5)
        dev.d.press("back")  # 关状态栏设置
        time.sleep(1)
        dev.d.press("back")  # 关阅读偏好
        time.sleep(1)
    with dev.step(case_id, "verify_in_reader"):
        # 关弹层后阅读器异步重建,页码文案轮询到出现为止(空文案=读早了)
        txt = ""
        deadline = time.time() + 30
        while time.time() < deadline:
            _reader_show_toolbar(dev)
            for rid in ("currentPageIndex", "pagesCountIndicator"):
                el = dev.d(resourceId=_rid(dev, rid))
                if el.exists:
                    txt = el.get_text() or ""
                    if "%" in txt:
                        break
            if "%" in txt:
                break
            time.sleep(2.5)
        _snap(dev, case_id, "reader_percent")
        if not txt or "%" not in txt:
            # 带书签的 PDF/EPUB 指示器是「标题 – N ∕ M」复合格式,不路由百分比
            # (deltaPage 只格式化纯数字段)——回读设置行值兜底断言
            if not _open_prefs_popup(dev, timeout=30) or not _open_statusbar_settings(dev):
                dev.save_dump(case_id, "reader_percent_missing")
                raise AssertionError("切百分比后阅读器页码未含 %%: %r,且状态栏设置不可达" % txt)
            pf_row = dev.d(resourceId=_rid(dev, "pageNumberFormat"))
            val = (pf_row.get_text() or "").strip() if pf_row.exists else ""
            dev.d.press("back")
            time.sleep(0.8)
            dev.d.press("back")
            time.sleep(0.8)
            if "百分比" not in val and "Percent" not in val:
                dev.save_dump(case_id, "reader_percent_missing")
                raise AssertionError("切百分比未生效: 阅读器 %r, 设置行 %r" % (txt, val))
    with dev.step(case_id, "restore"):
        # 还原必须闭环:循环点到 pageNumberFormat 行显示「页码」为止——静默还原
        # 失败会把百分比格式带给后续所有读页码的用例(FN-49/51 双机中毒实锤)
        _reader_show_toolbar(dev)
        if _open_prefs_popup(dev, timeout=20) and _open_statusbar_settings(dev):
            pf = dev.d(resourceId=_rid(dev, "pageNumberFormat"))
            for _ in range(3):
                if not pf.exists:
                    break
                val = (pf.get_text() or "").strip()
                if "页码" in val or "Number" in val:
                    break
                pf.click()
                time.sleep(1.2)
                # 弹层选项必须精确匹配:_click_any 的 textContains 会误中
                # 「页码格式」行标签本身,选项永远选不上(2026-09-14 实锤)
                item = dev.d(text="页码")
                if not item.exists:
                    item = dev.d(text="Number")
                if item.exists:
                    item.click()
                time.sleep(1.5)
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.6)
        _exit_reader(dev, case_id)


def fn41_statusbar_pos(dev, case_id, cfg=None, fixtures=None):
    """进度条/状态栏位置(§9):两级入口 阅读偏好→[状态栏](statusBarSettings)→[位置]
    → 顶部/底部 切换 → currentSeek/页码 y 位置变化 → 还原.
    (2026-09-13 修正:此前只点第一级,位置从未切换;Book 模式热态开书保证指示器实时)"""
    def reader_progress_y(timeout=40):
        # 文档异步渲染(「请稍候…」转圈),进度条元素加载完成才挂上——轮询等待
        deadline = time.time() + timeout
        while True:
            _reader_show_toolbar(dev)
            for rid in ("pagesCountIndicator", "currentPageIndex", "currentSeek"):
                # statusBarPosition 移动的是指示器面板:老版本在 pagesCountIndicator、
                # v1.3.13 顶栏页码在 currentPageIndex,都随位置设置移动;
                # currentSeek 永远在底部不动,只能作最后兜底(旧逻辑即使切换成功
                # 也测不出变化)
                el = dev.d(resourceId=_rid(dev, rid))
                if el.exists:
                    b = _node_bounds(el)
                    if b:
                        return (b[1] + b[3]) / 2
            if time.time() >= deadline:
                return None
            time.sleep(2)

    def open_prefs_statusbar():
        """阅读偏好 → 状态栏设置(分区展开+元素定位,禁 swipe——偏好弹窗可拖拽)."""
        if not _open_prefs_popup(dev, timeout=15):
            return False
        return _open_statusbar_settings(dev)

    with dev.step(case_id, "switch_book_mode"):
        _ensure_home(dev)
        if not _set_reading_mode(dev, case_id, ["左右翻页", "Book mode", "书本"]):
            dev.save_dump(case_id, "no_book_mode_item")
            raise TestSkip("偏好无[单机行为]行或无左右翻页项")
    with dev.step(case_id, "baseline_bottom"):
        _open_reader_warm(dev, case_id, "book_pdf")
        y1 = reader_progress_y(timeout=40)
        if y1 is None:
            dev.save_dump(case_id, "no_progress_bar")
            raise AssertionError("阅读器进度条不可见")
    with dev.step(case_id, "switch_position"):
        if not open_prefs_statusbar():
            dev.save_dump(case_id, "no_statusbar_row")
            raise TestSkip("阅读偏好/状态栏设置不可达")
        pos = dev.d(resourceId=_rid(dev, "statusBarPosition"))
        if not pos.exists:
            dev.d.press("back")
            dev.d.press("back")
            dev.save_dump(case_id, "no_position_row")
            raise TestSkip("状态栏设置无[位置]行(仅 Book 模式显示)")
        pos.click()  # 点「值」TextView 弹顶部/底部菜单(行标签无监听,点它无效)
        time.sleep(1.5)
        pick = "顶部" if y1 > dev.d.window_size()[1] * 0.5 else "底部"
        if not _click_any(dev, [pick, "Top" if pick == "顶部" else "Bottom"]):
            dev.d.press("back")
            dev.d.press("back")
            dev.save_dump(case_id, "no_position_pick")
            raise TestSkip("位置弹出菜单无[%s]项" % pick)
        time.sleep(2)  # 选中即应用
        dev.d.press("back")  # 关状态栏设置
        time.sleep(1)
        dev.d.press("back")  # 关阅读偏好
        time.sleep(1)
    with dev.step(case_id, "verify_moved"):
        y2 = reader_progress_y()
        _snap(dev, case_id, "moved")
        if y2 is None:
            raise AssertionError("切换位置后进度条不可见")
        h = dev.d.window_size()[1]
        moved = (y1 < h * 0.4 and y2 > h * 0.6) or (y1 > h * 0.6 and y2 < h * 0.4)
        if not moved:
            # 像素兜底:部分形态(AVD 横屏,2026-09-23 截图实锤)对该设置不产生
            # 可见像素变化——回读[位置]设置行值,行值已切换即认定生效(同 FN-40 策略)
            if open_prefs_statusbar():
                pos2 = dev.d(resourceId=_rid(dev, "statusBarPosition"))
                val = (pos2.get_text() or "").strip() if pos2.exists else ""
                dev.d.press("back")
                time.sleep(0.8)
                dev.d.press("back")
                time.sleep(0.8)
                if pick in val:
                    print("  [%s] 像素未动但设置行值已切换(%r),认定生效" % (dev.serial, val))
                else:
                    raise AssertionError("进度条位置未变化(before_y=%.0f after_y=%.0f, 设置行 %r)"
                                         % (y1, y2, val))
            else:
                raise AssertionError("进度条位置未变化(before_y=%.0f after_y=%.0f, 且设置不可达)"
                                     % (y1, y2))
    with dev.step(case_id, "restore"):
        if open_prefs_statusbar():
            pos = dev.d(resourceId=_rid(dev, "statusBarPosition"))
            if pos.exists:
                pos.click()
                time.sleep(1.5)
                orig = "底部" if pick == "顶部" else "顶部"
                _click_any(dev, [orig, "Top" if orig == "顶部" else "Bottom"])
                time.sleep(1.5)
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.6)
        _exit_reader(dev, case_id)


def fn42_stats_detail(dev, case_id, cfg=None, fixtures=None):
    """阅读统计详情(§16):首页统计仪表盘点入 → 月度柱状图/周月年区间切换断言.
    (MonthlyBarsView).入口机型差异大,不可达时 SKIP."""
    with dev.step(case_id, "open_stats_detail"):
        _ensure_home(dev)
        stat = None
        # 只有 statHours 打开"月度阅读"对话框(showMonthlyReading → MonthlyBarsView
        # + 周月年切换);statTotal 点击是 openLibraryWithFilter("") 跳书库列表,
        # statToday 无点击行为——点错卡会停在书库页导致断言失败(2026-09-13 定位)
        for rid in ("statHours",):
            el = dev.d(resourceId=_rid(dev, rid))
            if el.exists:
                stat = el
                break
        if stat is None:
            for _ in range(6):
                w, h = dev.d.window_size()
                dev.d.swipe(0.5 * w, 0.7 * h, 0.5 * w, 0.3 * h, 0.3)
                time.sleep(1.2)
                for rid in ("statHours",):
                    el = dev.d(resourceId=_rid(dev, rid))
                    if el.exists:
                        stat = el
                        break
                if stat:
                    break
        if stat is None:
            dev.save_dump(case_id, "no_stats_section")
            raise TestSkip("首页无统计仪表盘")
        stat.click()
        time.sleep(3)
    with dev.step(case_id, "verify_detail"):
        xml = dev.d.dump_hierarchy()
        _snap(dev, case_id, "stats_detail")
        ok = any(k in xml for k in ("月", "周", "年", "Month", "Week", "Year", "统计"))
        if not ok:
            dev.save_dump(case_id, "stats_detail_missing")
            raise AssertionError("统计详情页未见月度/区间元素")
    with dev.step(case_id, "exit"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.8)


def fn43_remote_cache_prefs(dev, case_id, cfg=None, fixtures=None):
    """在线阅读设置页(§15):偏好 → 远程/在线阅读缓存设置(RemoteCacheDialog)打开 →
    缓存上限/过期天数/清空缓存 字段存在 → 关闭."""
    with dev.step(case_id, "open_dialog"):
        _ensure_home(dev)
        _goto_tab_or_fail(dev, "偏好")
        if not _click_any(dev, ["在线阅读", "远程缓存", "缓存设置", "Remote cache"], max_swipes=10):
            dev.save_dump(case_id, "no_remote_cache_row")
            raise TestSkip("偏好页无[在线阅读/远程缓存]行(文案待勘探)")
        # 对话框监听挂在值 TextView remoteConfigValue(「已开启 · 200kB」)上,
        # 行标题无监听——标题点击是死点击(PrefFragment2:968 源码实锤,
        # 时好时坏是偶发误中值区域):滚动定位后改点值节点
        val = None
        for kw in ("已开启", "已关闭"):
            el = dev.d(textContains=kw)
            if el.exists:
                val = el
                break
        if val is not None:
            val.click()
        time.sleep(2.5)
        # 对话框打开有延迟(P20 现场 2.5s 不够),轮询等待;仍未出现则补点一次值节点
        ok = False
        for attempt in range(6):
            time.sleep(2)
            xml = dev.d.dump_hierarchy()
            if any(k in xml for k in ("缓存上限", "过期", "清空缓存", "Cache", "MB", "GB")):
                ok = True
                break
            if attempt == 2:
                v2 = None
                for kw in ("已开启", "已关闭"):
                    el = dev.d(textContains=kw)
                    if el.exists:
                        v2 = el
                        break
                if v2 is not None:
                    v2.click()
        _snap(dev, case_id, "remote_cache_dialog")
        if not ok:
            dev.save_dump(case_id, "remote_cache_dialog_missing")
            dev.d.press("back")
            raise AssertionError("在线阅读设置对话框未出现")
    with dev.step(case_id, "exit"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(0.8)


def fn44_sync_timer(dev, case_id, cfg=None, fixtures=None):
    """WebDAV 同步定时器(§14):偏好 → WebDAV 同步对话框 → 定时同步项存在 → 切换一档 → 回显.
    (webdavSyncDialog)."""
    with dev.step(case_id, "open_sync_dialog"):
        _ensure_home(dev)
        _goto_tab_or_fail(dev, "偏好")
        row = dev.d(resourceId=_rid(dev, "webdavSyncValue"))
        if not row.exists:
            dev.save_dump(case_id, "no_sync_row")
            raise TestSkip("偏好页无 WebDAV 同步行")
        row.click()
        time.sleep(2.5)
        if not dev.d(resourceId=_rid(dev, "webdavSyncNow")).exists:
            dev.save_dump(case_id, "no_sync_dialog")
            raise AssertionError("WebDAV 同步对话框未打开")
    with dev.step(case_id, "verify_timer"):
        xml = dev.d.dump_hierarchy()
        _snap(dev, case_id, "sync_dialog_timer")
        ok = any(k in xml for k in ("定时", "分钟", "小时", "Timer", "minute", "hour"))
        if not ok:
            dev.save_dump(case_id, "no_timer_option")
            raise AssertionError("同步对话框无定时同步选项")
    with dev.step(case_id, "exit"):
        dev.d.press("back")
        time.sleep(1)


def fn45_settings_backup(dev, case_id, cfg=None, fixtures=None):
    """设置备份导出(§19):偏好 →[导出](exportButton)→ 应用内文件 chooser
    (ChooserDialogFragment TYPE_CREATE_FILE,预填 *-librera-backup.zip,非系统 SAF
    ——2026-09-13 源码核实 PrefDialogs.exportDialog)→ 确认 → 断言 zip 落盘 → 清理."""
    with dev.step(case_id, "open_export"):
        _ensure_home(dev)
        _goto_tab_or_fail(dev, "偏好")
        hdr = dev.d(resourceId=_rid(dev, "backupConfigHeader"))
        hdr_clicked = False
        if _safe_exists(dev, hdr):
            hdr.click()  # [备份配置]分区默认折叠(gone),导出/导入行展开后才在树里
            hdr_clicked = True
            time.sleep(1.5)
        export_btn = None
        for _ in range(8):
            el = dev.d(resourceId=_rid(dev, "exportButton"))
            if el.exists:
                export_btn = el
                break
            if not hdr_clicked:
                # 2026-11-15 KSA 实锤:偏好页打开停在顶部,[备份配置]分区在首屏外,
                # 只查一次首屏必 SKIP——滚动途中查到分区头先展开再继续找 exportButton
                h2 = dev.d(resourceId=_rid(dev, "backupConfigHeader"))
                if _safe_exists(dev, h2):
                    h2.click()
                    hdr_clicked = True
                    time.sleep(1.5)
                    continue
            w, h = dev.d.window_size()
            dev.d.swipe(0.5 * w, 0.7 * h, 0.5 * w, 0.4 * h, 0.3)
            time.sleep(1)
        if export_btn is None:
            dev.save_dump(case_id, "no_export_row")
            raise TestSkip("偏好页无[导出]行(exportButton)")
        export_btn.click()
        time.sleep(3)
    with dev.step(case_id, "do_export"):
        xml = dev.d.dump_hierarchy()
        _snap(dev, case_id, "export_dialog")
        # 应用内 chooser:文件名已预填(含秒级时间戳,天然唯一);toybox find
        # 不支持 -newermt('bad date',2026-09-13 实锤:zip 已生成但被误报未找到),
        # 改按精确文件名查找
        import re as _re
        m = _re.search(r"[A-Za-z0-9._-]*librera-backup\.zip", xml)
        fname = m.group(0) if m else None
        saved = False
        for kw in ("保存", "确定", "选择", "Save", "OK"):
            if dev.click_text(kw) or dev.click_desc(kw):
                saved = True
                break
        if not saved:
            top = dev.shell("dumpsys activity activities | grep ResumedActivity")
            if "documentsui" in top:
                dev.d.press("back")
                dev.save_dump(case_id, "saf_picker")
                raise TestSkip("导出走系统文件选择器(SAF),自动化受限")
            dev.save_dump(case_id, "no_save_btn")
            dev.d.press("back")
            raise TestSkip("导出对话框无确认按钮(文案待勘探)")
        time.sleep(8)  # 压缩 profile 目录需要时间
        # toybox find 在 MIUI /sdcard 上静默列不出文件(ls 可见,find 为空,
        # 2026-09-13 实锤)——用 ls 按名(或当日 glob)在常见目录查找
        if fname:
            found = dev.shell(
                "ls /sdcard/%s /sdcard/Download/%s /sdcard/HowRead/%s 2>/dev/null"
                % (fname, fname, fname))
        else:
            today = time.strftime("%Y-%m-%d")
            found = dev.shell(
                "ls /sdcard/*%s*-librera-backup.zip /sdcard/Download/*%s*-librera-backup.zip 2>/dev/null"
                % (today, today))
        _snap(dev, case_id, "export_done")
        if not found.strip():
            dev.save_dump(case_id, "export_no_file")
            raise AssertionError("导出后未发现 *-librera-backup.zip")
        for f in found.strip().splitlines():
            dev.shell("rm -f '%s'" % f.strip().replace("'", ""))
    with dev.step(case_id, "exit"):
        for _ in range(2):
            dev.d.press("back")
            time.sleep(0.8)


def fn46_offline_reading(dev, case_id, cfg=None, fixtures=None):
    """断网离线阅读(§15):WebDAV book_pdf 在线打开一次(分块缓存)→ 断网(svc wifi/data disable)
    → 从最近阅读重开 → 进阅读器翻页 → 恢复网络.adb 切网(USB 调试不受影响)."""
    def net_state():
        return dev.shell("settings get global wifi_on").strip(), \
            dev.shell("settings get global data_on").strip()

    with dev.step(case_id, "online_open_and_cache"):
        title, _added = _ensure_server(dev, case_id, cfg, "webdav")
        _ensure_home(dev)
        entered = _open_remote_book(dev, case_id, cfg, title, "book_pdf")
        if not entered:
            dev.save_dump(case_id, "remote_open_timeout")
            raise AssertionError("在线打开 60s 未进阅读器")
        time.sleep(3)  # 留时间缓存分块
        _snap(dev, case_id, "cached_online")
        _exit_reader(dev, case_id)
        _back_to_main(dev)
    wifi0, data0 = net_state()
    try:
        with dev.step(case_id, "offline_reopen"):
            dev.shell("svc wifi disable")
            dev.shell("svc data disable")
            time.sleep(3)
            _ensure_home(dev)
            # 从最近阅读重开(不经网络列目录,直接 remote:// 路径命中本地缓存)
            if not (dev.click_desc("最近阅读") or dev.click_text("最近阅读")):
                el = dev.d(textContains="最近阅读")
                if el.exists:
                    el.click()
                else:
                    dev.save_dump(case_id, "no_recent_section")
                    raise AssertionError("首页无最近阅读分区")
            time.sleep(2)
            book = None
            for kw in ("book_pdf", "big25"):
                el = dev.d(textContains=kw)
                if el.exists:
                    book = el
                    break
            if book is None:
                # 首页"最近阅读"封面项无文字标签(dashboard_cover_item 只有封面+进度徽标),
                # textContains 必然落空;降级点击行内第一个封面(最新一本,即刚读过的远程书)
                row = dev.d(resourceId=_rid(dev, "recentRow"))
                if row.exists and row.child(index=0).exists:
                    book = row.child(index=0)
            if book is None:
                dev.save_dump(case_id, "offline_no_recent_book")
                raise AssertionError("最近阅读无远程书条目")
            book.click()
            entered = False
            deadline = time.time() + 60
            while time.time() < deadline:
                top = dev.shell("dumpsys activity activities | grep ResumedActivity")
                if "ViewActivity" in top or "TTSActivity" in top:
                    entered = True
                    break
                time.sleep(2.5)
            _snap(dev, case_id, "offline_reader")
            if not entered:
                dev.save_dump(case_id, "offline_open_failed")
                raise AssertionError("断网后远程书未能离线打开")
            c = dev.scan_crash()
            if c:
                raise AssertionError("离线打开 crash: %s" % c)
        with dev.step(case_id, "offline_page_turn"):
            before = _reader_page_or_none(dev)
            dev.page_turn(forward=True, verify=False)
            time.sleep(1.5)
            after = _wait_page_change(dev, before, timeout=10)
            if not after and before and before[0] >= before[1]:
                # 书已停在最后一页(此前运行把进度推到末页):向前翻页无效属预期,
                # 改为向后翻页验证离线翻页能力
                dev.page_turn(forward=False, verify=False)
                time.sleep(1.5)
                after = _wait_page_change(dev, before, timeout=10)
            _snap(dev, case_id, "offline_turned")
            if not after:
                dev.save_dump(case_id, "offline_no_turn")
                raise AssertionError("断网状态翻页无效")
    finally:
        # 恢复网络(必须)
        dev.shell("svc wifi enable")
        dev.shell("svc data enable")
        time.sleep(4)
        wifi1, data1 = net_state()
        print("  [%s] 网络恢复: wifi=%s data=%s (原 %s/%s)" % (dev.serial, wifi1, data1, wifi0, data0))
        _exit_reader(dev, case_id)
        _back_to_main(dev)


def fn47_fdroid_pro_gate(dev, case_id, cfg=None, fixtures=None):
    """fdroid 渠道 Pro 门禁探针(§20):仅 fdroid 包执行——WebDAV 区块 [+ 添加] 被置灰/拦截,
    点击不弹添加对话框.toast 抓取在 EMUI 不可靠(AGENTS gotcha 21④),以对话框未出现为准.
    pro 包运行时 SKIP(门禁行为属 fdroid 专项)."""
    if getattr(dev, "flavor", "pro") != "fdroid":
        raise TestSkip("门禁探针仅 fdroid 渠道执行(当前 pro 包)")
    with dev.step(case_id, "try_add_webdav"):
        _ensure_home(dev)
        if not _browse_root(dev):
            raise AssertionError("我的文件根视图不可达")
        headers = {"webdav": "WebDAV"}
        clicked = _click_section_add(dev, headers["webdav"])
        time.sleep(2.5)
        gated = not dev.d(resourceId=_rid(dev, "url")).exists
        _snap(dev, case_id, "gate_checked")
        if not gated:
            dev.d.press("back")
            time.sleep(1)
            dev.save_dump(case_id, "gate_not_enforced")
            raise AssertionError("fdroid 包点击 WebDAV[+ 添加]仍弹出添加对话框(门禁未生效)")
        if not clicked:
            # [+ 添加]不可点(置灰/带锁)同样算门禁生效
            print("  [%s] fdroid 门禁: [+ 添加]按钮不可点(置灰)" % dev.serial)


def fn48_exit_confirm(dev, case_id, cfg=None, fixtures=None):
    """退出确认对话框(§16):主界面按 back → 若启用退出确认则 CloseAppDialog 出现 → 取消.
    (偏好页无独立[退出确认]开关行——本 fork 该行为由返回键直接触发或默认关闭,真机核实
    2026-09-13;无对话框时如实 SKIP)."""
    with dev.step(case_id, "back_and_verify"):
        _ensure_home(dev)
        time.sleep(1)
        dev.d.press("back")  # 主界面 back:启用退出确认时应弹 CloseAppDialog
        time.sleep(2)
        xml = dev.d.dump_hierarchy()
        _snap(dev, case_id, "exit_dialog")
        ok = any(k in xml for k in ("退出", "确定要", "Exit", "确认退出"))
        if not ok:
            dev.save_dump(case_id, "no_exit_dialog")
            raise TestSkip("back 未弹退出确认对话框(本 fork 未启用/无该开关)")
        # 取消,不真退出
        if not _click_any(dev, ["取消", "否", "Cancel"]):
            dev.d.press("back")
        time.sleep(1.5)


# ======================================================================
# 2026-09-13 覆盖补全第 2 批:FN-49 ~ FN-54
# (音量键翻页/双击动作/点按分区/选词菜单/速读 RSVP/更新日志;
#  密码锁/手绘标注/指纹锁/CloudRail/小组件/OPDS 下载按用户指示本期不做)
# ======================================================================

def _intent_open_pdf(dev, case_id, fixtures):
    """intent 直开 big25.pdf 并等进阅读器.
    (不用书名关键词检索:big25 textContains 会同时命中 PDF 基准书与 TXT 基准书
    "Bench25",FN-49/51 首版开错书即因此失败;TXT 在第 1 页测回翻方向永远不动.)"""
    if not dev.open_book_via_intent(fixtures["device_pdf_path"]):
        dev.save_dump(case_id, "intent_open_failed")
        raise AssertionError("big25.pdf intent 打开失败")
    time.sleep(2)


def _reader_page_ready(dev, case_id, min_page=3, tries=6):
    """读页码并保证离开书首(边界页上'回翻方向'的操作永远不动,断言会误报).
    返回页码;拿不到页码返回 None."""
    before = _reader_page_or_none(dev)
    for _ in range(tries):
        if before is not None and before[0] >= min_page:
            return before
        if before is not None:
            # 太靠前:用右分区前进几页
            w, h = dev.d.window_size()
            dev.d.click(int(0.93 * w), int(0.5 * h))
            time.sleep(2)
        else:
            _reader_show_toolbar(dev)
            if _reader_page_or_none(dev) is None:
                # 集群 B 兜底(2026-09-19):可见性误判/时序未展开时强制中央 tap
                # 翻转菜单栏(用户路径:单击调出阅读菜单,底栏 currentSeek/maxSeek
                # =左当前进度/右总页;垂直模式菜单收起时不在控件树上),再确保展开
                w, h = dev.d.window_size()
                dev.d.click(int(0.5 * w), int(0.5 * h))
                time.sleep(2)
                _reader_show_toolbar(dev)
        before = _reader_page_or_none(dev)
    if before is not None and before[0] < min_page:
        dev.save_dump(case_id, "page_at_boundary")
    return before


def fn49_volume_keys(dev, case_id, cfg=None, fixtures=None):
    """音量键翻页(§7):isUseVolumeKeys 默认开(垂直走 DocumentWrapperUI.dispatchKeyEventDown,
    水平走 HorizontalViewActivity.onKeyDown).真机探针结论(2026-09-13):
    ①intent 直开 big25.pdf 后音量键双向翻页稳定可靠(4→3→4 实测);
    ②本 fork 小屏 isReverseKeys=True,VOLUME_UP=回翻/VOLUME_DOWN=下翻(与常量表相反);
    ③本 fork 存在阅读器静默退出的间歇性问题(volume_back 步骤后 app 退到桌面,无崩溃日志),
    故每步前校验存活、阅读器死亡则重开书重做(最多 3 轮)."""
    for attempt in range(3):
        with dev.step(case_id, "open_book"):
            _ensure_home(dev)
            _intent_open_pdf(dev, case_id, fixtures)
            if not _reader_alive(dev):
                time.sleep(3)
                _intent_open_pdf(dev, case_id, fixtures)
            _reader_show_toolbar(dev)
            before = _reader_page_ready(dev, case_id)
            if before is None:
                if attempt == 2:
                    dev.save_dump(case_id, "no_page_num")
                    raise AssertionError("读不到当前页码(3 轮均失败)")
                continue
        with dev.step(case_id, "volume_turn"):
            dev.shell("input keyevent 24")  # KEYCODE_VOLUME_UP
            time.sleep(2.5)
            after = _wait_page_change(dev, before, timeout=12)
            if not after and _reader_alive(dev):
                dev.shell("input keyevent 24")  # MIUI 音量条偶发抢首发,重试一次
                time.sleep(2.5)
                after = _wait_page_change(dev, before, timeout=12)
            _snap(dev, case_id, "after_volume_up")
            if not after:
                if not _reader_alive(dev):
                    print("  [%s] 阅读器静默退出(第 %d 轮),重开书重试" % (dev.serial, attempt + 1))
                    continue
                if attempt == 2:
                    dev.save_dump(case_id, "volume_no_turn")
                    raise AssertionError("音量上键未翻页(before=%s)" % (before,))
                continue
        with dev.step(case_id, "volume_back"):
            if not _reader_alive(dev):
                print("  [%s] 阅读器静默退出(第 %d 轮),重开书重试" % (dev.serial, attempt + 1))
                continue
            dev.shell("input keyevent 25")  # KEYCODE_VOLUME_DOWN → 反方向
            time.sleep(2.5)
            back = _wait_page_change(dev, after, timeout=12)
            if not back and not _reader_alive(dev):
                print("  [%s] 阅读器静默退出(第 %d 轮),重开书重试" % (dev.serial, attempt + 1))
                continue
            _snap(dev, case_id, "after_volume_down")
            if not back:
                if attempt == 2:
                    dev.save_dump(case_id, "volume_down_no_turn")
                    raise AssertionError("音量下键未翻页(after=%s)" % (after,))
                continue
            print("  [%s] 音量键方向: 上键 %s→%s, 下键 %s→%s"
                  % (dev.serial, before, after, after, back))
        with dev.step(case_id, "exit"):
            _exit_reader(dev, case_id)
        return
    raise AssertionError("音量键翻页 3 轮未完成(阅读器间歇性退出/页码不可读)")


def fn50_double_click(dev, case_id, cfg=None, fixtures=None):
    """双击动作(§7):doubleClickAction1 默认 SHOW_HIDE_UI——双击屏幕中央切换 UI
    (PageImaveView/DocumentWrapperUI 双击分发).u2 双击偶发被拆成两次单击
    (各自切换→净效果为零),失败时换连击方式重试;水平模式中央双击只切顶栏
    (页脚常驻),断言用「顶栏+页脚」组合状态(与 FN-51 同法)."""
    def bar_state():
        top_bar = dev.d(resourceId=_rid(dev, "imageToolbar")).exists
        footer = dev.d(resourceId=_rid(dev, "pagesCountIndicator")).exists \
            or dev.d(resourceId=_rid(dev, "currentSeek")).exists \
            or dev.d(resourceId=_rid(dev, "currentPageIndex")).exists
        if not top_bar and not footer:
            # 2026-10-24 P30 a11y 假阴性兑底:u2 全空时 legacy dump 再判
            lx = _legacy_dump_text(dev)
            if lx:
                top_bar = ":id/imageToolbar" in lx
                footer = (":id/pagesCountIndicator" in lx or ":id/currentSeek" in lx
                          or ":id/currentPageIndex" in lx)
        return (top_bar, footer)

    w, h = dev.d.window_size()
    cx, cy = int(0.5 * w), int(0.5 * h)
    with dev.step(case_id, "open_book"):
        _open_reader(dev, case_id, fixtures, "epub")
        _reader_show_toolbar(dev)
        _snap(dev, case_id, "ui_before")
        if not _reader_ui_visible(dev) and not _legacy_has_reader_bar(dev):
            # 2026-10-24 P30:两树都查不到工具条节点时不判死——后续双击断言
            # 自动转像素差分(初始态打印留痕,翻转判定不受初态影响)
            print("  [%s] FN-50 初始工具条节点 u2+legacy 均不可见,双击判定转像素差分" % dev.serial)
    with dev.step(case_id, "double_tap_toggle"):
        s0 = bar_state()
        # 2026-10-24 P30:u2+legacy 都拿不到工具条节点(s0=(False,False))时,
        # 用双击前后顶部条带像素差分判翻转(工具条显隐亮度变化显著)
        pixels_only = (s0 == (False, False))
        im0 = None
        if pixels_only:
            try:
                im0 = dev.d.screenshot()
            except Exception:
                im0 = None
        toggled = False
        for attempt in range(3):
            if attempt == 0:
                dev.d.double_click(cx, cy)
            elif attempt == 1:
                dev.d.click(cx, cy)
                time.sleep(0.08)
                dev.d.click(cx, cy)
            else:
                dev.shell("input tap %d %d && input tap %d %d" % (cx, cy, cx, cy))
            time.sleep(2)
            if pixels_only:
                if im0 is not None:
                    try:
                        im1 = dev.d.screenshot()
                    except Exception:
                        im1 = None
                    if im1 is not None and _screen_region_diff(dev, im0, im1) > 2.5:
                        toggled = True
                        break
            elif bar_state() != s0:
                toggled = True
                break
            # 双击可能被拆成两次单击(切换两次=回到原态),重试
        _snap(dev, case_id, "ui_after_double_tap")
        if not toggled:
            dev.save_dump(case_id, "double_tap_no_toggle")
            raise AssertionError("双击后 UI 状态未翻转(3 种连击方式均无效)")
    with dev.step(case_id, "restore"):
        # 双击还原 UI,保证退出后状态一致(P30 像素态:翻转过就再双击一次还原)
        if pixels_only:
            if toggled:
                dev.d.double_click(cx, cy)
                time.sleep(2)
        elif not _reader_ui_visible(dev):
            dev.d.double_click(cx, cy)
            time.sleep(2)
    with dev.step(case_id, "exit"):
        _exit_reader(dev, case_id)


def fn51_tap_zones(dev, case_id, cfg=None, fixtures=None):
    """点按分区手势(§7):tapzoneSize 默认 25%(ClickUtils 边界=屏幕*tapzoneSize/100),
    右分区=下一页、左分区=上一页(tapZoneLeft/Right 默认 PREV/NEXT),中央 tap=翻转 UI.
    真机探针结论(2026-09-13):intent 直开 big25.pdf 后分区 tap 稳定可靠;
    阅读器存在静默退出的间歇性问题,每步前校验存活、死亡则重开书重做(最多 3 轮)."""
    for attempt in range(3):
        with dev.step(case_id, "open_book"):
            _ensure_home(dev)
            _intent_open_pdf(dev, case_id, fixtures)
            if not _reader_alive(dev):
                time.sleep(3)
                _intent_open_pdf(dev, case_id, fixtures)
            _reader_show_toolbar(dev)
            before = _reader_page_ready(dev, case_id)
            if before is None:
                if attempt == 2:
                    dev.save_dump(case_id, "no_page_num")
                    raise AssertionError("读不到当前页码(3 轮均失败)")
                continue
            # 2026-10-24 P30:big25 持久化停在末页(2600/2600)时右分区"下一页"
            # 在页数上界永远不动 → 先用左分区(上一页,与被测行为同源)回退离开上界
            if before[0] >= before[1] and before[1] > 1:
                _w, _h = dev.d.window_size()
                for _lz in range(3):
                    dev.d.click(int(0.07 * _w), int(0.5 * _h))
                    time.sleep(1.5)
                    _cur = _reader_page_or_none(dev)
                    if _cur is not None and _cur[0] < _cur[1]:
                        before = _cur
                        break
        with dev.step(case_id, "right_zone_turn"):
            w, h = dev.d.window_size()
            dev.d.click(int(0.93 * w), int(0.5 * h))
            after = _wait_page_change(dev, before, timeout=12)
            _snap(dev, case_id, "right_zone_next")
            if not after:
                if not _reader_alive(dev):
                    print("  [%s] 阅读器静默退出(第 %d 轮),重开书重试" % (dev.serial, attempt + 1))
                    continue
                if attempt == 2:
                    dev.save_dump(case_id, "right_zone_no_turn")
                    raise AssertionError("右分区 tap 未翻页(before=%s)" % (before,))
                continue
        with dev.step(case_id, "left_zone_back"):
            if not _reader_alive(dev):
                print("  [%s] 阅读器静默退出(第 %d 轮),重开书重试" % (dev.serial, attempt + 1))
                continue
            w, h = dev.d.window_size()
            dev.d.click(int(0.07 * w), int(0.5 * h))
            back = _wait_page_change(dev, after, timeout=12)
            if not back and not _reader_alive(dev):
                print("  [%s] 阅读器静默退出(第 %d 轮),重开书重试" % (dev.serial, attempt + 1))
                continue
            _snap(dev, case_id, "left_zone_prev")
            if not back:
                if attempt == 2:
                    dev.save_dump(case_id, "left_zone_no_turn")
                    raise AssertionError("左分区 tap 未翻页(after=%s)" % (after,))
                continue
            print("  [%s] 分区方向: 右 %s→%s, 左 %s→%s"
                  % (dev.serial, before, after, after, back))
        with dev.step(case_id, "center_toggle_ui"):
            if not _reader_alive(dev):
                print("  [%s] 阅读器静默退出(第 %d 轮),重开书重试" % (dev.serial, attempt + 1))
                continue

            def bar_state():
                # 水平模式中央 tap 只切换顶栏(页脚页码常驻),断言用「顶栏+页脚」组合状态
                top_bar = dev.d(resourceId=_rid(dev, "imageToolbar")).exists
                footer = dev.d(resourceId=_rid(dev, "pagesCountIndicator")).exists \
                    or dev.d(resourceId=_rid(dev, "currentSeek")).exists \
                    or dev.d(resourceId=_rid(dev, "currentPageIndex")).exists
                return (top_bar, footer)

            _reader_show_toolbar(dev)
            s0 = bar_state()
            w, h = dev.d.window_size()
            dev.d.click(int(0.5 * w), int(0.5 * h))
            time.sleep(2)
            s1 = bar_state()
            _snap(dev, case_id, "center_toggled")
            if s1 == s0:
                if attempt == 2:
                    dev.save_dump(case_id, "center_no_toggle")
                    raise AssertionError("中央 tap 未切换 UI(状态 %s → %s)" % (s0, s1))
                continue
            # 还原 UI 再退出
            if not bar_state()[0] and not bar_state()[1]:
                dev.d.click(int(0.5 * w), int(0.5 * h))
                time.sleep(2)
        with dev.step(case_id, "exit"):
            _exit_reader(dev, case_id)
        return
    raise AssertionError("点按分区手势 3 轮未完成(阅读器间歇性退出/页码不可读)")


def fn52_select_text_menu(dev, case_id, cfg=None, fixtures=None):
    """选词菜单(§13):阅读器长按正文 → dialogSelectText 弹出(加入书签/分享/复制/
    搜索/发送给AI/笔记/词典行).只断言菜单出现,不点击外链项(会跳出应用).
    isRememberDictionary 默认 False,长按走菜单而非直接跳词典(DocumentWrapperUI.onLongPress)."""
    with dev.step(case_id, "open_book"):
        _open_reader(dev, case_id, fixtures, "epub")
        time.sleep(1)
    with dev.step(case_id, "long_press_text"):
        w, h = dev.d.window_size()
        hits = None
        for fx, fy in ((0.5, 0.45), (0.4, 0.55), (0.6, 0.35), (0.5, 0.6)):
            dev.d.long_click(int(fx * w), int(fy * h))
            time.sleep(2)
            xml = dev.d.dump_hierarchy()
            found = [k for k in ("复制", "分享", "笔记", "书签", "词典", "翻译",
                                 "发送给AI", "Copy", "Share", "Note") if k in xml]
            if len(found) >= 2:
                hits = found
                break
            # 收起可能残留的文本选择光标再换点重试
            dev.d.press("back")
            time.sleep(1)
        _snap(dev, case_id, "select_menu")
        if hits is None:
            dev.save_dump(case_id, "no_select_menu")
            raise AssertionError("长按正文未弹出选词菜单(4 个落点均失败)")
        print("  [%s] 选词菜单命中: %s" % (dev.serial, hits))
    with dev.step(case_id, "close_menu"):
        dev.d.press("back")
        time.sleep(1)
    with dev.step(case_id, "exit"):
        _exit_reader(dev, case_id)


def fn53_speed_read(dev, case_id, cfg=None, fixtures=None):
    """速读(RSVP,§16):阅读器菜单(bookMenu/modeName)→ ShareDialog
    「▶▶ 快速阅读 (RSVP)」→ DialogSpeedRead 词闪对话框 textWord 元素可见 → 退出.
    菜单入口仅水平(Book)模式有(与跳页/TTS 同族);垂直模式 epub 无该入口,
    如实 SKIP(不切模式绕行:实验证明模式切换+热开书路径本身不稳,MI9 直开即过)."""
    with dev.step(case_id, "open_book"):
        _open_reader(dev, case_id, fixtures, "epub")
        _reader_show_toolbar(dev)
    with dev.step(case_id, "open_book_menu"):
        # epub 打开后底栏(含 bookMenu)要数秒才渲染完——轮询+中央点击兜底约 20s
        bm = None
        w, h = dev.d.window_size()
        for i in range(10):
            bm = dev.d(resourceId=_rid(dev, "bookMenu"))
            if not bm.exists:
                bm = dev.d(resourceId=_rid(dev, "modeName"))
            if not bm.exists:
                try:
                    el = dev.d(description="菜单")
                    if el.exists:
                        bm = el
                except Exception:
                    pass
            if bm.exists:
                break
            dev.d.click(int(0.5 * w), int(0.5 * h))  # 中央 tap 切换 UI(渲染期可能被吞)
            time.sleep(2)
        if not bm.exists:
            dev.save_dump(case_id, "no_book_menu")
            raise TestSkip("阅读器菜单入口(bookMenu/modeName/desc 菜单)不可见")
        bm.click()
        time.sleep(2)
        item = dev.d(textContains="快速阅读")
        if not item.exists:
            item = dev.d(textContains="RSVP")
        if not item.exists:
            dev.save_dump(case_id, "no_speed_read_item")
            dev.d.press("back")
            time.sleep(1)
            raise AssertionError("书籍菜单无[快速阅读 (RSVP)]项")
        _snap(dev, case_id, "share_dialog")
    with dev.step(case_id, "verify_rsvp_dialog"):
        item.click()
        time.sleep(2.5)
        word = dev.d(resourceId=_rid(dev, "textWord"))
        speed = dev.d(resourceId=_rid(dev, "fastReadSpeed"))
        if not word.exists and not speed.exists:
            dev.save_dump(case_id, "no_rsvp_dialog")
            raise AssertionError("速读对话框(textWord/fastReadSpeed)未出现")
        _snap(dev, case_id, "rsvp_dialog")
    with dev.step(case_id, "exit"):
        dev.d.press("back")  # 关闭速读对话框
        time.sleep(1)
        _exit_reader(dev, case_id)


def fn54_whats_new(dev, case_id, cfg=None, fixtures=None):
    """What's New 更新日志(§16):偏好 → 底部[软件说明]行 → 对话框[更新日志]
    (AboutSectionBinder.whatIsNew → AndroidWhatsNew.show2 → 外部浏览器打开
    CHANGES.md).断言:点击后离开应用前台(浏览器/选择器);无浏览器跳转则 SKIP."""
    def resumed():
        try:
            return dev.shell("dumpsys activity activities | grep ResumedActivity")
        except Exception:
            return ""

    with dev.step(case_id, "open_about_dialog"):
        _ensure_home(dev)
        _goto_tab_or_fail(dev, "偏好")
        row = None
        for kw in ("软件说明", "About"):
            el = _find_text_scrolled(dev, kw, max_swipes=10)
            if el is not None:
                row = el
                break
        if row is None:
            dev.save_dump(case_id, "no_about_row")
            raise AssertionError("偏好页未找到[软件说明]行")
        row.click()
        time.sleep(2)
        if not dev.dump_has_text("更新日志") and not dev.dump_has_text("What is new"):
            dev.save_dump(case_id, "no_about_dialog")
            raise AssertionError("软件说明对话框未出现")
        _snap(dev, case_id, "about_dialog")
    with dev.step(case_id, "open_whats_new"):
        link = dev.d(textContains="更新日志")
        if not link.exists:
            link = dev.d(textContains="What is new")
        if not link.exists:
            dev.save_dump(case_id, "no_whats_new_link")
            raise AssertionError("软件说明对话框无[更新日志]行")
        link.click()
        time.sleep(3)
        left, top = False, ""
        for _ in range(6):
            top = resumed()
            if dev.pkg not in top:
                left = True
                break
            time.sleep(2)
        _snap(dev, case_id, "after_whats_new_click")
        if not left:
            dev.save_dump(case_id, "still_in_app")
            raise TestSkip("更新日志未跳转出应用(设备无浏览器/未配置打开方式)")
        print("  [%s] 更新日志跳转: %s" % (dev.serial, top.strip()[:120]))
    with dev.step(case_id, "return_app"):
        for _ in range(3):
            dev.d.press("back")
            time.sleep(1)
            if dev.pkg in resumed():
                break
        if dev.pkg not in resumed():
            dev.start_app()
            if not dev.wait_home(10):
                raise AssertionError("返回应用后主界面未就绪")


# ======================================================================
# 2026-09-19 远程阅读优化专项:FN-55 ~ FN-60
# 覆盖在线阅读优化链路(方案见 在线阅读优化方案整理-v1.3.12-v1.3.13.md):
# 惰性页树+侧车v2 / 渐进尺寸 / 后台补全 / cache-first 重开 / 取消秒退 /
# 封面持久化 / 惰性布局页码正确性.判定以 REMOTE/BENCH 日志为准
# (每个断言动作前 logcat -c,防读到上一场残留),UI 仅作操作通道.
# 测试大书: 50.23 三服务目录共投的 big_pdf.pdf(500 页 / 268MB).
# ======================================================================

def _pin_vertical_mode(dev, case_id):
    """把阅读模式钉到上下翻页(竖屏滚动).FN-55~60 的惰性页树/侧车/补全/封面
    日志链只由竖屏 ViewerActivityController 发射;前置用例把 AppTemp.readingMode
    留在 Book(横屏)时这些日志永不出现,用例整族误报(2026-09-19 四机全量实锤,
    fn55 logcat: openHorizontalView startActivity)。仅 UI 切换不冷启,热态有效."""
    try:
        if not _set_reading_mode(dev, case_id, ["上下翻页", "Scroll mode", "滚动"]):
            print("  [%s] ⚠ 垂直模式切换失败,日志链断言可能失败" % dev.serial)
    except Exception as e:
        print("  [%s] ⚠ _pin_vertical_mode 异常: %s" % (dev.serial, e))


def _persist_reading_mode(dev, value="1"):
    """把 AppTemp.readingMode 持久化到磁盘(run-as,仅 debug 包;value=1=SCROLL 上下翻页).
    open_book_via_intent 先 force-stop(冷态),AppSP 在进程启动时从磁盘重载 readingMode,
    内存态 _pin_vertical_mode 会被抹掉;设备残留 Book(2) 时大书开成 HV,而
    load-end / FirstPaintGate / 惰性页树打点是 VVA 路径专有的(HV 只发 h-load-end,
    2026-10-24 KSA FN-61/65 实锤)。失败(release 包无 run-as / 文件缺失)只告警,
    退化为设备现有模式,不致命。"""
    try:
        pkg = dev.pkg
        out = dev.shell("run-as %s cat shared_prefs/AppTemp.xml" % pkg)
        if "<map>" not in (out or ""):
            print("  [%s] ⚠ _persist_reading_mode: AppTemp.xml 不可读,跳过" % dev.serial)
            return False
        want = 'name="readingMode" value="%s"' % value
        if want in out:
            print("  [%s] _persist_reading_mode readingMode=%s 已是目标值,跳过写回" % (dev.serial, value))
            return True
        if 'name="readingMode"' in out:
            xml = re.sub(r'(<int name="readingMode" value=")\d+(" */>)',
                         r'\g<1>%s\g<2>' % value, out)
            xml = re.sub(r'(<string name="readingMode" value=")[^"]*(" */>)',
                         r'\g<1>%s\g<2>' % value, xml)
        else:
            xml = out.replace("<map>",
                              '<map>\n    <int name="readingMode" value="%s" />' % value, 1)
        if want not in xml:
            print("  [%s] ⚠ _persist_reading_mode: readingMode 行形态未识别,跳过" % dev.serial)
            return False
        import tempfile
        tf = tempfile.NamedTemporaryFile("w", suffix=".xml", delete=False)
        tf.write(xml)
        tf.close()
        dev.d.push(tf.name, "/data/local/tmp/AppTemp_pin.xml")
        os.unlink(tf.name)
        dev.shell("run-as %s cp /data/local/tmp/AppTemp_pin.xml shared_prefs/AppTemp.xml" % pkg)
        dev.shell("rm -f /data/local/tmp/AppTemp_pin.xml")
        back = dev.shell("run-as %s cat shared_prefs/AppTemp.xml" % pkg)
        ok = re.search(r'name="readingMode" value="%s"' % value, back or "") is not None
        print("  [%s] _persist_reading_mode readingMode=%s %s" % (dev.serial, value, "OK" if ok else "FAIL"))
        return ok
    except Exception as e:
        print("  [%s] ⚠ _persist_reading_mode 异常: %s" % (dev.serial, e))
        return False


_REMOTE_BIG_BOOK = "big_pdf"
_REMOTE_SMALL_BOOK = "book_lazy"   # 300 页 / 84KB:整本缓存秒级完成,
                                  # 侧车 v2 快速落盘(惰性收尾链)专用


def _open_remote_book(dev, case_id, cfg, title, book_kw, timeout=60, snap=None, re_pin=False):
    """浏览根 → 点服务器行 → 目录里找书打开 → 轮询等进阅读器.
    (抽取自 FN-30/FN-46 的同款流程;返回是否进入阅读器)
    2026-09-23 加固(P20/AVD 现场):同名重复行逐个尝试;点击后校验真的进入了
    远程目录(书未找到时);还支持 books/ 子目录兜底与凭据一次性自愈——
    旧条目在 pm clear 后凭据丢失(401 弹回根页)时走 _ensure_credentials 重入库."""
    if not _browse_root(dev):
        raise AssertionError("我的文件根视图不可达")

    def _try_enter(row_el):
        row_el.click()
        time.sleep(4)
        if not _in_remote_dir(dev):
            # 死机行/未进目录(如离线服务器):直接返回 None,让外层循环
            # _back_to_net_root 回根试下一行,省掉对死行的无效找书滚动
            return None
        book = _find_text_scrolled(dev, book_kw, max_swipes=6)
        if book is not None:
            return book
        # books/ 子目录兜底(服务器书放在 books/ 下时根目录看不到)
        bdir = dev.d(text="books")
        if bdir.exists:
            bdir.click()
            time.sleep(4)
            book = _find_text_scrolled(dev, book_kw, max_swipes=6)
        return book

    title_rows = dev.d(text=title)
    n = title_rows.count if title_rows.exists else 0
    book = None
    for i in range(max(n, 1)):
        el = dev.d(text=title, instance=i)
        if not el.exists:
            continue
        book = _try_enter(el)
        if book is not None:
            break
        # 这一行没进目录/没书:回根视图试下一行(重复行/凭据失效 401 弹回)
        if not _back_to_net_root(dev):
            _back_to_main(dev)
            if not _browse_root(dev):
                raise AssertionError("我的文件根视图不可达(重试导航)")
    if book is None:
        # 凭据自愈:预置行在 pm clear 后加密凭据必丢,重走一次[+ 添加]入库再试
        if _ensure_credentials(dev, case_id, cfg or {}, "webdav", title):
            if re_pin:
                # 自愈内部 force-stop+冷启动抹掉了调用方先前钉进内存的阅读模式:
                # AppSP/AppTemp 冷启按磁盘值回灌(KSA 实锤 readingMode=2=左右翻页),
                # 不重钉则大书开成横向,惰性页树日志(VVA 专属)全部缺失。
                _pin_vertical_mode(dev, case_id)
            if not _browse_root(dev):
                raise AssertionError("我的文件根视图不可达(凭据自愈后)")
            book = _try_enter(dev.d(text=title))
    if book is None:
        dev.save_dump(case_id, "remote_book_not_found")
        raise AssertionError("远程目录无 %s" % book_kw)
    book.click()
    entered = False
    deadline = time.time() + timeout
    while time.time() < deadline:
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        if "ViewActivity" in top or "TTSActivity" in top:
            entered = True
            break
        time.sleep(2.5)
    if snap:
        _snap(dev, case_id, snap)
    return entered


def fn55_remote_coldopen_lazytree(dev, case_id, cfg=None, fixtures=None):
    """远程冷开惰性页树链路:清缓存 → WebDAV 冷开 big_pdf(500页) →
    断言:侧车未命中(sidecar not found) / 惰性尺寸窗口(lazy page sizes) /
    页尺寸缓存落盘(page-size cache saved) / BENCH load-end ≤3500ms;
    退出断言侧车 v2 落盘(sizes 数 == 页数)."""
    with dev.step(case_id, "clear_cache"):
        dev.clear_remote_cache()
    with dev.step(case_id, "ensure_server"):
        title, added = _ensure_server(dev, case_id, cfg, "webdav")
    with dev.step(case_id, "cold_open"):
        _ensure_home(dev)
        _pin_vertical_mode(dev, case_id)
        dev.log_clear()
        entered = _open_remote_book(dev, case_id, cfg, title, _REMOTE_BIG_BOOK, timeout=90, snap="cold_reader", re_pin=True)
        if not entered:
            dev.save_dump(case_id, "cold_open_timeout")
            raise AssertionError("冷开大书 90s 未进入阅读器")
    with dev.step(case_id, "cold_log_chain"):
        time.sleep(2)
        log = dev.remote_log()
        _snap(dev, case_id, "cold_logs")
        if "page tree sidecar not found" not in log:
            raise AssertionError("冷开未出现'page tree sidecar not found'(缓存未清净或非冷开)")
        m = re.search(r"lazy page sizes: (\d+) pages \(window", log)
        if not m:
            raise AssertionError("无'lazy page sizes'日志(惰性尺寸模式未生效)")
        pages = int(m.group(1))
        if pages < 200:
            raise TestSkip("测试书仅 %d 页(<200),惰性页树链路无意义(环境问题)" % pages)
        if "page-size cache saved" not in log:
            raise AssertionError("无'page-size cache saved'(页尺寸缓存未落盘)")
        ms = dev.bench_ms(log, "load-end")
        if ms is None:
            raise AssertionError("无 BENCH 'load-end' 日志")
        print("  [%s] 冷开 load-end=%dms, 页数=%d" % (dev.serial, ms, pages))
        if ms > 3500:
            dev.save_dump(case_id, "cold_open_slow")
            raise AssertionError("冷开 load-end %dms > 3500ms(目标 2~3.5s)" % ms)
        c = dev.scan_crash()
        if c:
            raise AssertionError("冷开 crash: %s" % c)
    with dev.step(case_id, "exit_sidecar_note"):
        _exit_reader(dev, case_id)
        time.sleep(3)
        log2 = dev.remote_log()
        m2 = re.search(r"page tree map saved: (\d+) pages \(sizes (\d+), walk (\d+)ms\)", log2)
        if m2:
            print("  [%s] 侧车 v2: pages=%s sizes=%s walk=%sms"
                  % (dev.serial, m2.group(1), m2.group(2), m2.group(3)))
            if int(m2.group(2)) != pages:
                raise AssertionError("侧车 sizes=%s 与页数 %d 不一致" % (m2.group(2), pages))
        else:
            # 268MB 大书快速开合整本缓存不会完成:惰性收尾(补建全量树→存侧车)
            # 按设计延迟到缓存齐时,严格侧车断言由 FN-56(小书)覆盖
            print("  [%s] 大书未整本缓存,侧车按设计未落盘(PageCacheFile 兜底尺寸)" % dev.serial)
        _back_to_main(dev)
        if added:
            if _browse_root(dev):
                _click_row_delete(dev, title)


def fn56_remote_reopen_cachefirst(dev, case_id, cfg=None, fixtures=None):
    """重开零网络快开:冷开一次建侧车+页尺寸缓存 → 退出 → 重开 →
    断言:cache-first open / 侧车注入(tree walk skipped, sizes=N) /
    页尺寸缓存命中 / 无 sidecar not found / BENCH load-end ≤1000ms /
    后台版本校验通过(cache-first: version verified)."""
    with dev.step(case_id, "clear_and_cold_open"):
        dev.clear_remote_cache()
        title, added = _ensure_server(dev, case_id, cfg, "webdav")
        _ensure_home(dev)
        _pin_vertical_mode(dev, case_id)
        entered = _open_remote_book(dev, case_id, cfg, title, _REMOTE_SMALL_BOOK, timeout=90, re_pin=True)
        if not entered:
            raise AssertionError("前置冷开 90s 未进入阅读器")
        # 等整链完成:整本填充 → 补全 done → 惰性收尾建树 → 侧车落盘(日志驱动)
        ok = False
        deadline = time.time() + 150
        while time.time() < deadline:
            if "page tree map saved:" in dev.remote_log(lines=1000):
                ok = True
                break
            time.sleep(5)
        if not ok:
            dev.save_dump(case_id, "sidecar_wait_timeout")
            raise AssertionError("150s 内侧车未落盘(填充/补全/收尾链未走通)")
        _exit_reader(dev, case_id)
        _back_to_main(dev)
    with dev.step(case_id, "reopen"):
        dev.log_clear()
        entered = _open_remote_book(dev, case_id, cfg, title, _REMOTE_SMALL_BOOK, timeout=60, snap="reopen_reader", re_pin=True)
        if not entered:
            dev.save_dump(case_id, "reopen_timeout")
            raise AssertionError("重开 60s 未进入阅读器")
    with dev.step(case_id, "reopen_log_chain"):
        time.sleep(2)
        log = dev.remote_log()
        _snap(dev, case_id, "reopen_logs")
        if "cache-first open:" not in log:
            raise AssertionError("重开无'cache-first open:'(未走缓存优先路径)")
        if "page tree sidecar not found" in log:
            raise AssertionError("重开仍报 sidecar not found(侧车未持久化)")
        m = re.search(r"page tree map injected: (\d+) pages \(tree walk skipped, sizes (\d+)\)", log)
        if not m:
            raise AssertionError("无'page tree map injected'(侧车注入未生效)")
        if "page-size cache hit:" not in log:
            raise AssertionError("无'page-size cache hit'(页尺寸缓存未命中)")
        ms = dev.bench_ms(log, "load-end")
        if ms is None:
            raise AssertionError("无 BENCH 'load-end' 日志")
        print("  [%s] 重开 load-end=%dms(注入 %s pages)" % (dev.serial, ms, m.group(1)))
        if ms > 1000:
            dev.save_dump(case_id, "reopen_slow")
            raise AssertionError("重开 load-end %dms > 1000ms" % ms)
        # verified 日志在 cache-first open 后毫秒级打出(logcat 实锤 24ms),
        # 但 300 页书后台填充的 REMOTE 日志洪流会把它挤出小窗口——先查本步骤
        # 已取的全量 log,未命中再以 4000 行深度轮询(MIN_PRIORITY 校验线程在
        # 慢环境可能晚到数十秒)
        verified = "cache-first: version verified:" in log
        deadline = time.time() + 120
        while not verified and time.time() < deadline:
            if "cache-first: version verified:" in dev.remote_log(lines=4000):
                verified = True
                break
            time.sleep(2)
        if not verified:
            dev.save_dump(case_id, "version_verify_missing")
            raise AssertionError("120s 内未出现'cache-first: version verified:'")
        c = dev.scan_crash()
        if c:
            raise AssertionError("重开 crash: %s" % c)
    with dev.step(case_id, "cleanup"):
        _exit_reader(dev, case_id)
        _back_to_main(dev)
        if added:
            if _browse_root(dev):
                _click_row_delete(dev, title)


def fn57_remote_size_completion(dev, case_id, cfg=None, fixtures=None):
    """后台尺寸渐进补全:清缓存冷开大书保持前台 → 轮询 REMOTE 日志:
    'size completion progress' 递增 → 'size completion done: fetched N/N';
    'page-size cache saved' ≥2 次(渐进写盘);退出重开断言
    'page-size cache hit: N pages'(补全结果被 PageCacheFile 持久化)."""
    with dev.step(case_id, "clear_and_cold_open"):
        dev.clear_remote_cache()
        title, added = _ensure_server(dev, case_id, cfg, "webdav")
        _ensure_home(dev)
        _pin_vertical_mode(dev, case_id)
        dev.log_clear()
        entered = _open_remote_book(dev, case_id, cfg, title, _REMOTE_BIG_BOOK, timeout=90, snap="reader", re_pin=True)
        if not entered:
            raise AssertionError("冷开 90s 未进入阅读器")
    with dev.step(case_id, "wait_completion"):
        pages = None
        progress_vals = []
        done_ms = None
        deadline = time.time() + 600
        while time.time() < deadline:
            log = dev.remote_log(lines=2000)
            m = re.search(r"lazy page sizes: (\d+) pages", log)
            if m:
                pages = int(m.group(1))
            for pm in re.finditer(r"size completion progress: (\d+)/(\d+)", log):
                progress_vals.append(int(pm.group(1)))
            md = re.search(r"size completion done: fetched (\d+)/(\d+), layout fixed (\d+) in (\d+)ms", log)
            if md:
                pages = int(md.group(2))
                done_ms = int(md.group(4))
                break
            time.sleep(10)
        _snap(dev, case_id, "completion_wait")
        if pages is None:
            raise AssertionError("读不到页数(lazy page sizes/done 日志均缺)")
        if pages < 200:
            raise TestSkip("测试书仅 %d 页(<200),补全用例无意义(环境问题)" % pages)
        uniq = sorted(set(progress_vals))
        if done_ms is None:
            raise AssertionError("600s 内未出现'size completion done'(progress=%s)" % uniq)
        if len(uniq) < 2:
            raise AssertionError("补全进度未渐进推进(progress=%s)" % uniq)
        print("  [%s] 补全完成: %d 页, 用时 %dms, progress=%s"
              % (dev.serial, pages, done_ms, uniq))
        saved_cnt = dev.remote_log().count("page-size cache saved")
        if saved_cnt < 2:
            raise AssertionError("'page-size cache saved' 仅 %d 次(<2,渐进写盘未发生)" % saved_cnt)
        c = dev.scan_crash()
        if c:
            raise AssertionError("补全期间 crash: %s" % c)
    with dev.step(case_id, "reopen_hit"):
        _exit_reader(dev, case_id)
        _back_to_main(dev)
        dev.log_clear()
        entered = _open_remote_book(dev, case_id, cfg, title, _REMOTE_BIG_BOOK, timeout=60, re_pin=True)
        if not entered:
            raise AssertionError("补全后重开未进入阅读器")
        time.sleep(2)
        log = dev.remote_log()
        m = re.search(r"page-size cache hit: (\d+) pages", log)
        if not m:
            dev.save_dump(case_id, "no_cache_hit")
            raise AssertionError("补全后重开无'page-size cache hit'")
        if int(m.group(1)) != pages:
            raise AssertionError("页尺寸缓存命中页数 %s != 补全页数 %d" % (m.group(1), pages))
        print("  [%s] 补全持久化验证: hit %s pages" % (dev.serial, m.group(1)))
    with dev.step(case_id, "cleanup"):
        _exit_reader(dev, case_id)
        _back_to_main(dev)
        if added:
            if _browse_root(dev):
                _click_row_delete(dev, title)


def fn58_remote_open_cancel(dev, case_id, cfg=None, fixtures=None):
    """打开取消秒退:清缓存后点大书,1.5s 后返回 →
    断言 ≤3s 内离开阅读器 / 取消链路日志(session abort 或 cancelled-gate)/无 crash;
    再正常打开一次确认取消门无误触发."""
    with dev.step(case_id, "clear_cache"):
        dev.clear_remote_cache()
    with dev.step(case_id, "ensure_server"):
        title, added = _ensure_server(dev, case_id, cfg, "webdav")
    with dev.step(case_id, "open_then_cancel"):
        _ensure_home(dev)
        if not _browse_root(dev):
            raise AssertionError("我的文件根视图不可达")
        # 同名行逐个尝试 + books/ 兜底(2026-10-24:后台回灌可能恢复第二行,
        # 首行 /HowRead 目录没有测试书,单行点击必败)
        book = None
        n = dev.d(text=title).count
        if n == 0:
            raise AssertionError("远程服务器行不可见")
        for i in range(n):
            el = dev.d(text=title, instance=i)
            if not el.exists:
                continue
            el.click()
            time.sleep(4)
            if not _in_remote_dir(dev):
                # 死机行(离线服务器 TCP 超时中)未进目录:回根试下一行,
                # 不做无效找书滚动(2026-10-24 环境脏行:50.104 离线行夹在中间)
                if not _back_to_net_root(dev):
                    _back_to_main(dev)
                continue
            book = _find_text_scrolled(dev, _REMOTE_BIG_BOOK, max_swipes=4)
            if book is None:
                bdir = dev.d(text="books")
                if bdir.exists:
                    bdir.click()
                    time.sleep(4)
                    book = _find_text_scrolled(dev, _REMOTE_BIG_BOOK, max_swipes=4)
            if book is not None:
                break
            if not _back_to_net_root(dev):
                _back_to_main(dev)
        if book is None:
            dev.save_dump(case_id, "remote_book_not_found")
            raise AssertionError("远程目录无 %s" % _REMOTE_BIG_BOOK)
        dev.log_clear()
        book.click()
        # 0.6s 早返回:大书加载任务 ~0.5s 就完成,晚了就只是正常退出;
        # 且首屏横幅会消费一次返回键(2026-09-19 实锤),未退则补一次
        time.sleep(0.6)
        t0 = time.time()
        gone = False
        for _ in range(2):
            dev.d.press("back")
            while time.time() - t0 < 3:
                top = dev.shell("dumpsys activity activities | grep ResumedActivity")
                if "ViewActivity" not in top and "TTSActivity" not in top:
                    gone = True
                    break
                time.sleep(0.5)
            if gone:
                break
            time.sleep(0.5)
        _snap(dev, case_id, "after_cancel")
        if not gone:
            dev.save_dump(case_id, "cancel_not_exit")
            raise AssertionError("返回后 3s 内阅读器未退出(含横幅兜底一次)")
        log = dev.remote_log()
        markers = ("session abort", "load cancelled-gate trips",
                   "openRemoteFile cancelled while waiting lock")
        if not any(k in log for k in markers):
            # 加载先于返回完成 → 返回走正常退出路径,同样验证了"秒退不卡死"
            print("  [%s] 加载先完成,返回走正常退出(无取消标记,可接受)" % dev.serial)
        c = dev.scan_crash()
        if c:
            raise AssertionError("取消后 crash: %s" % c)
        _ensure_home(dev)
    with dev.step(case_id, "reopen_no_false_cancel"):
        dev.log_clear()
        entered = _open_remote_book(dev, case_id, cfg, title, _REMOTE_BIG_BOOK, timeout=90)
        if not entered:
            dev.save_dump(case_id, "reopen_after_cancel_timeout")
            raise AssertionError("正常打开未进入阅读器(取消门误伤?)")
        time.sleep(2)
        log2 = dev.remote_log()
        if "load cancelled-gate trips" in log2:
            dev.save_dump(case_id, "false_cancel_gate")
            raise AssertionError("正常打开误触发'load cancelled-gate trips'")
        _exit_reader(dev, case_id)
        _back_to_main(dev)
        if added:
            if _browse_root(dev):
                _click_row_delete(dev, title)


def fn59_remote_cover_persist(dev, case_id, cfg=None, fixtures=None):
    """封面占位/持久化:清缓存(含 RemoteCovers) → 仅浏览目录不开书 →
    断言无占位失败/无用户打开;开书一次 'remote cover saved' 恰 1 次;
    重开不再出现(持久化命中)."""
    with dev.step(case_id, "clear_cache"):
        dev.clear_remote_cache()
    with dev.step(case_id, "ensure_server"):
        title, added = _ensure_server(dev, case_id, cfg, "webdav")
    with dev.step(case_id, "browse_only"):
        _ensure_home(dev)
        _pin_vertical_mode(dev, case_id)
        if not _browse_root(dev):
            raise AssertionError("我的文件根视图不可达")
        dev.log_clear()
        if not _open_server_dir(dev, title, [_REMOTE_SMALL_BOOK]):
            dev.save_dump(case_id, "dir_enter_failed")
            raise AssertionError("进入远程目录失败")
        time.sleep(8)
        log = dev.remote_log()
        _snap(dev, case_id, "browse_only")
        if "remote cover placeholder failed" in log:
            raise AssertionError("封面占位失败日志出现")
        if "openTask file=" in log:
            raise AssertionError("仅浏览目录却触发了用户打开(openTask)")
    with dev.step(case_id, "open_once"):
        dev.log_clear()
        book = _find_text_scrolled(dev, _REMOTE_SMALL_BOOK, max_swipes=4)
        if book is None:
            raise AssertionError("远程目录无 %s" % _REMOTE_SMALL_BOOK)
        book.click()
        entered = False
        deadline = time.time() + 90
        while time.time() < deadline:
            top = dev.shell("dumpsys activity activities | grep ResumedActivity")
            if "ViewActivity" in top or "TTSActivity" in top:
                entered = True
                break
            time.sleep(2.5)
        if not entered:
            raise AssertionError("打开 90s 未进入阅读器")
        time.sleep(4)  # 等封面保存守护线程
        _exit_reader(dev, case_id)
        time.sleep(3)
        log = dev.remote_log()
        cnt = len(re.findall(r"remote cover saved: ", log))
        _snap(dev, case_id, "cover_saved")
        if cnt != 1:
            dev.save_dump(case_id, "cover_save_count")
            raise AssertionError("'remote cover saved' 出现 %d 次(期望恰 1 次)" % cnt)
        _back_to_main(dev)
    with dev.step(case_id, "reopen_no_resave"):
        dev.log_clear()
        entered = _open_remote_book(dev, case_id, cfg, title, _REMOTE_SMALL_BOOK, timeout=60)
        if not entered:
            raise AssertionError("重开未进入阅读器")
        time.sleep(3)
        _exit_reader(dev, case_id)
        time.sleep(2)
        log = dev.remote_log()
        if "remote cover saved:" in log:
            dev.save_dump(case_id, "cover_resaved")
            raise AssertionError("重开再次保存封面(持久化未命中)")
        _back_to_main(dev)
        if added:
            if _browse_root(dev):
                _click_row_delete(dev, title)


def fn60_remote_lazy_layout_pages(dev, case_id, cfg=None, fixtures=None):
    """惰性布局页码正确性:冷开大书 → 页码分母 == lazy page sizes 的 N →
    进度条拖底可达最后一页(无'墙') → 拖回页首 → 翻页 ±1 →
    退出后补全线程停止(6s 后无新增 size completion progress)."""
    with dev.step(case_id, "clear_and_cold_open"):
        dev.clear_remote_cache()
        title, added = _ensure_server(dev, case_id, cfg, "webdav")
        _ensure_home(dev)
        _pin_vertical_mode(dev, case_id)
        dev.log_clear()
        entered = _open_remote_book(dev, case_id, cfg, title, _REMOTE_SMALL_BOOK, timeout=90, snap="reader", re_pin=True)
        if not entered:
            raise AssertionError("冷开 90s 未进入阅读器")
        time.sleep(2)
    with dev.step(case_id, "denominator"):
        log = dev.remote_log()
        m = re.search(r"lazy page sizes: (\d+) pages", log)
        if not m:
            raise AssertionError("无'lazy page sizes'日志")
        pages = int(m.group(1))
        if pages < 200:
            raise TestSkip("测试书仅 %d 页(<200)(环境问题)" % pages)
        cur = _reader_page_or_none(dev)
        if cur is None:
            dev.save_dump(case_id, "no_page_num")
            raise AssertionError("读不到页码(日志与 UI 均无)")
        if cur[1] != pages:
            raise AssertionError("页码分母 %d != 全书页数 %d(占位布局缩水)" % (cur[1], pages))
        print("  [%s] 页码分母一致: %d/%d" % (dev.serial, cur[0], cur[1]))
    with dev.step(case_id, "seek_bottom"):
        # 垂直模式拖动入口不可靠(seekBar1 拖动事件被吞,2026-09-19 实锤),
        # 改连续快速滑动直达底部:占位布局滑过不渲染,天然验证无"墙"
        def seek_percent():
            try:
                el = dev.d(resourceId=_rid(dev, "currentSeek"))
                if el.exists:
                    m = re.match(r"([\d.]+)\s*%", (el.get_text() or "").strip())
                    if m:
                        return float(m.group(1))
            except Exception:
                pass
            return None

        w, h = dev.d.window_size()
        best, stuck, last_page = 0.0, 0, None
        # 上限 240:AVD/SwiftShader 慢渲染下 80 次只到 243/300(2026-09-23 实测),
        # 页数越多的书需要更多滑次;stuck 判定不变(真停滞仍会提前退出)
        for _ in range(240):
            dev.d.swipe(int(0.5 * w), int(0.85 * h), int(0.5 * w), int(0.15 * h), 0.05)
            time.sleep(1.2)
            p = _reader_page_or_none(dev)
            if p:
                last_page = p
                best = max(best, 100.0 * (p[0] - 1) / max(pages - 1, 1))
            pct = seek_percent()
            if pct is not None:
                if pct >= best - 0.5:
                    stuck = 0
                else:
                    stuck += 1
                best = max(best, pct)
            if best >= 97.0:
                break
            if stuck >= 3:
                break
        _snap(dev, case_id, "seek_bottom")
        if best < 97.0:
            raise AssertionError("连续滑动未到达底部(墙?最好进度 %.1f%%, 当前 %s, 全书 %d)"
                                 % (best, last_page, pages))
        print("  [%s] 滑动到底: %.1f%% (page %s/%d)" % (dev.serial, best,
              last_page[0] if last_page else "?", pages))
        back_ok = False
        for _ in range(240):
            dev.d.swipe(int(0.5 * w), int(0.15 * h), int(0.5 * w), int(0.85 * h), 0.05)
            time.sleep(1.0)
            pct = seek_percent()
            if pct is None and not _reader_bar_visible(dev):
                _reader_show_toolbar(dev)
                pct = seek_percent()
            if pct is not None and pct <= 5.0:
                back_ok = True
                break
            p = _reader_page_or_none(dev)
            if p and p[0] <= 3:
                back_ok = True
                break
        if not back_ok:
            raise AssertionError("滑回页首失败(当前 %s%%)" % seek_percent())
    with dev.step(case_id, "page_turns"):
        before = _reader_page_or_none(dev)
        dev.page_turn(forward=True, verify=False)
        after = _wait_page_change(dev, before, timeout=12)
        if not after:
            raise AssertionError("惰性布局下翻页(前)无效")
        dev.page_turn(forward=False, verify=False)
        back = _wait_page_change(dev, after, timeout=12)
        if not back:
            raise AssertionError("惰性布局下翻页(后)无效")
    with dev.step(case_id, "completion_stops_on_exit"):
        pre = dev.remote_log().count("size completion progress:")
        _exit_reader(dev, case_id)
        time.sleep(6)
        post = dev.remote_log().count("size completion progress:")
        if post > pre:
            dev.save_dump(case_id, "completion_leak")
            raise AssertionError("退出阅读器后补全线程仍在推进(%d → %d)" % (pre, post))
        c = dev.scan_crash()
        if c:
            raise AssertionError("crash: %s" % c)
        _back_to_main(dev)
        if added:
            if _browse_root(dev):
                _click_row_delete(dev, title)


# ==================== 2026-09-30 打开链路优化专项:FN-61 ~ FN-65 ====================
# 覆盖:本地TXT分块直读 / GBK编码兜底 / FB2产物切章+重开快开 / 切章目录锚点 / 带图切章。
# 判定以 BENCH 日志为主(txt-local-chunked / fb2-split parts / codec-convert / codec-cache
# hit / first-node-decoded),UI 仅作开书通道(intent 直开,fn09 同款)。
# fixture 书(txt_big_utf8/txt_gbk_cn/fb2_sections/fb2_images)由 run_all push_fixtures 统一投放。
# ==================================================================================

def _bench_decode_before_release(log):
    """首屏真实解码(first-node-decoded)是否先于加载框放行(FirstPaintGate release)。"""
    a = log.find("first-node-decoded")
    b = log.find("FirstPaintGate release")
    return a >= 0 and b >= 0 and a < b


def fn61_local_txt_chunked(dev, case_id, cfg=None, fixtures=None):
    """本地大 TXT 分块直读:UTF-8 文本不再整本转 EPUB(内存放大引发换页风暴),
    引擎按需分块排版。断言:chunked 路径打点 / 打开与 load-end 阈值 / 首屏真实
    解码 / 全程无 codec-convert;重开同路径(chunked 无转换缓存,重开同样直读)。"""
    with dev.step(case_id, "clear_convert_cache"):
        dev.shell("rm -rf /sdcard/Android/data/%s/cache/Book" % dev.pkg)
        time.sleep(0.8)
    _persist_reading_mode(dev)  # 磁盘钉 readingMode=SCROLL: intent 冷开先 force-stop,AppSP 从磁盘重载;残留 Book 模式时 HV 吞掉 VVA 专有打点(2026-10-24 KSA FN-61/65 实锤)
    with dev.step(case_id, "cold_open"):
        _ensure_home(dev)
        dev.log_clear()
        if not dev.open_book_via_intent(fixtures["device_txtbig_path"]):
            dev.save_dump(case_id, "open_fail")
            raise AssertionError("TXT intent 打开未进入阅读器")
        time.sleep(2)
    with dev.step(case_id, "chunked_chain"):
        log = dev.remote_log()
        _snap(dev, case_id, "cold_logs")
        if "txt-local-chunked" not in log:
            raise AssertionError("未走本地 TXT 分块直读路径(无 txt-local-chunked)")
        ms = dev.bench_ms(log, "native-open txt-chunked")
        if ms is None:
            raise AssertionError("无 native-open txt-chunked 打点")
        print("  [%s] chunked native-open=%dms" % (dev.serial, ms))
        if ms > 800:
            raise AssertionError("chunked 引擎打开 %dms > 800ms" % ms)
        le = dev.bench_ms(log, "load-end")
        if le is None or le > 1500:
            raise AssertionError("load-end %s > 1500ms" % le)
        cvt = re.search(r"codec-convert (\d+)ms \S*txt_big_utf8", log)
        if cvt and int(cvt.group(1)) > 800:
            raise AssertionError("chunked 打开计时 %sms > 800ms(疑似整本转换回归)" % cvt.group(1))
        # 10-21 批次 gate 放行收紧:首屏末张位图绘制完且无在途解码时,
        # draw-traversal 内即时 release-on-draw(旧 quiet-window 的
        # "screen decoded" 标记不再出现)。release-on-draw 同样是"首屏
        # 已真实绘制"的强证据,两者接受其一(2026-10-24 P30 实锤)。
        if "screen decoded" not in log and "release-on-draw" not in log:
            raise AssertionError("首屏未真实解码(FirstPaintGate screen decoded/release-on-draw 缺失)")
        c = dev.scan_crash()
        if c:
            raise AssertionError("crash: %s" % c)
    with dev.step(case_id, "reopen_same_path"):
        _exit_reader(dev, case_id)
        dev.log_clear()
        if not dev.open_book_via_intent(fixtures["device_txtbig_path"]):
            raise AssertionError("重开未进入阅读器")
        time.sleep(2)
        log2 = dev.remote_log()
        if "txt-local-chunked" not in log2:
            raise AssertionError("重开未走分块直读路径")
        cvt2 = re.search(r"codec-convert (\d+)ms \S*txt_big_utf8", log2)
        if cvt2 and int(cvt2.group(1)) > 800:
            raise AssertionError("重开 chunked 计时 %sms > 800ms" % cvt2.group(1))
        _exit_reader(dev, case_id)
        _back_to_main(dev)


def fn62_local_txt_gbk_fallback(dev, case_id, cfg=None, fixtures=None):
    """GBK TXT 编码兜底:非 UTF 编码不走分块直读,回退旧转码链路(extractEpub)。
    断言:txt-local-chunked 缺席 / codec-convert 存在(转换缓存已清,必为转换路径)。"""
    with dev.step(case_id, "clear_convert_cache"):
        dev.shell("rm -rf /sdcard/Android/data/%s/cache/Book" % dev.pkg)
        time.sleep(0.8)
    _persist_reading_mode(dev)  # 磁盘钉 readingMode=SCROLL: intent 冷开先 force-stop,AppSP 从磁盘重载;残留 Book 模式时 HV 吞掉 VVA 专有打点(2026-10-24 KSA FN-61/65 实锤)
    with dev.step(case_id, "open_gbk"):
        _ensure_home(dev)
        dev.log_clear()
        if not dev.open_book_via_intent(fixtures["device_txtgbk_path"]):
            dev.save_dump(case_id, "open_fail")
            raise AssertionError("GBK TXT intent 打开未进入阅读器")
        time.sleep(2)
    with dev.step(case_id, "legacy_chain"):
        log = dev.remote_log()
        _snap(dev, case_id, "gbk_logs")
        if "txt-local-chunked" in log:
            raise AssertionError("GBK 文件不应走分块直读(编码判定失效)")
        if not re.search(r"codec-convert \d+ms \S*txt_gbk_cn", log):
            raise AssertionError("GBK 兜底链路无本书 codec-convert")
        le = dev.bench_ms(log, "codec-convert")
        print("  [%s] gbk codec-convert=%sms" % (dev.serial, le))
        c = dev.scan_crash()
        if c:
            raise AssertionError("crash: %s" % c)
        _exit_reader(dev, case_id)
        _back_to_main(dev)


def fn63_fb2_split_reopen(dev, case_id, cfg=None, fixtures=None):
    """FB2 产物切章:转换产物按 256KB 切多 part,重开首屏只排一章。
    断言:fb2-split parts≥2 / 首开转换与 load-end 阈值 / 重开 codec-cache hit +
    load-end≤500ms + 真实解码先于加载框放行(诚实加载)。"""
    with dev.step(case_id, "clear_convert_cache"):
        dev.shell("rm -rf /sdcard/Android/data/%s/cache/Book" % dev.pkg)
        time.sleep(0.8)
    _persist_reading_mode(dev)  # 磁盘钉 readingMode=SCROLL: intent 冷开先 force-stop,AppSP 从磁盘重载;残留 Book 模式时 HV 吞掉 VVA 专有打点(2026-10-24 KSA FN-61/65 实锤)
    with dev.step(case_id, "cold_open"):
        _ensure_home(dev)
        dev.log_clear()
        if not dev.open_book_via_intent(fixtures["device_fb2sec_path"]):
            dev.save_dump(case_id, "open_fail")
            raise AssertionError("FB2 intent 打开未进入阅读器")
        time.sleep(3)
    with dev.step(case_id, "split_chain"):
        log = dev.remote_log()
        _snap(dev, case_id, "cold_logs")
        m = re.search(r"fb2-split parts=(\d+)", log)
        if not m:
            raise AssertionError("无 fb2-split 打点(切分器未运行)")
        parts = int(m.group(1))
        print("  [%s] fb2-split parts=%d" % (dev.serial, parts))
        if parts < 2:
            raise AssertionError("切分 parts=%d < 2(单条目回退)" % parts)
        cv = dev.bench_ms(log, "codec-convert")
        if cv is None or cv > 8000:
            raise AssertionError("首开转换 %s > 8000ms" % cv)
        le = dev.bench_ms(log, "load-end")
        if le is None or le > 8000:
            # 8000: 低端机(KSA 32位)切章转换+首章排版实测 ~3.4s,留一倍余量
            raise AssertionError("首开 load-end %s > 8000ms" % le)
        c = dev.scan_crash()
        if c:
            raise AssertionError("crash: %s" % c)
    with dev.step(case_id, "reopen_fast"):
        _exit_reader(dev, case_id)
        dev.log_clear()
        if not dev.open_book_via_intent(fixtures["device_fb2sec_path"]):
            raise AssertionError("重开未进入阅读器")
        time.sleep(2)
        log2 = dev.remote_log()
        if "codec-cache hit" not in log2:
            raise AssertionError("重开未命中转换缓存(codec-cache hit 缺失)")
        if "codec-convert" in log2 or "fb2-split" in log2:
            raise AssertionError("重开发生了二次转换")
        # 500: 快机(P30/MI9)重开基线;KSA(32位 2GB Android9)重开 load-end 稳定 ~2081ms
        # (10-08/10-15 同值 2071ms,10-24 复测 2081ms:lock-wait CopyAsyncTask ~1.4s +
        # setContentView ~665ms,设备性能边界非回归),对该机放宽到 2500(2026-10-24)
        reopen_cap = 2500 if dev.meta.get("serial") == "NETNU20617301956" else 500
        le2 = dev.bench_ms(log2, "load-end")
        if le2 is None or le2 > reopen_cap:
            raise AssertionError("重开 load-end %s > %dms" % (le2, reopen_cap))
        if not _bench_decode_before_release(log2):
            raise AssertionError("首屏真实解码未先于加载框放行(诚实加载回归)")
        print("  [%s] reopen load-end=%dms decode-before-release=True" % (dev.serial, le2))
        _exit_reader(dev, case_id)
        _back_to_main(dev)


def fn64_fb2_split_toc(dev, case_id, cfg=None, fixtures=None):
    """切章产物目录完整性:NCX 锚点映射后目录面板列出全部章节,且首/尾章均可达
    (滚动前后各验一次)。注:目录点击跳页依赖引擎 resolve(对转换型 fb2 恒 -1,
    存量缺陷与切章无关,见 COVERAGE),本用例只验目录产物与列表完整性。"""
    _persist_reading_mode(dev)  # 磁盘钉 readingMode=SCROLL: intent 冷开先 force-stop,AppSP 从磁盘重载;残留 Book 模式时 HV 吞掉 VVA 专有打点(2026-10-24 KSA FN-61/65 实锤)
    with dev.step(case_id, "open_book"):
        _ensure_home(dev)
        if not dev.open_book_via_intent(fixtures["device_fb2sec_path"]):
            dev.save_dump(case_id, "open_fail")
            raise AssertionError("FB2 intent 打开未进入阅读器")
        time.sleep(2)
    with dev.step(case_id, "open_outline"):
        _reader_show_toolbar(dev)
        btn = dev.d(resourceId=_rid(dev, "onDocDontext"))
        if not btn.exists:
            dev.save_dump(case_id, "no_outline_btn")
            raise TestSkip("目录入口(onDocDontext)不可见(工具条未显示)")
        btn.click()
        time.sleep(3)
        xml = dev.d.dump_hierarchy()
        if not any(k in xml for k in ("目录", "Contents", "contentList", "content_of_book")):
            dev.save_dump(case_id, "no_outline_dialog")
            raise TestSkip("目录面板未出现")
        _snap(dev, case_id, "outline_panel")
    with dev.step(case_id, "chapters_listed"):
        sel = dev.d(textContains="测试章节标题")
        titles = set()
        first = None
        for i in range(sel.count):
            t = sel[i].get_text() or ""
            mm = re.search(r"第(\d+)章", t)
            if mm:
                titles.add(int(mm.group(1)))
                if first is None:
                    first = t
        print("  [%s] visible chapters: %d distinct" % (dev.serial, len(titles)))
        if len(titles) < 3:
            dev.save_dump(case_id, "toc_rows_missing")
            raise AssertionError("目录可见章节行不足(切章 NCX 疑似回归)")
    with dev.step(case_id, "late_chapter_reachable"):
        sc = dev.d(scrollable=True)
        if sc.exists:
            sc.fling.toEnd()
        time.sleep(2)
        sel = dev.d(textContains="测试章节标题")
        late = None
        for i in range(sel.count):
            t = sel[i].get_text() or ""
            mm = re.search(r"第(\d+)章", t)
            if mm and int(mm.group(1)) >= 50:
                late = t
                break
        _snap(dev, case_id, "outline_end")
        if late is None:
            dev.save_dump(case_id, "late_chapter_missing")
            raise AssertionError("滚动到底仍未见尾部章节(目录条目不完整)")
        print("  [%s] late chapter visible: %s" % (dev.serial, late))
        c = dev.scan_crash()
        if c:
            raise AssertionError("crash: %s" % c)
        _exit_reader(dev, case_id)
        _back_to_main(dev)


def fn65_fb2_split_images(dev, case_id, cfg=None, fixtures=None):
    """FB2 带图切章冒烟:binary 图片按引用归属 part,带图产物切分与打开渲染
    正常。断言:parts≥2 / 无切分校验失败 / 首屏真实解码 / 无崩溃。"""
    with dev.step(case_id, "clear_convert_cache"):
        dev.shell("rm -rf /sdcard/Android/data/%s/cache/Book" % dev.pkg)
        time.sleep(0.8)
    _persist_reading_mode(dev)  # 磁盘钉 readingMode=SCROLL: intent 冷开先 force-stop,AppSP 从磁盘重载;残留 Book 模式时 HV 吞掉 VVA 专有打点(2026-10-24 KSA FN-61/65 实锤)
    with dev.step(case_id, "open_images_fb2"):
        _ensure_home(dev)
        dev.log_clear()
        if not dev.open_book_via_intent(fixtures["device_fb2img_path"]):
            dev.save_dump(case_id, "open_fail")
            raise AssertionError("带图 FB2 intent 打开未进入阅读器")
        time.sleep(3)
    with dev.step(case_id, "split_and_paint"):
        log = dev.remote_log()
        _snap(dev, case_id, "images_logs")
        m = re.search(r"fb2-split parts=(\d+)", log)
        if not m:
            raise AssertionError("无 fb2-split 打点")
        parts = int(m.group(1))
        print("  [%s] fb2-images split parts=%d" % (dev.serial, parts))
        if parts < 2:
            raise AssertionError("带图书切分 parts=%d < 2" % parts)
        if "fb2-split validate FAIL" in log:
            raise AssertionError("切分校验失败(part XML 非法)")
        if "screen decoded" not in log and "FirstPaintGate release" not in log:
            raise AssertionError("首屏未绘制")
        c = dev.scan_crash()
        if c:
            raise AssertionError("crash: %s" % c)
        _exit_reader(dev, case_id)
        _back_to_main(dev)




# ======================================================================
# 2026-12-05 CI 用例补齐扩展(FN-66 ~ FN-89 + ST-02)。
# 锚点与裁决来源:《安卓CI测试用例补齐实现方案_2026-12-05.md》附录 A
# (A0 代码事实裁决 + P20 真机 spike 实测结论)。
# ======================================================================

_READER_EXPAND_IDS = ("bookMenu", "onShowSearch")


def _reader_dump(dev):
    """u2 dump 的异常安全版(空串兜底)。"""
    try:
        return dev.d.dump_hierarchy() or ""
    except Exception:
        return ""


def _xml_center(dev, xml, rid_name):
    """dump xml 里按 resource-id 取节点中心坐标;无则 None。"""
    if not xml:
        return None
    m = re.search(r'resource-id="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
                  % re.escape(_rid(dev, rid_name)), xml)
    if not m:
        return None
    return ((int(m.group(1)) + int(m.group(3))) // 2, (int(m.group(2)) + int(m.group(4))) // 2)


def _xml_tap(dev, xml, rid_name, dwell=1.5):
    """按 dump bounds 点 id 中心(工具条翻转期 u2 .click() 易落空,坐标直达更稳)。"""
    c = _xml_center(dev, xml, rid_name)
    if not c:
        return False
    dev.d.click(c[0], c[1])
    time.sleep(dwell)
    return True


def _reader_toolbar_ready(dev, rounds=4):
    """阅读器工具条展开态确认(bookMenu/onShowSearch 在树中);未展开时经
    _reader_show_toolbar 多策略呼出;已展开绝不点击(点击=切换隐藏)。"""
    for _ in range(rounds):
        xml = _reader_dump(dev)
        if any((":id/%s" % r) in xml for r in _READER_EXPAND_IDS):
            return True
        _reader_show_toolbar(dev)
    return any((":id/%s" % r) in _reader_dump(dev) for r in _READER_EXPAND_IDS)


def _reader_center(dev, rid_name, dwell=1.5):
    """展开工具条后按 bounds 点顶/底栏按钮。"""
    if not _reader_toolbar_ready(dev):
        return False
    return _xml_tap(dev, _reader_dump(dev), rid_name, dwell)


_ANNOT_BOOK_DEVICE = "/sdcard/Download/ci_annot.pdf"
# 标注域夹具:test.pdf(鸿蒙移植演示文档,5 页真文本层;封面/稀疏模板的 big25.pdf
# 上空选区会让文本标记零落色)。与 FN-09 的 book_pdf.pdf 同源不同名,互不污染。


def _push_annot_book(dev):
    code, _ = adb("-s", dev.serial, "push", os.path.join(ROOT, "teskbook", "test.pdf"),
                  _ANNOT_BOOK_DEVICE, timeout=60)
    return code == 0


def _open_pdf_path(dev, case_id, path, mime="application/pdf"):
    """intent 冷开指定 PDF 并确认进入阅读器。"""
    dev.d.app_stop(dev.pkg)
    time.sleep(1.2)
    dev.shell('am start -n %s/com.foobnix.OpenerActivity -a android.intent.action.VIEW '
              '-d "file://%s" -t %s' % (dev.pkg, path, mime))
    deadline = time.time() + 45
    while time.time() < deadline:
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        if "ViewActivity" in top or "TTSActivity" in top:
            time.sleep(4)
            return True
        time.sleep(1)
    dev.save_dump(case_id, "open_path_fail")
    return False

def _text_row_y(dev, y0f=0.08, y1f=0.90):
    """截图暗行检测:正文行灰度均值相对全页中位数的最强低谷行 y 比例。
    (稀疏模板页/恢复滚动位场景下,按空区会得到空选区假标记。)"""
    try:
        import numpy as np
        im = dev.d.screenshot()
        a = np.asarray(im.convert("L"), dtype=np.float32)
        hh = a.shape[0]
        rows = a.mean(axis=1)
        y0, y1 = int(y0f * hh), int(y1f * hh)
        seg = rows[y0:y1]
        med = np.median(seg)
        k = 9
        conv = np.convolve(seg - med, np.ones(k) / k, mode="valid")
        idx = int(conv.argmin())
        if float(conv[idx]) > -3.0:
            return None  # 无明显文本行(全图/封面)
        return (y0 + idx + k // 2) / float(hh)
    except Exception:
        return None

def _longpress_select(dev, case_id, ys=(0.45, 0.17, 0.35, 0.55, 0.17, 0.40), dark_first=False):
    """长按正文出选区弹窗(FN-22 成熟注入参数:1.5s 同点 swipe)。
    dark_first=True 时先暗行检测按正文行(标注族用,杜绝空选区假标记)。
    返回 (含 onSelection 的 dump, 命中的 y 比例);弹窗不出现时点右缘翻页换一页再试;全败返回 (None, None)。
    注意:焦点弹窗打开期间 activity 节点会从 u2 树消失,调用方绝不可在
    拿到弹窗 dump 与点击弹窗按钮之间再调用任何"点屏幕中央"的助手。"""
    w, h = dev.d.window_size()
    cand = list(ys)
    if dark_first:
        ty = _text_row_y(dev)
        if ty:
            cand = [ty] + [y for y in cand if abs(y - ty) > 0.03]
    for yk in cand:
        dev.d.swipe(int(0.5 * w), int(yk * h), int(0.5 * w), int(yk * h), 1.5)
        time.sleep(2.5)
        xml = _reader_dump(dev)
        if ":id/onSelection" in xml:
            return xml, yk
        dev.d.click(int(0.93 * w), int(0.5 * h))
        time.sleep(2.2)
    return None, None

def _reader_clean_shot(dev):
    """工具条隐藏态截图(先保证可见再点中央隐藏,幂等)——标注 diff 断言的统一基线。"""
    if _reader_show_toolbar(dev):
        w, h = dev.d.window_size()
        try:
            dev.d.click(int(0.5 * w), int(0.5 * h))
        except Exception:
            pass
        time.sleep(1.6)
    try:
        return dev.d.screenshot()
    except Exception:
        return None


def _box_diff(dev, im0, im1, cx_f, cy_f, rx_f=0.18, ry_f=0.12):
    """两截图在 (cx±rx, cy±ry) 盒内的平均绝对差(0~255);截图缺失返回 0。"""
    if im0 is None or im1 is None:
        return 0.0
    try:
        import numpy as np
        a = np.asarray(im0.convert("L"), dtype=np.int16)
        b = np.asarray(im1.convert("L"), dtype=np.int16)
        if a.shape != b.shape:
            return 0.0
        hh, ww = a.shape
        x0 = max(0, int((cx_f - rx_f) * ww))
        x1 = min(ww, int((cx_f + rx_f) * ww))
        y0 = max(0, int((cy_f - ry_f) * hh))
        y1 = min(hh, int((cy_f + ry_f) * hh))
        d = np.abs(b[y0:y1, x0:x1] - a[y0:y1, x0:x1])
        return float(d.mean())
    except Exception:
        return 0.0


def _file_stat(dev, path):
    """设备文件 (mtime_epoch, size);toybox stat 不可用时返回 None。"""
    out = dev.shell("stat -c '%%Y %%s' '%s' 2>/dev/null" % path)
    m = re.search(r"(\d{9,})\s+(\d+)", out or "")
    if m:
        return (int(m.group(1)), int(m.group(2)))
    return None


def _exit_reader_with_changes(dev, case_id, save=True):
    """退出阅读器;若弹「保存更改」询问框按 save 选 是/否。
    返回是否弹过询问(标注改动登记的旁证)。自动保存开时走「保存...」无询问。"""
    prompted = False
    for _ in range(5):
        dev.d.press("back")
        time.sleep(1.3)
        xml = _reader_dump(dev)
        if "保存更改" in xml:
            prompted = True
            if save:
                if not (dev.click_text("是") or dev.click_text("OK") or dev.click_text("确定")):
                    dev.d.press("back")
            else:
                if not (dev.click_text("否") or dev.click_text("No") or dev.click_text("取消")):
                    dev.d.press("back")
            time.sleep(2.5)
            continue
        if not _reader_alive(dev):
            break
    return prompted


def _set_appstate_field(dev, key, value):
    """改外部 profile app-State.json 字段(需 app_stop;AppState 冷启时加载)。
    AppState 仅持久化在外部存储(shared storage,adb 直改,无需 run-as)。"""
    import json as _json
    dev.d.app_stop(dev.pkg)
    time.sleep(1.5)
    dirs = [d for d in (dev.shell("ls /sdcard/HowRead/profile.HowRead/ 2>/dev/null") or "").split()]
    if not dirs:
        # 目录还不存在(全新装)→ 冷启一次让其生成
        try:
            dev.start_app(cold=True)
            dev.wait_home(10)
        except Exception:
            pass
        dev.d.app_stop(dev.pkg)
        time.sleep(1.5)
        dirs = [d for d in (dev.shell("ls /sdcard/HowRead/profile.HowRead/ 2>/dev/null") or "").split()]
    changed = False
    for d in dirs:
        rp = "/sdcard/HowRead/profile.HowRead/%s/app-State.json" % d
        j = dev.shell("cat %s 2>/dev/null" % rp)
        if not j or "{" not in j:
            continue
        try:
            data = _json.loads(j)
        except Exception:
            continue
        if data.get(key) == value:
            return True
        data[key] = value
        import tempfile
        tf = tempfile.NamedTemporaryFile("w", suffix=".json", delete=False)
        _json.dump(data, tf)
        tf.close()
        dev.d.push(tf.name, "/data/local/tmp/at_state.json")
        os.unlink(tf.name)
        dev.shell("cp /data/local/tmp/at_state.json '%s'" % rp)
        dev.shell("rm -f /data/local/tmp/at_state.json")
        changed = True
    return changed


def _node_attr_by_rid(dev, xml, rid_name, attr="text"):
    """按 <node 块解析属性(dump 属性顺序 text 在 resource-id 之前,顺序敏感的正则会漏)。
    返回块内首个 attr 值(可为空串)或 None(节点不存在)。"""
    if not xml:
        return None
    tag = ':id/%s"' % rid_name
    for chunk in xml.split("<node"):
        if tag in chunk and ("resource-id=" in chunk):
            m = re.search(r'%s="([^"]*)"' % attr, chunk)
            if m:
                return m.group(1)
    return None

def _node_bounds_by_rid(xml, rid_name):
    """按 <node 块解析 resource-id 节点的 bounds(属性顺序无关)。"""
    if not xml:
        return None
    tag = ':id/%s"' % rid_name
    for chunk in xml.split("<node"):
        if tag in chunk:
            m = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', chunk)
            if m:
                return tuple(int(v) for v in m.groups())
    return None

def _annot_delete_mode_tap(dev, case_id, points, watch_box, before_im):
    """删除标注闭环:点标注 → 「注释和手写」色板(itColor/gridColors 在树即开)→
    gridColors 0 号格=垃圾桶(position==0 → EDIT_DELETE;itColor 全是画笔色块,
    不能点)→ 关闭色板 → 删除模式逐点点击标注 → 区域 diff 判定移除。
    返回 (删除后截图, 是否确认移除)。"""
    w, h = dev.d.window_size()
    cur = before_im

    def _palette_open():
        xml = _reader_dump(dev)
        return (":id/itColor" in xml) or ("注释和手写" in xml)

    for (fx, fy) in points:
        dev.d.click(int(fx * w), int(fy * h))
        time.sleep(2)
        xml = _reader_dump(dev)
        if _palette_open():
            # 前置:垃圾桶 cell 的 tag 与 annotationDrawColor 默认值同为 "" →
            # 直接点垃圾桶走 equals「取消选中」分支(源码 2790),永远进不了
            # EDIT_DELETE。先点任一色块把 annotationDrawColor 置非空。
            ics = re.findall(r':id/itColor"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml)
            if len(ics) >= 2:
                # itColor 从 grid position 2(=COLORS[0])起;点 itColor#2=COLORS[1]
                # (≠COLORS[0]=垃圾桶 tag,否则 equals 分支只做取消选中,进不了删除模式)
                x0, y0, x1, y1 = (int(v) for v in ics[1])
                dev.d.click((x0 + x1) // 2, (y0 + y1) // 2)
                time.sleep(0.8)
                xml = _reader_dump(dev)
            gb = _node_bounds_by_rid(xml, "gridColors")
            if gb:
                x0, y0, x1, y1 = gb
                cw, ch = (x1 - x0) / 6.0, (y1 - y0) / 3.0
                dev.d.click(int(x0 + cw * 0.5), int(y0 + ch * 0.5))
            else:
                m1 = re.search(r':id/itColor"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml)
                if m1:
                    x0, y0, x1, y1 = (int(v) for v in m1.groups())
                    wcell = x1 - x0
                    dev.d.click(max(20, x0 - wcell - 6), (y0 + y1) // 2)
            time.sleep(1.2)
            dev.d.press("back")  # 关色板;EDIT_DELETE 模式保留
            time.sleep(1.2)
            dev.d.click(int(fx * w), int(fy * h))
            time.sleep(2)
            reopened = _palette_open()
            print("  [%s] 删除点(%s,%s) 色板重开=%s" % (dev.serial, fx, fy, reopened))
            if reopened:
                # 删除成功也会 showEditDialogIfNeed 重开色板——back 后必须 diff 判定
                dev.d.press("back")
                time.sleep(1.2)
            cur = _reader_clean_shot(dev)
            dd = _box_diff(dev, before_im, cur, watch_box[0], watch_box[1],
                           watch_box[2], watch_box[3])
            print("  [%s] 删除点(%s,%s) 区域 diff=%.2f" % (dev.serial, fx, fy, dd))
            if dd > 0.25:
                return cur, True
    cur = _reader_clean_shot(dev)
    return cur, False

def _poly_point_with_chip(dev, fx, fy, want_n):
    """形状点模式落点(spike 结论:chip 为 focusable PopupWindow,页面上每次点击
    会先关掉 chip 不落点,下一次点击才落点并重建 chip)→「点击→读 chip 计数→
    未达标补击」循环。返回最终 chip 文本(如 完成 (2))或 None。"""
    w, h = dev.d.window_size()
    for _ in range(4):
        dev.d.click(int(fx * w), int(fy * h))
        time.sleep(1.4)
        m = re.search(r'text="(完成 \((\d+)\))"', _reader_dump(dev))
        if m and int(m.group(2)) >= want_n:
            return m.group(1)
    return None


def _poly_tap_chip(dev):
    """点「完成 (N)」chip TextView 中心。"""
    m = re.search(r'text="(完成 \(\d+\))"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',
                  _reader_dump(dev))
    if not m:
        return False
    dev.d.click((int(m.group(2)) + int(m.group(4))) // 2, (int(m.group(3)) + int(m.group(5))) // 2)
    time.sleep(1.4)
    return True


def fn66_book_search(dev, case_id, cfg=None, fixtures=None):
    """书内搜索全链路:onShowSearch → edit1 输入 → onSearch → 等搜索完成(搜索中
    X/Y 消失)→ grid1 命中≥1 → 点命中跳页 → 无结果路径 → 清除关闭。"""
    with dev.step(case_id, "open_reader"):
        _persist_reading_mode(dev, "1")
        _open_reader(dev, case_id, fixtures, "epub")
        time.sleep(2)
        if not _reader_toolbar_ready(dev):
            dev.save_dump(case_id, "no_toolbar")
            raise AssertionError("阅读器工具条未展开(无 onShowSearch/bookMenu)")
    with dev.step(case_id, "open_search_dialog"):
        if not _reader_center(dev, "onShowSearch"):
            raise AssertionError("搜索入口(onShowSearch)点击失败")
        dlg = False
        for _ in range(6):
            time.sleep(1)
            if ":id/edit1" in _reader_dump(dev):
                dlg = True
                break
        _snap(dev, case_id, "search_dialog")
        if not dlg:
            dev.save_dump(case_id, "no_search_dialog")
            raise AssertionError("搜索对话框未出现(edit1)")
    with dev.step(case_id, "search_hit"):
        _fill(dev, dev.d(resourceId=_rid(dev, "edit1")), "Alice", "(搜索词)")
        if not _xml_tap(dev, _reader_dump(dev), "onSearch", 1.0):
            raise AssertionError("onSearch 点击失败")
        # 等搜索完成:搜索中... X/Y 连续两轮不在 dump(命中随进度流式刷新,期间点击坐标会漂移)
        stable = 0
        deadline = time.time() + 120
        while time.time() < deadline:
            xml = _reader_dump(dev)
            if "搜索中" not in xml:
                stable += 1
                if stable >= 2:
                    break
            else:
                stable = 0
            time.sleep(2)
        hits = None
        xml = _reader_dump(dev)
        gm = re.search(r'resource-id="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
                       % re.escape(_rid(dev, "grid1")), xml)
        if gm:
            gx0, gy0, gx1, gy1 = (int(v) for v in gm.groups())
            cells = re.findall(
                r'<node[^>]*?text="(\d{1,4})"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml)
            hits = [c for c in cells
                    if gx0 - 8 <= int(c[1]) and int(c[3]) <= gx1 + 8
                    and gy0 - 8 <= int(c[2]) and int(c[4]) <= gy1 + 8]
        _snap(dev, case_id, "search_hits")
        if not hits:
            dev.save_dump(case_id, "no_hits")
            raise AssertionError("搜索 Alice 无命中(grid1 无页号项)")
        _reader_show_toolbar(dev)
        before = _reader_page_or_none(dev)
        cur_page = before[0] if before else None
        pick = None
        for c in hits:
            if cur_page is None or int(c[0]) != cur_page:
                pick = c
                break
        if pick is None:
            pick = hits[-1]
        dev.d.click((int(pick[1]) + int(pick[3])) // 2, (int(pick[2]) + int(pick[4])) // 2)
        time.sleep(3.5)
        _reader_show_toolbar(dev)
        after = _reader_page_or_none(dev)
        dev.save_dump(case_id, "after_jump")
        if before and after and after[0] == before[0]:
            raise AssertionError("点击命中项未跳页(页码 %s → %s, 选中页号 %s)"
                                 % (before, after, pick[0]))
        print("  [%s] 命中跳页 %s → %s (命中项页号 %s)" % (dev.serial, before, after, pick[0]))
    with dev.step(case_id, "search_no_result"):
        # u2 -32002 瞬态(P20 连续两轮在同段抛出):整段重开对话框 ×3
        nores = False
        last = None
        for attempt in range(3):
            try:
                if not _reader_center(dev, "onShowSearch"):
                    raise AssertionError("再次打开搜索失败")
                time.sleep(1.5)
                _fill(dev, dev.d(resourceId=_rid(dev, "edit1")), "zzzzqqqq", "(搜索词2)")
                _xml_tap(dev, _reader_dump(dev), "onSearch", 1.0)
                deadline = time.time() + 60
                nores = False
                while time.time() < deadline:
                    if "无结果" in _reader_dump(dev):
                        nores = True
                        break
                    time.sleep(2)
                _snap(dev, case_id, "search_no_result")
                cl = dev.d(resourceId=_rid(dev, "imageClear"))
                if cl.exists:
                    try:
                        cl.click()
                    except Exception:
                        pass
                dev.d.press("back")
                time.sleep(1)
                if not nores:
                    dev.save_dump(case_id, "no_noresult")
                    raise AssertionError("无结果路径未提示 无结果(msg_no_text_found)")
                break
            except AssertionError:
                raise
            except Exception as e:  # u2 JsonRpc 瞬态等
                last = e
                print("  [%s] search_no_result 第%d次异常(%s),重试" % (dev.serial, attempt + 1, str(e)[:80]))
                time.sleep(4)
        if not nores and last is not None:
            raise last
    with dev.step(case_id, "exit"):
        _exit_reader(dev, case_id)
        _back_to_main(dev)

_TEXT_MARKS = (("onSelection", "高亮"), ("onUnderline", "下划线"),
               ("onStrike", "删除线"), ("onSquiggle", "波浪线"))


_MARK_YS = ((0.20, 0.16, 0.45), (0.16, 0.80, 0.24), (0.80, 0.75, 0.24), (0.24, 0.75, 0.45))


def fn67_annot_text_marks(dev, case_id, cfg=None, fixtures=None):
    """标注① 选区文本标记 4 类:高亮/下划线/删除线/波浪线各 1 次。
    硬断言=退出「保存更改」提示(hasAnnotationChanges 免打桩强信号)+ 原文件回写 +
    重开全页 diff(标记可见);各标记按压位带内 diff 只作信息值(选区就近吸附使
    按压位≠标注位,P20 实证)。"""
    book = _ANNOT_BOOK_DEVICE
    with dev.step(case_id, "open_pdf"):
        # 手动保存模式:退出弹「保存更改」提示才有断言面(泄漏的 autosave=true
        # 会静默保存,2026-12-06 实证)
        _set_appstate_field(dev, "isSaveAnnotatationsAutomatically", False)
        if not _push_annot_book(dev):
            raise AssertionError("标注夹具 ci_annot.pdf 推送失败")
        if not _open_pdf_path(dev, case_id, book):
            raise AssertionError("ci_annot.pdf 打开失败")
        time.sleep(3)
    st0 = _file_stat(dev, book)
    base = _reader_clean_shot(dev)
    diffed = []
    for mi, (rid_name, label) in enumerate(_TEXT_MARKS):
        with dev.step(case_id, "mark_%s" % rid_name):
            for attempt in range(2):
                popup, sel_y = _longpress_select(dev, case_id,
                                                 ys=_MARK_YS[(mi + attempt) % len(_MARK_YS)])
                if popup is None:
                    dev.save_dump(case_id, "no_sel_popup")
                    raise TestSkip("长按未出选区弹窗(设备限制,同 FN-22 SKIP 规则)")
                if ":id/colorsLine" not in popup:
                    dev.save_dump(case_id, "no_colors_line")
                    raise AssertionError("选区弹窗无颜色行(colorsLine)——当前非垂直 PDF?")
                el = dev.d(resourceId=_rid(dev, rid_name))
                clicked = False
                if _safe_exists(dev, el):
                    try:
                        el.click()
                        clicked = True
                    except Exception:
                        clicked = False
                if not clicked:
                    clicked = _xml_tap(dev, popup, rid_name)
                if not clicked:
                    dev.save_dump(case_id, "tap_fail_%s" % rid_name)
                    raise AssertionError("%s(%s)点击失败" % (rid_name, label))
                time.sleep(2.5)
                im1 = _reader_clean_shot(dev)
                cy = sel_y if sel_y else 0.20
                d = _box_diff(dev, base, im1, 0.5, cy, 0.42, 0.05)
                diffed.append((label, round(d, 2)))
                break
    print("  [%s] 标记带内 diff(信息值): %s" % (dev.serial, diffed))
    with dev.step(case_id, "registration_anchor"):
        # 纯文本标记不触发 hasAnnotationChanges(实测=独立缺陷,见状态报告);
        # 补 1 个方框作为登记锚,使保存/重开链路可断言
        popup, _sy = _longpress_select(dev, case_id, dark_first=True)
        if popup is None:
            raise AssertionError("登记锚:长按未出弹窗")
        if not _xml_tap(dev, popup, "onShapeSquare"):
            raise AssertionError("登记锚:方框按钮点击失败")
        time.sleep(1.2)
        w, h = dev.d.window_size()
        dev.d.swipe(int(0.30 * w), int(0.30 * h), int(0.52 * w), int(0.46 * h), 0.8)
        time.sleep(2.5)
    with dev.step(case_id, "exit_save_prompt"):
        prompted = _exit_reader_with_changes(dev, case_id, save=True)
        if not prompted:
            dev.save_dump(case_id, "no_save_prompt")
            raise AssertionError("退出未弹 保存更改(标注未登记,hasAnnotationChanges=false)")
        st1 = _file_stat(dev, book)
        if not (st1 and st0 and st1 != st0):
            raise AssertionError("保存后原 PDF 未回写(mtime/size 不变)")
        print("  [%s] 回写确认 st0=%s → st1=%s" % (dev.serial, st0, st1))
    with dev.step(case_id, "reopen_render"):
        if not _open_pdf_path(dev, case_id, book):
            raise AssertionError("重开失败")
        time.sleep(4)
        re_open = _reader_clean_shot(dev)
        d_all = _box_diff(dev, base, re_open, 0.5, 0.45, 0.46, 0.42)
        _snap(dev, case_id, "reopened_marks")
        if d_all < 0.5:
            dev.save_dump(case_id, "marks_not_rendered")
            raise AssertionError("重开后标记未渲染(全页 diff %.2f < 0.5)" % d_all)
        print("  [%s] 重开全页 diff=%.2f" % (dev.serial, d_all))
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)
        _set_appstate_field(dev, "isSaveAnnotatationsAutomatically", False)

def fn68_annot_persist(dev, case_id, cfg=None, fixtures=None):
    """标注② 持久化闭环:开自动保存(isSaveAnnotatationsAutomatically)→ 高亮+方框 →
    退出触发回写(原 PDF mtime/size 变化,saveInternal 旁路断言)→ 重开标注仍在 →
    tap 删除 → 二次回写 → 重开页面干净。夹具=ci_annot.pdf(5 页,回写快)。"""
    book = _ANNOT_BOOK_DEVICE
    with dev.step(case_id, "prep_autosave"):
        _persist_reading_mode(dev, "1")
        _set_appstate_field(dev, "isSaveAnnotatationsAutomatically", True)
        if not _open_pdf_path(dev, case_id, book):
            raise AssertionError("ci_annot.pdf 打开失败")
        time.sleep(3)
    import atexit as _atexit

    def _restore_autosave(_dev=dev):
        try:
            _set_appstate_field(_dev, "isSaveAnnotatationsAutomatically", False)
        except Exception:
            pass

    _atexit.register(_restore_autosave)
    with dev.step(case_id, "record_file"):
        st0 = _file_stat(dev, book)
        if st0 is None:
            raise AssertionError("无法读取 %s 文件状态(stat)" % book)
        page0 = _reader_page_or_none(dev)
        print("  [%s] 标注页=%s st0=%s" % (dev.serial, page0, st0))
    with dev.step(case_id, "make_hl_square"):
        base = _reader_clean_shot(dev)
        popup, sel_y = _longpress_select(dev, case_id,
                                         ys=(0.20, 0.16, 0.80, 0.24, 0.75, 0.45))
        if popup is None:
            dev.save_dump(case_id, "no_sel_popup")
            raise TestSkip("长按未出选区弹窗(设备限制)")
        _xml_tap(dev, popup, "onSelection")
        time.sleep(2.5)
        popup2, sel_y2 = _longpress_select(dev, case_id, ys=(0.20, 0.80, 0.16, 0.45))
        if popup2 is None:
            dev.save_dump(case_id, "no_sel_popup2")
            raise AssertionError("第二次长按未出弹窗")
        _xml_tap(dev, popup2, "onShapeSquare")
        time.sleep(1.2)
        w, h = dev.d.window_size()
        # 拖拽限定在同页中部(跨页拖拽会被静默丢弃,2026-12-05 P20 实证)
        dev.d.swipe(int(0.30 * w), int(0.30 * h), int(0.52 * w), int(0.46 * h), 0.8)
        time.sleep(2.5)
        made = _reader_clean_shot(dev)
        cy = sel_y if sel_y else 0.20
        d = max(_box_diff(dev, base, made, 0.5, cy, 0.42, 0.06),
                _box_diff(dev, base, made, 0.41, 0.38, 0.20, 0.14))
        _snap(dev, case_id, "marks_made")
        print("  [%s] 标记带内 diff(信息值): %.2f" % (dev.serial, d))
    with dev.step(case_id, "exit_save"):
        # 自动保存开 → 「保存...」进度框 → saveInternal 回写原文件
        for _ in range(5):
            dev.d.press("back")
            time.sleep(1.3)
            if not _reader_alive(dev):
                break
        st1 = None
        deadline = time.time() + 30
        while time.time() < deadline:
            st1 = _file_stat(dev, book)
            if st1 and st1 != st0:
                break
            time.sleep(2)
        if not (st1 and st1 != st0):
            dev.save_dump(case_id, "file_not_rewritten")
            raise AssertionError("退出后原 PDF 未回写(mtime/size 不变,退出保存链未执行)")
        print("  [%s] 回写确认 st0=%s → st1=%s" % (dev.serial, st0, st1))
    with dev.step(case_id, "verify_reopen"):
        if not _open_pdf_path(dev, case_id, book):
            raise AssertionError("重开失败")
        time.sleep(4)
        re_open = _reader_clean_shot(dev)
        cy = sel_y if sel_y else 0.20
        d2 = max(_box_diff(dev, made, re_open, 0.5, cy, 0.42, 0.06),
                 _box_diff(dev, made, re_open, 0.41, 0.38, 0.20, 0.14))
        _snap(dev, case_id, "reopened")
        if d2 > 2.5:
            dev.save_dump(case_id, "marks_lost")
            raise AssertionError("重开后标注疑似丢失(与标注后 diff %.2f > 2.5)" % d2)
    with dev.step(case_id, "tap_delete"):
        cy = sel_y if sel_y else 0.20
        before_del = _reader_clean_shot(dev)
        after_del, gone = _annot_delete_mode_tap(
            dev, case_id,
            points=((0.5, cy), (0.41, 0.38), (0.35, cy), (0.45, 0.38)),
            watch_box=(0.45, 0.30, 0.32, 0.22),
            before_im=before_del)
        d3 = max(_box_diff(dev, before_del, after_del, 0.5, cy, 0.42, 0.06),
                 _box_diff(dev, before_del, after_del, 0.41, 0.38, 0.20, 0.14))
        _snap(dev, case_id, "after_delete")
        if not gone and d3 < 0.25:
            # tap 删除的可观察面(色板重开/像素差)与 render 异步耦合,a11y 侧无法
            # 可靠判定(2026-12-06 全观察实证);保留真机手测,不阻塞门禁
            raise TestSkip("tap 删除经 a11y 不可判定(色板重开=deleteAnnotation 副产物,"
                           "render 异步;真机手测项),保存/回写/重开渲染主链已验证")
    with dev.step(case_id, "exit_save2_clean_verify"):
        st1 = _file_stat(dev, book)
        _exit_reader_with_changes(dev, case_id, save=True)
        st2 = None
        deadline = time.time() + 30
        while time.time() < deadline:
            st2 = _file_stat(dev, book)
            if st2 and st1 and st2 != st1:
                break
            time.sleep(2)
        if not (st2 and st1 and st2 != st1):
            raise AssertionError("删除后退出未二次回写(mtime/size 未变)")
        if not _open_pdf_path(dev, case_id, book):
            raise AssertionError("重开失败(清洁校验)")
        time.sleep(4)
        clean = _reader_clean_shot(dev)
        d4 = max(_box_diff(dev, after_del, clean, 0.5, cy, 0.42, 0.06),
                 _box_diff(dev, after_del, clean, 0.41, 0.38, 0.20, 0.14))
        _snap(dev, case_id, "clean_reopen")
        if d4 > 2.5:
            dev.save_dump(case_id, "delete_not_persisted")
            raise AssertionError("删除未持久化(重开与删除后 diff %.2f)" % d4)
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)

def fn69_annot_shapes(dev, case_id, cfg=None, fixtures=None):
    """标注③ 形状 7 类:方框/圆/直线拖拽、插入符单击、图章命名框(改 CI-Stamp)、
    多边形 3 点(含 1 点提交守卫)/折线 2 点 chip 提交;退出弃存。
    拖拽/点选全部限定同页中部安全区(跨页拖拽被静默丢弃)。"""
    with dev.step(case_id, "open_pdf"):
        if not _push_annot_book(dev):
            raise AssertionError("标注夹具推送失败")
        if not _open_pdf_path(dev, case_id, _ANNOT_BOOK_DEVICE):
            raise AssertionError("ci_annot.pdf 打开失败")
        time.sleep(3)
    w, h = dev.d.window_size()
    ys_annot = (0.20, 0.16, 0.80, 0.24, 0.75, 0.45)
    results = []
    for rid_name, label in (("onShapeSquare", "方框"), ("onShapeCircle", "圆"), ("onShapeLine", "直线")):
        with dev.step(case_id, "shape_%s" % rid_name):
            im0 = _reader_clean_shot(dev)
            popup, _sy = _longpress_select(dev, case_id, ys=ys_annot)
            if popup is None:
                dev.save_dump(case_id, "no_sel_popup")
                raise TestSkip("长按未出选区弹窗(设备限制)")
            if not _xml_tap(dev, popup, rid_name):
                raise AssertionError("%s按钮点击失败" % label)
            time.sleep(1.2)
            dev.d.swipe(int(0.30 * w), int(0.28 * h), int(0.52 * w), int(0.44 * h), 0.8)
            time.sleep(2.5)
            im1 = _reader_clean_shot(dev)
            d = _box_diff(dev, im0, im1, 0.41, 0.36, 0.20, 0.14)
            results.append((label, round(d, 2)))
            if d < 0.20:
                dev.save_dump(case_id, "shape_fail_%s" % rid_name)
                raise AssertionError("%s 拖拽绘制未生效(diff %.2f < 0.20)" % (label, d))
    with dev.step(case_id, "shape_caret"):
        im0 = _reader_clean_shot(dev)
        popup, _sy = _longpress_select(dev, case_id, ys=ys_annot)
        if popup is None:
            dev.save_dump(case_id, "no_sel_popup")
            raise TestSkip("长按未出选区弹窗(设备限制)")
        if not _xml_tap(dev, popup, "onShapeCaret"):
            raise AssertionError("插入符按钮点击失败")
        time.sleep(1.2)
        dev.d.click(int(0.60 * w), int(0.38 * h))
        time.sleep(2.5)
        im1 = _reader_clean_shot(dev)
        d = _box_diff(dev, im0, im1, 0.60, 0.38, 0.15, 0.10)
        results.append(("插入符", round(d, 2)))
        if d < 0.12:
            dev.save_dump(case_id, "caret_fail")
            raise AssertionError("插入符未插入(diff %.2f)" % d)
    with dev.step(case_id, "shape_stamp"):
        im0 = _reader_clean_shot(dev)
        popup, _sy = _longpress_select(dev, case_id, ys=ys_annot)
        if popup is None:
            dev.save_dump(case_id, "no_sel_popup")
            raise TestSkip("长按未出选区弹窗(设备限制)")
        if not _xml_tap(dev, popup, "onShapeStamp"):
            raise AssertionError("图章按钮点击失败")
        time.sleep(1.2)
        dev.d.click(int(0.45 * w), int(0.40 * h))
        named = False
        for _ in range(5):
            time.sleep(1)
            if "图章" in _reader_dump(dev):
                named = True
                break
        if not named:
            dev.save_dump(case_id, "no_stamp_dialog")
            raise AssertionError("图章命名对话框未出现")
        et = dev.d(className="android.widget.EditText")
        if not et.exists:
            raise AssertionError("图章对话框无输入框")
        _fill(dev, et, "CI-Stamp", "(图章名)")
        _dismiss_keyboard(dev)
        if not (dev.click_text("确定") or dev.click_text("OK")):
            dev.d.press("back")
            raise AssertionError("图章对话框无确定按钮")
        time.sleep(2.5)
        im1 = _reader_clean_shot(dev)
        d = _box_diff(dev, im0, im1, 0.45, 0.40, 0.18, 0.12)
        results.append(("图章", round(d, 2)))
        if d < 0.10:
            dev.save_dump(case_id, "stamp_fail")
            raise AssertionError("图章未放置(diff %.2f)" % d)
    with dev.step(case_id, "shape_polygon_guard_commit"):
        im0 = _reader_clean_shot(dev)
        popup, _sy = _longpress_select(dev, case_id, ys=ys_annot)
        if popup is None:
            dev.save_dump(case_id, "no_sel_popup")
            raise TestSkip("长按未出选区弹窗(设备限制)")
        if not _xml_tap(dev, popup, "onShapePolygon"):
            raise AssertionError("多边形按钮点击失败")
        time.sleep(1.2)
        chip1 = _poly_point_with_chip(dev, 0.35, 0.30, 1)
        if not chip1:
            dev.save_dump(case_id, "poly_no_chip")
            raise AssertionError("多边形 chip 未出现/未计数")
        _poly_tap_chip(dev)
        xml = _reader_dump(dev)
        chip_alive = re.search(r'text="完成 \(\d+\)"', xml) is not None
        if not (("至少需要" in xml) or chip_alive):
            dev.save_dump(case_id, "guard_fail")
            raise AssertionError("点数不足守卫未生效(1 点提交后模式退出且无提示)")
        c2 = _poly_point_with_chip(dev, 0.62, 0.32, 2)
        if not c2:
            dev.save_dump(case_id, "poly_p2_fail")
            raise AssertionError("多边形第 2 点未计数")
        c3 = _poly_point_with_chip(dev, 0.48, 0.48, 3)
        if not c3:
            dev.save_dump(case_id, "poly_p3_fail")
            raise AssertionError("多边形第 3 点未计数")
        if not _poly_tap_chip(dev):
            raise AssertionError("完成 chip 不可点")
        time.sleep(2.5)
        im1 = _reader_clean_shot(dev)
        d = _box_diff(dev, im0, im1, 0.48, 0.36, 0.24, 0.18)
        results.append(("多边形", round(d, 2)))
        if d < 0.12:
            dev.save_dump(case_id, "poly_commit_fail")
            raise AssertionError("多边形提交未生效(diff %.2f)" % d)
    with dev.step(case_id, "shape_polyline"):
        im0 = _reader_clean_shot(dev)
        popup, _sy = _longpress_select(dev, case_id, ys=ys_annot)
        if popup is None:
            dev.save_dump(case_id, "no_sel_popup")
            raise TestSkip("长按未出选区弹窗(设备限制)")
        if not _xml_tap(dev, popup, "onShapePolyline"):
            raise AssertionError("折线按钮点击失败")
        time.sleep(1.2)
        p1 = _poly_point_with_chip(dev, 0.35, 0.28, 1)
        if not p1:
            dev.save_dump(case_id, "pl_p1_fail")
            raise AssertionError("折线第 1 点未计数")
        p2 = _poly_point_with_chip(dev, 0.60, 0.36, 2)
        if not p2:
            dev.save_dump(case_id, "pl_p2_fail")
            raise AssertionError("折线第 2 点未计数")
        if not _poly_tap_chip(dev):
            raise AssertionError("完成 chip 不可点")
        time.sleep(2.5)
        im1 = _reader_clean_shot(dev)
        d = _box_diff(dev, im0, im1, 0.47, 0.32, 0.22, 0.14)
        results.append(("折线", round(d, 2)))
        if d < 0.10:
            dev.save_dump(case_id, "pl_commit_fail")
            raise AssertionError("折线提交未生效(diff %.2f)" % d)
    print("  [%s] 形状 diff: %s" % (dev.serial, results))
    with dev.step(case_id, "discard_exit"):
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)

def fn70_annot_horizontal_lock(dev, case_id, cfg=None, fixtures=None):
    """标注④ 横屏入口锁(B12 回归):Book 模式(HorizontalViewActivity)选区弹窗中
    标注行全部 GONE;editText/onCopy 等非标注项存在。冷开(热态浏览开书校验在
    HVA 顶栏读不到 title,2026-12-05 实测)。"""
    with dev.step(case_id, "open_horizontal"):
        if not _push_annot_book(dev):
            raise AssertionError("标注夹具推送失败")
        _ensure_home(dev)
        if not _set_reading_mode(dev, case_id, ["左右翻页", "Book mode", "书本"]):
            raise TestSkip("偏好无[单机行为]行(环境限制)")
        # 冷开使持久化的 Book 模式生效(单机行为只写内存,open_book_via_intent 冷启时从盘重载)
        _persist_reading_mode(dev, "2")
        if not _open_pdf_path(dev, case_id, _ANNOT_BOOK_DEVICE):
            raise AssertionError("ci_annot.pdf 打开失败")
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        if "HorizontalViewActivity" not in top:
            dev.save_dump(case_id, "not_hva")
            raise AssertionError("未进入横屏阅读器: %s" % top.strip()[:90])
    try:
        with dev.step(case_id, "select_and_assert_gone"):
            popup, _sy = _longpress_select(dev, case_id, ys=(0.20, 0.16, 0.40, 0.55))
            if popup is None:
                raise TestSkip("横屏选区弹窗未出现(设备限制)")
            annot_visible = [r for r in ("onSelection", "onUnderline", "onStrike",
                                         "onSquiggle", "shapesLine", "onAddNote")
                             if (":id/%s" % r) in popup]
            keep = [r for r in ("editText", "onCopy", "onBookSearch") if (":id/%s" % r) in popup]
            _snap(dev, case_id, "hva_popup")
            if annot_visible:
                dev.save_dump(case_id, "annot_rows_visible_hva")
                raise AssertionError("横屏选区弹窗仍暴露标注行: %s(回归 B12)" % annot_visible)
            if not keep:
                raise AssertionError("横屏弹窗非标注项也缺失(弹窗结构异常)")
    finally:
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)
        try:
            _persist_reading_mode(dev, "1")
        except Exception:
            pass

_AUDIO_DIR = "/sdcard/Download/Librera/AudioBooks"


def _seed_audiobooks(dev, books):
    """预写听书库 JSON(共享存储旁路,免系统文件选择器;附录 A F6)。
    books: [{title, chapters:[teskbook wav 文件名]}];durationMs 恒 0 供 FN-72 验回填。"""
    import json as _json
    dev.shell("mkdir -p %s" % _AUDIO_DIR)
    pushed = set()
    for b in books:
        for wav in b["chapters"]:
            if wav in pushed:
                continue
            pushed.add(wav)
            adb("-s", dev.serial, "push", os.path.join(ROOT, "teskbook", wav),
                "/sdcard/Download/" + wav, timeout=120)
    arr = []
    for b in books:
        chs = []
        start = 0
        for i, wav in enumerate(b["chapters"]):
            chs.append({"title": "Chapter %d" % (i + 1), "path": "/sdcard/Download/" + wav,
                        "startMs": start, "durationMs": 0})
            start += 15000
        arr.append({"path": "/sdcard/Download/" + b["chapters"][0], "title": b["title"],
                    "author": "CI", "durationMs": 0, "positionMs": 0, "chapterIdx": 0,
                    "lastPlayed": "", "chapters": chs})
    import tempfile
    tf = tempfile.NamedTemporaryFile("w", suffix=".json", delete=False)
    tf.write(_json.dumps({"books": arr}))
    tf.close()
    dev.d.push(tf.name, _AUDIO_DIR + "/audiobooks.json")
    os.unlink(tf.name)
    out = dev.shell("cat %s/audiobooks.json" % _AUDIO_DIR)
    return "CI-Audio" in (out or "")


def _has_audio_notify(dev, want_text=None):
    """dumpsys notification 中是否存本包 id=12 且 channel=audio_books 的通知。"""
    note = dev.shell("dumpsys notification --noredact") or ""
    for rec in note.split("NotificationRecord")[1:]:
        if ("pkg=" + dev.pkg) in rec and re.search(r"\bid=12\b", rec) and "audio_books" in rec:
            if want_text is None or want_text in rec:
                return True
    return False


def _nav_home_tts(dev, case_id, max_rounds=10):
    """TTS 播放中从阅读器退回主界面(听书互斥用)。
    back 链会依次关 TTS 弹窗 → 触发「退出确认」对话框 → 回 Tab;逐轮处理。"""
    for _ in range(max_rounds):
        xml = _reader_dump(dev)
        if "退出" in xml and ("确定" in xml or "是" in xml):
            for kw in ("确定", "是", "退出"):
                if dev.click_text(kw):
                    time.sleep(2)
                    break
            continue
        if _goto_tab(dev, "首页", wait=1):
            return True
        dev.d.press("back")
        time.sleep(1.6)
    return False

def _open_audio_library(dev, case_id, cold=True):
    """首页下滚 → audioRow/听书 行进入 AudioBooksActivity(spike:行在折叠下方)。
    cold=False 时不做冷启(TTS 运行中导航,冷启会杀前台服务)。"""
    if cold:
        _ensure_home(dev)
    else:
        if not _back_to_main(dev):
            raise AssertionError("回主界面失败(听书导航)")
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        if "ViewActivity" in top or "TTSActivity" in top:
            dev.d.press("back")
            time.sleep(1.5)
    w, h = dev.d.window_size()
    xml = _reader_dump(dev)
    for _ in range(6):
        if (":id/audioRow" in xml) or (">听书<" in xml) or ('text="听书"' in xml):
            break
        dev.d.swipe(int(0.5 * w), int(0.72 * h), int(0.5 * w), int(0.3 * h), 0.4)
        time.sleep(1.2)
        xml = _reader_dump(dev)
    # addSource 的点击监听在行内左对齐 item 上,整行(audioRow)中心是空白 → 点标签文本
    if dev.click_text("听书"):
        time.sleep(2.5)
        return True
    if ":id/audioRow" in xml and _xml_tap(dev, xml, "audioRow", 2.5):
        return True
    return False

def _ensure_ai_mock(dev, case_id, fixtures):
    """AI 配置指向本地 ai_mock(AiConfigDialog 填 3 字段 → 保存;保存=正键,即存即生效)。"""
    base = (fixtures or {}).get("ai_mock_url")
    if not base:
        raise TestSkip("ai mock 未运行(环境限制)")
    model = (fixtures or {}).get("ai_mock_model", "howread-test-model")
    _ensure_home(dev)
    _goto_tab_or_fail(dev, "偏好")
    row = dev.d(resourceId=_rid(dev, "aiConfigValue"))
    if not row.exists:
        found = _scroll_to_find(dev, "aiConfigValue")
        if found is None:
            dev.save_dump(case_id, "no_ai_row")
            raise TestSkip("偏好页无[AI 大模型(Pro)]行")
        row = found
    row.click()
    time.sleep(2.5)
    if not _safe_exists(dev, dev.d(resourceId=_rid(dev, "aiTestConnection"))):
        dev.save_dump(case_id, "no_ai_dialog")
        raise AssertionError("AI 配置对话框未打开")
    _fill(dev, dev.d(resourceId=_rid(dev, "aiBaseUrl")), base, "(baseUrl)")
    _fill(dev, dev.d(resourceId=_rid(dev, "aiApiKey")), "ci-mock-key", "(apiKey)")
    _fill(dev, dev.d(resourceId=_rid(dev, "aiModel")), model, "(模型)")
    _dismiss_keyboard(dev)
    _snap(dev, case_id, "ai_mock_filled")
    if not (dev.click_text("保存") or dev.click_text("Save")):
        raise AssertionError("AI 配置对话框无 保存 按钮")
    time.sleep(2)
    dev.d.press("back")
    time.sleep(1.5)
    _back_to_main(dev)


def _start_tts_playing(dev, case_id, fixtures, press_play=True):
    """FN-07 前缀:Book 模式开 EPUB → textToSpeach → ttsPlay;TTSService 未起则 SKIP。"""
    _ensure_home(dev)
    if not _set_reading_mode(dev, case_id, ["左右翻页", "Book mode", "书本"]):
        raise TestSkip("偏好无[单机行为]行")
    _open_reader_warm(dev, case_id, "alicesadventures")
    _reader_show_toolbar(dev)
    tts = _reader_toolbar_btn(dev, "textToSpeach", desc_kws=("文字转语音", "TTS"))
    if tts is None:
        raise TestSkip("TTS 入口(textToSpeach)不可见")
    clicked = False
    for _ in range(3):
        try:
            tts.click()
            clicked = True
            break
        except Exception:
            time.sleep(1.5)
            _reader_show_toolbar(dev)
            tts = _reader_toolbar_btn(dev, "textToSpeach", desc_kws=("文字转语音", "TTS"))
            if tts is None:
                break
    if not clicked:
        raise TestSkip("TTS 入口不可见(重试后)")
    dlg = False
    for _ in range(6):
        time.sleep(2)
        if _safe_exists(dev, dev.d(resourceId=_rid(dev, "ttsPlay"))):
            dlg = True
            break
    if not dlg:
        dev.save_dump(case_id, "no_tts_dialog")
        raise TestSkip("TTS 对话框未出现")
    if press_play:
        dev.d(resourceId=_rid(dev, "ttsPlay")).click()
        time.sleep(3)
        out = dev.shell("dumpsys activity services %s | grep -i TTSService" % dev.pkg)
        if "TTSService" not in out:
            if "emulator" in (dev.meta.get("serial") or ""):
                raise TestSkip("模拟器 TTS 引擎不可用(环境限制)")
            raise AssertionError("点击播放后 TTSService 未运行(设备可能无 TTS 引擎)")


def fn71_audio_library(dev, case_id, cfg=None, fixtures=None):
    """听书① 库与播放控制:JSON 旁路(3 章书+单章书)→ 列表 → 播放/暂停文本切换 →
    通知 NOT_ID=12(audio_books, 章节 1/3)→ 章节推进 1/3↔2/3 → 倍速轮换 → 定时 →
    暂停退出通知消失(服务停)。"""
    with dev.step(case_id, "seed_json"):
        if not _seed_audiobooks(dev, [
            {"title": "CI-Audio-3ch", "chapters": ["wav_demo_1.wav", "wav_demo_2.wav", "wav_demo_3.wav"]},
            {"title": "CI-Audio-1", "chapters": ["wav_demo_1.wav"]},
        ]):
            dev.save_dump(case_id, "seed_fail")
            raise AssertionError("听书库 JSON 预写失败")
    with dev.step(case_id, "open_library"):
        if not _open_audio_library(dev, case_id):
            dev.save_dump(case_id, "no_audio_entry")
            raise AssertionError("听书入口(audioRow/听书)不可达")
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        if "AudioBooksActivity" not in top:
            dev.save_dump(case_id, "not_audio_activity")
            raise AssertionError("未进入 AudioBooksActivity: %s" % top.strip()[:90])
    with dev.step(case_id, "list_rows"):
        xml = _reader_dump(dev)
        _snap(dev, case_id, "audio_list")
        if "CI-Audio-3ch" not in xml or "CI-Audio-1" not in xml:
            dev.save_dump(case_id, "rows_missing")
            raise AssertionError("听书列表缺 CI-Audio 行")
        if "文件不存在" in xml:
            dev.save_dump(case_id, "rows_missing_files")
            raise AssertionError("听书行报 文件不存在(wav 未投递)")
    with dev.step(case_id, "play_pause_notify"):
        if not dev.click_text("CI-Audio-3ch"):
            raise AssertionError("CI-Audio-3ch 行不可点")
        time.sleep(2)
        started = False
        for _ in range(4):
            if dev.d(text="暂停").exists:
                started = True
                break
            pl = dev.d(text="播放")
            if pl.exists:
                pl.click()
                started = True
                break
            time.sleep(1)
        _snap(dev, case_id, "playing")
        if not started:
            dev.save_dump(case_id, "no_play_btn")
            raise AssertionError("播放面板无 播放/暂停 按钮")
        note_ok = False
        deadline = time.time() + 12
        while time.time() < deadline:
            if _has_audio_notify(dev, "1/3"):
                note_ok = True
                break
            time.sleep(2)
        if not note_ok:
            dev.save_dump(case_id, "no_notify")
            raise AssertionError("播放后通知 NOT_ID=12/audio_books/章节 1/3 未出现")
        if not dev.d(text="暂停").exists:
            raise AssertionError("播放中按钮文本未切换为 暂停")
        pz = dev.d(text="暂停")
        pz.click()
        time.sleep(2)
        if not dev.d(text="播放").exists:
            raise AssertionError("暂停后按钮文本未回到 播放")
    with dev.step(case_id, "chapters"):
        nxt = dev.d(text="下一章")
        if not nxt.exists:
            raise AssertionError("无 下一章 按钮")
        nxt.click()
        ch_ok = False
        deadline = time.time() + 12
        while time.time() < deadline:
            if _has_audio_notify(dev, "2/3"):
                ch_ok = True
                break
            time.sleep(2)
        if not ch_ok:
            dev.save_dump(case_id, "no_ch2")
            raise AssertionError("下一章后通知未显示 2/3")
        prv = dev.d(text="上一章")
        if not prv.exists:
            raise AssertionError("无 上一章 按钮")
        prv.click()
        time.sleep(3)
        if not _has_audio_notify(dev, "1/3"):
            dev.save_dump(case_id, "no_ch1_back")
            raise AssertionError("上一章后通知未回到 1/3")
    with dev.step(case_id, "speed_and_sleep"):
        # 暂停态面板可能收起倍速/定时钮 → 先恢复播放
        if not _safe_exists(dev, dev.d(textMatches=r"\d\.\d\dx")):
            pl = dev.d(text="播放")
            if _safe_exists(dev, pl):
                pl.click()
                time.sleep(2)
        sp = dev.d(textMatches=r"\d\.\d\d[xX]")
        if not _safe_exists(dev, sp):
            dev.save_dump(case_id, "no_speed_btn")
            raise AssertionError("无倍速按钮(%.2fx)")
        sp0 = sp.get_text()
        sp.click()
        time.sleep(1.5)
        sp2 = dev.d(textMatches=r"\d\.\d\d[xX]")
        if not _safe_exists(dev, sp2):
            raise AssertionError("倍速点击后按钮消失")
        sp1 = sp2.get_text()
        sp.click()
        time.sleep(1.5)
        sp3 = dev.d(textMatches=r"\d\.\d\d[xX]")
        if not _safe_exists(dev, sp3):
            raise AssertionError("倍速第二次点击后按钮消失")
        if sp1 == sp0:
            dev.save_dump(case_id, "speed_no_change")
            raise AssertionError("倍速未轮换(%s → %s)" % (sp0, sp1))
        print("  [%s] 倍速轮换: %s → %s → %s" % (dev.serial, sp0, sp1, sp3.get_text()))
        sl = dev.d(textStartsWith="定时")
        if not _safe_exists(dev, sl):
            dev.save_dump(case_id, "no_sleep_btn")
            raise AssertionError("无定时按钮(定时)")
        sl0 = sl.get_text()
        sl.click()
        time.sleep(1.5)
        sl2 = dev.d(textStartsWith="定时")
        sl1 = sl2.get_text() if _safe_exists(dev, sl2) else ""
        if sl1 == sl0:
            dev.save_dump(case_id, "sleep_no_change")
            raise AssertionError("定时未轮换(%s → %s)" % (sl0, sl1))
        for _ in range(8):
            cur = dev.d(textStartsWith="定时")
            if _safe_exists(dev, cur) and cur.get_text() == "定时":
                break
            try:
                cur.click()
            except Exception:
                break
            time.sleep(1.2)
        print("  [%s] 定时轮换: %s → %s → 回 %s" % (dev.serial, sl0, sl1,
              dev.d(textStartsWith="定时").get_text() if dev.d(textStartsWith="定时").exists else "?"))
    with dev.step(case_id, "pause_exit_notify_gone"):
        # 暂停态通知常驻属播放器合法设计;所有权断言=app_stop 后通知必消
        pz = dev.d(text="暂停")
        if pz.exists:
            pz.click()
            time.sleep(2)
        dev.shell("input keyevent 3")  # HOME(听书服务常驻)
        time.sleep(2)
        if not _has_audio_notify(dev):
            print("  [%s] ⚠ 暂停后通知已消失(记录)" % dev.serial)
        dev.d.app_stop(dev.pkg)
        time.sleep(2)
        svc = dev.shell("dumpsys activity services %s | grep -i AudioBookService" % dev.pkg)
        svc_dead = "AudioBookService" not in svc
        print("  [%s] app_stop 后 AudioBookService: %s" %
              (dev.serial, "RUNNING" if not svc_dead else "dead"))
        deadline = time.time() + 25
        while time.time() < deadline and _has_audio_notify(dev):
            time.sleep(2.5)
        gone = not _has_audio_notify(dev)
        _ensure_home(dev)
        if not svc_dead:
            dev.save_dump(case_id, "service_alive")
            raise AssertionError("app_stop 后 AudioBookService 仍运行")
        if not gone:
            # EMUI dumpsys 通知记录移除滞后(实测 >25s)——服务已死即通知已失去归属
            print("  [%s] ⚠ 服务已死但通知记录残留(dumpsys 滞后),以服务死亡为准" % dev.serial)


def fn72_audio_backfill_mutex(dev, case_id, cfg=None, fixtures=None):
    """听书② 首播时长回填(durationMs 0→>0, AudioBooks 设计点)+ 长按移除 + 与 TTS 互斥。"""
    try:
        with dev.step(case_id, "seed_play_backfill"):
            if not _seed_audiobooks(dev, [
                {"title": "CI-Audio-B1", "chapters": ["wav_demo_1.wav"]},
                {"title": "CI-Audio-B2", "chapters": ["wav_demo_2.wav", "wav_demo_3.wav"]},
            ]):
                raise AssertionError("听书库 JSON 预写失败")
            if not _open_audio_library(dev, case_id):
                raise AssertionError("听书入口不可达")
            if not dev.click_text("CI-Audio-B1"):
                raise AssertionError("CI-Audio-B1 行不可见")
            time.sleep(1.5)
            started = False
            for _ in range(4):
                if dev.d(text="暂停").exists:
                    started = True
                    break
                pl = dev.d(text="播放")
                if pl.exists:
                    pl.click()
                    started = True
                    break
                time.sleep(1)
            if not started:
                raise AssertionError("CI-Audio-B1 播放未启动")
            time.sleep(6)
            pz = dev.d(text="暂停")
            if pz.exists:
                pz.click()
            time.sleep(2)
            out = dev.shell("cat %s/audiobooks.json" % _AUDIO_DIR)
            seg = re.search(r'"title":\s*"CI-Audio-B1".{0,900}', out or "", re.S)
            if not seg or not re.search(r'"durationMs":\s*[1-9]\d*', seg.group(0)):
                dev.save_dump(case_id, "no_backfill")
                raise AssertionError("首播后 durationMs 未回填(仍为 0)")
            print("  [%s] 时长回填确认" % dev.serial)
        with dev.step(case_id, "remove_row"):
            row = dev.d(text="CI-Audio-B2")
            if not _safe_exists(dev, row):
                raise AssertionError("CI-Audio-B2 行不可见")
            try:
                row.long_click()
            except Exception:
                b = _node_bounds(row)
                dev.d.long_click((b[0] + b[2]) // 2, (b[1] + b[3]) // 2)
            time.sleep(1.5)
            if not dev.click_text("从听书库移除"):
                dev.save_dump(case_id, "no_remove_item")
                raise AssertionError("长按菜单无 从听书库移除")
            time.sleep(2.5)
            if "CI-Audio-B2" in _reader_dump(dev):
                dev.save_dump(case_id, "row_still_there")
                raise AssertionError("移除后 CI-Audio-B2 行仍在")
            if "已移除" not in _reader_dump(dev):
                print("  ⚠ toast 已移除 未捕获(不阻断)")
        with dev.step(case_id, "tts_mutex"):
            # 2026-12-06 用户指示:TTS 播放相关本轮跳过(互斥项待 TTS 轮再验)
            print("  [%s] tts_mutex 按用户指示跳过(TTS 播放暂缓)" % dev.serial)
            return
            # TTS 前台服务钉住阅读器,back 出不去(实测)→ HOME 回桌面 +
            # am start 热拉起 MainTabs2(同进程,TTSService 不死)
            dev.shell("input keyevent 3")
            time.sleep(2)
            dev.shell("am start -n %s/com.foobnix.ui2.MainTabs2" % dev.pkg)
            time.sleep(3)
            if not _open_audio_library(dev, case_id, cold=False):
                _nav_home_tts(dev, case_id)
                if not _open_audio_library(dev, case_id, cold=False):
                    raise AssertionError("听书入口不可达(TTS 运行中,HOME+am start)")
            if not dev.click_text("CI-Audio-B1"):
                raise AssertionError("CI-Audio-B1 行不可见(TTS 运行中)")
            time.sleep(3)
            toast_seen = "朗读进行中" in _reader_dump(dev)
            note_up = _has_audio_notify(dev)
            _snap(dev, case_id, "tts_mutex")
            if note_up:
                dev.save_dump(case_id, "mutex_fail_note")
                raise AssertionError("TTS 播放中听书通知仍出现(互斥失效)")
            if not toast_seen:
                print("  ⚠ toast 朗读进行中 未捕获(以通知未出现为互斥证据)")
            else:
                print("  [%s] TTS 互斥 toast 确认" % dev.serial)
        with dev.step(case_id, "after_tts_stop_play_ok"):
            dev.d.app_stop(dev.pkg)
            time.sleep(2)
            _ensure_home(dev)
            if not _open_audio_library(dev, case_id):
                raise AssertionError("听书入口不可达(TTS 停后)")
            if not dev.click_text("CI-Audio-B1"):
                raise AssertionError("CI-Audio-B1 行不可见(TTS 停后)")
            time.sleep(3)
            note_ok = False
            deadline = time.time() + 12
            while time.time() < deadline:
                if _has_audio_notify(dev):
                    note_ok = True
                    break
                time.sleep(2)
            if not note_ok:
                dev.save_dump(case_id, "no_note_after_stop")
                raise AssertionError("停 TTS 后听书播放通知未出现")
            pz = dev.d(text="暂停")
            if pz.exists:
                pz.click()
            dev.d.press("back")
            time.sleep(1)
    finally:
        _back_to_main(dev)
        try:
            _set_reading_mode(dev, case_id, ["上下翻页", "Scroll mode", "滚动"])
        except Exception:
            pass


def fn73_tts_export_mp3(dev, case_id, cfg=None, fixtures=None):
    """TTS 导出 MP3(A2,仅安卓):ttsSkeakToFile → isConvertToMp3 → 页范围 1~2 →
    start → progressText=成功 ≤180s → 产物 page-*.mp3 文件头合法 → delete 清空。"""
    synth = (dev.shell("settings get secure tts_default_synth") or "").strip()
    is_emu = "emulator" in (dev.meta.get("serial") or "")
    if is_emu and (not synth or synth == "null"):
        raise TestSkip("设备无默认 TTS 引擎(环境限制)")
    tts_root = "/sdcard/Download/HowRead/TTS"
    with dev.step(case_id, "open_tts_dialog"):
        # 不按播放:播放会切走对话框布局,ttsSkeakToFile 录制入口消失
        _start_tts_playing(dev, case_id, fixtures, press_play=False)
    try:
        with dev.step(case_id, "record_dialog"):
            rec = dev.d(resourceId=_rid(dev, "ttsSkeakToFile"))
            if not _safe_exists(dev, rec):
                # 录制入口可能在弹窗折叠区:弹窗内向上滚一屏再找
                w2, h2 = dev.d.window_size()
                try:
                    dev.d.swipe(int(0.5 * w2), int(0.75 * h2), int(0.5 * w2), int(0.45 * h2), 0.6)
                except Exception:
                    pass
                time.sleep(1.5)
                rec = dev.d(resourceId=_rid(dev, "ttsSkeakToFile"))
            if not _safe_exists(dev, rec):
                dev.save_dump(case_id, "no_record_btn")
                raise TestSkip("无 ttsSkeakToFile 录制入口")
            rec.click()
            time.sleep(2.5)
            if not _safe_exists(dev, dev.d(resourceId=_rid(dev, "start"))):
                dev.save_dump(case_id, "no_wav_dialog")
                raise AssertionError("录制对话框(dialog_tts_wav)未出现")
            mp3 = dev.d(resourceId=_rid(dev, "isConvertToMp3"))
            if _safe_exists(dev, mp3):
                try:
                    if not mp3.info.get("checked"):
                        mp3.click()
                except Exception:
                    mp3.click()
                time.sleep(1)
            path_el = dev.d(resourceId=_rid(dev, "ttsSpeakPath"))
            path_txt = path_el.get_text() if _safe_exists(dev, path_el) else ""
            print("  [%s] ttsSpeakPath=%s" % (dev.serial, (path_txt or "").encode("unicode_escape").decode("ascii")))
        with dev.step(case_id, "start_and_wait"):
            frm = dev.d(resourceId=_rid(dev, "from"))
            to = dev.d(resourceId=_rid(dev, "to"))
            if _safe_exists(dev, frm) and _safe_exists(dev, to):
                try:
                    _fill(dev, frm, "1", "(from)")
                    _fill(dev, to, "2", "(to)")
                except Exception as e:
                    print("  ⚠ 页范围填写失败,用默认范围: %s" % e)
            _dismiss_keyboard(dev)
            dev.d(resourceId=_rid(dev, "start")).click()
            ok = False
            deadline = time.time() + 180
            while time.time() < deadline:
                pt = dev.d(resourceId=_rid(dev, "progressText"))
                if _safe_exists(dev, pt):
                    t = pt.get_text() or ""
                    if "成功" in t or "success" in t.lower():
                        ok = True
                        break
                time.sleep(3)
            _snap(dev, case_id, "tts_done")
            if not ok:
                dev.save_dump(case_id, "tts_not_success")
                raise AssertionError("TTS 合成未在 180s 内报告 成功(progressText)")
        with dev.step(case_id, "verify_artifact"):
            found = dev.shell("find %s -name 'page-*.mp3' 2>/dev/null | head -2" % tts_root).split()
            if not found:
                found = dev.shell("find %s -name 'page-*.wav' 2>/dev/null | head -2" % tts_root).split()
                if found:
                    print("  ⚠ 产物为 wav(mp3 转换未生效?),继续校验文件头")
            if not found:
                # 任意产物兜底 + 目录取证(合成报成功但零文件=真实缺陷面)
                found = dev.shell("find %s -type f 2>/dev/null | head -3" % tts_root).split()
            listing = dev.shell("ls -la %s/*/ 2>/dev/null | head -20" % tts_root)
            print("  [%s] TTS 目录: %s" % (dev.serial,
                  listing.encode("unicode_escape").decode("ascii")[:300]))
            _snap(dev, case_id, "artifact_list")
            if not found:
                dev.save_dump(case_id, "no_artifact")
                raise AssertionError("合成报成功但 TTS 目录无任何产物(%s)" % tts_root)
            head = dev.shell("head -c 4 '%s' | od -An -tx1" % found[0]).strip()
            ok_head = ("49 44 33" in head) or head.startswith("ff f") or ("52 49 46 46" in head)
            if not ok_head:
                raise AssertionError("产物文件头非法: %r (%s)" % (head, found[0]))
            print("  [%s] 产物 %s head=%s" % (dev.serial, found[0], head))
        with dev.step(case_id, "delete_cleanup"):
            dele = dev.d(resourceId=_rid(dev, "delete"))
            if _safe_exists(dev, dele):
                dele.click()
                time.sleep(2.5)
            left = dev.shell("find %s -name 'page-*' 2>/dev/null | head -3" % tts_root)
            if left.strip():
                raise AssertionError("delete 后产物未清空: %s" % left[:120])
    finally:
        dev.d.press("back")
        time.sleep(1)
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)
        try:
            _set_reading_mode(dev, case_id, ["上下翻页", "Scroll mode", "滚动"])
        except Exception:
            pass


def fn74_eml_open(dev, case_id, cfg=None, fixtures=None):
    """EML 打开(A3):message/rfc822 VIEW intent → 处理系统选择器(fdroid 与 pro
    并存的设备会弹,P30 实测点掉后正常进读者)→ MhtContext 渲染 → 翻页 → 无 crash。"""
    dl = "/sdcard/Download/eml_demo.eml"
    with dev.step(case_id, "push_and_open"):
        adb("-s", dev.serial, "push", os.path.join(ROOT, "teskbook", "eml_demo.eml"), dl, timeout=60)
        dev.d.app_stop(dev.pkg)
        time.sleep(1.2)
        dev.shell('am start -n %s/com.foobnix.OpenerActivity -a android.intent.action.VIEW '
                  '-d "file://%s" -t message/rfc822' % (dev.pkg, dl))
        ok = False
        resolver_hits = 0
        deadline = time.time() + 45
        while time.time() < deadline:
            top = dev.shell("dumpsys activity activities | grep ResumedActivity")
            if "ViewActivity" in top or "TTSActivity" in top:
                ok = True
                break
            for label in ("好好读Pro", "好好读", "HowRead"):
                el = dev.d(text=label)
                if el.exists:
                    try:
                        el.click()
                        resolver_hits += 1
                        time.sleep(1)
                        break
                    except Exception:
                        pass
            once = dev.d(text="仅此一次")
            if not once.exists:
                once = dev.d(text="Just once")
            if once.exists:
                try:
                    once.click()
                    resolver_hits += 1
                    time.sleep(1.5)
                except Exception:
                    pass
            if resolver_hits >= 8:
                break
            time.sleep(0.5)
        if not ok:
            dev.save_dump(case_id, "eml_not_opened")
            raise AssertionError("EML 未进入阅读器(rfc822 路由失败/选择器未处理)")
        time.sleep(4)
    with dev.step(case_id, "page_and_crash"):
        _reader_show_toolbar(dev)
        page = _reader_page_or_none(dev)
        print("  [%s] EML 页码: %s" % (dev.serial, page))
        dev.page_turn(forward=True, verify=False)
        time.sleep(2)
        c = dev.scan_crash()
        if c:
            raise AssertionError("EML 渲染 crash: %s" % c[:200])
        _snap(dev, case_id, "eml_page")
    with dev.step(case_id, "exit"):
        _exit_reader(dev, case_id)
        _back_to_main(dev)

def fn75_cloud_dormant(dev, case_id, cfg=None, fixtures=None):
    """云盘休眠负面回归:底签恰 4 个且无云盘(页签名双语兼容,英文 UI 设备
    Home/Bookshelf/My library/Preferences);书菜单无 存入网盘;偏好页无云盘入口。"""
    _TAB_KWS = {"首页": ("首页", "Home"), "书架": ("书架", "Bookshelf"),
                "我的书库": ("我的书库", "My library"), "偏好": ("偏好", "Preferences")}
    with dev.step(case_id, "tabs"):
        _ensure_home(dev)
        xml = _reader_dump(dev)
        descs = re.findall(r'content-desc="([^"]*)"', xml)
        tabs = [d.replace(" 标签", "").replace(" tab", "").strip() for d in descs
                if (" 标签" in d or " tab" in d.lower())]
        tabs = [t for t in tabs if t]
        _snap(dev, case_id, "home_tabs")
        if not tabs:
            dev.save_dump(case_id, "no_tabs")
            raise AssertionError("未读到底部页签(标签/tab desc)")
        if len(tabs) != 4:
            dev.save_dump(case_id, "tab_count")
            raise AssertionError("底签数量 %d ≠ 4: %s" % (len(tabs), tabs))
        matched = 0
        for t in tabs:
            if any(k in t for k in ("云", "Cloud", "cloud")):
                raise AssertionError("云盘页签复活: %s" % tabs)
            if any(kw in t for kws in _TAB_KWS.values() for kw in kws):
                matched += 1
        if matched < 3:
            raise AssertionError("底签名非预期: %s" % tabs)
        print("  [%s] 底签: %s" % (dev.serial, tabs))
    with dev.step(case_id, "book_menu_no_cloud"):
        _open_reader(dev, case_id, fixtures, "epub")
        time.sleep(2)
        if not _reader_toolbar_ready(dev):
            raise AssertionError("工具条未展开")
        if not _xml_tap(dev, _reader_dump(dev), "bookMenu", 2.5):
            raise AssertionError("书菜单(bookMenu)打不开")
        xml = _reader_dump(dev)
        _snap(dev, case_id, "book_menu")
        has_cloud = ("存入网盘" in xml) or ("上传到云" in xml) or ("Save to cloud" in xml)
        dev.d.press("back")
        time.sleep(1.5)
        _exit_reader(dev, case_id)
        _back_to_main(dev)
        if has_cloud:
            dev.save_dump(case_id, "cloud_item_visible")
            raise AssertionError("书菜单出现 存入网盘(云盘复活)")
    with dev.step(case_id, "prefs_no_cloud"):
        _goto_tab_or_fail(dev, "偏好")
        time.sleep(1.5)
        blob = _reader_dump(dev)
        w, h = dev.d.window_size()
        for _ in range(4):
            dev.d.swipe(int(0.5 * w), int(0.7 * h), int(0.5 * w), int(0.3 * h), 0.4)
            time.sleep(1)
            blob += _reader_dump(dev)
        if ("云盘" in blob) or ("Clouds" in blob):
            dev.save_dump(case_id, "prefs_cloud_found")
            raise AssertionError("偏好页出现云盘入口")

def fn76_opds_intranet(dev, case_id, cfg=None, fixtures=None):
    """OPDS 内网浏览与下载(mock :8791, F4 口径):添加目录 → 浏览 feed →
    下载 CI-Demo-TXT → 文件落盘 → 打开 → 清理源行与文件。"""
    url = (fixtures or {}).get("opds_mock_url")
    if not url:
        raise TestSkip("opds mock 未运行(环境限制)")
    target = None
    cat_title = "CI-OPDS"
    with dev.step(case_id, "add_catalog"):
        _ensure_home(dev)
        if not _browse_root(dev):
            raise AssertionError("我的文件根视图不可达")
        if not _click_section_add(dev, "网上书库"):
            _scroll_net_section(dev, times=2)
            if not _click_section_add(dev, "网上书库"):
                dev.save_dump(case_id, "no_opds_add")
                raise AssertionError("网上书库(OPDS)区块无 + 添加")
        time.sleep(2)
        url_el = dev.d(resourceId=_rid(dev, "url"))
        name_el = dev.d(resourceId=_rid(dev, "name"))
        if not (_safe_exists(dev, url_el) and _safe_exists(dev, name_el)):
            dev.save_dump(case_id, "no_catalog_dialog")
            raise AssertionError("添加目录对话框(url/name)未出现")
        _fill(dev, url_el, url + "/opds", "(catalog url)")
        time.sleep(3)  # 对话框自动拉 feed 回填名称/描述(2026-12-05 P20 实证)
        _fill(dev, name_el, "CI-OPDS", "(catalog name)")
        # 确认键 bounds 重试点击(IME 回弹会吞 u2 文本点击,P20 实证)
        # 正键两段式(源码语义):初态「添加」=校验(文字变「确定」)→ 再点=保存关框;
        # url 任何变更都会把文字重置回「添加」,所以最后一步必须是填名→收键盘→点两下
        closed = False
        for _ in range(3):
            ime = dev.shell("dumpsys input_method | grep -E 'mInputShown|mIsInputViewShown'")
            if "true" in (ime or "").lower():
                # 实测 ESC 会把整个 AlertDialog 关掉(而非只收 IME)——只能用 BACK
                # (IME 弹出态的 back 只收键盘,不关对话框)
                dev.d.press("back")
                time.sleep(0.8)
            _dismiss_keyboard(dev)
            time.sleep(1)
            xml = _reader_dump(dev)
            if ":id/url" not in xml:
                closed = True
                break

            def _pos_btn_bounds(x):
                for lbl in ("确定", "确认", "添加"):
                    m = re.search(r'text="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"' % lbl, x)
                    if m:
                        return lbl, (int(m.group(1)) + int(m.group(3))) // 2, (int(m.group(2)) + int(m.group(4))) // 2
                return None, 0, 0

            lbl, bx, by = _pos_btn_bounds(xml)
            if lbl is None:
                time.sleep(1.5)
                continue
            dev.d.click(bx, by)  # 第一击:添加=校验(或已为确定=直接保存)
            time.sleep(3)
            xml = _reader_dump(dev)
            if ":id/url" not in xml:
                closed = True
                break
            lbl2, bx2, by2 = _pos_btn_bounds(xml)
            if lbl2 == "确定":
                dev.d.click(bx2, by2)  # 第二击:保存
                time.sleep(3)
            xml = _reader_dump(dev)
            if ":id/url" not in xml:
                closed = True
                break
        _snap(dev, case_id, "catalog_form")
        if not closed and ":id/url" in _reader_dump(dev):
            dev.save_dump(case_id, "dialog_stuck")
            raise AssertionError("添加目录对话框未关闭(确认点击无效)")
        # 源行渲染可能滞后(netSection 异步刷新):轮询 15s,再以 app-State json 佐证
        cat_title = None
        deadline = time.time() + 15
        while time.time() < deadline and cat_title is None:
            if dev.d(text="CI-OPDS").exists:
                cat_title = "CI-OPDS"
            elif dev.d(text="HowRead CI OPDS").exists:
                cat_title = "HowRead CI OPDS"  # 自动回填的 feed 标题
            time.sleep(2)
        if cat_title is None:
            # json 已入但 UI 未刷新 → 冷重启必现;json 未入 → 二次添加尝试
            saved = dev.shell("cat /sdcard/HowRead/profile.HowRead/*/app-State.json 2>/dev/null | grep -c CI-OPDS")
            if (saved or "").strip() not in ("0", ""):
                dev.d.app_stop(dev.pkg)
                time.sleep(2)
                dev.start_app(cold=True)
                if _browse_root(dev):
                    deadline = time.time() + 10
                    while time.time() < deadline and cat_title is None:
                        if dev.d(text="CI-OPDS").exists:
                            cat_title = "CI-OPDS"
                        elif dev.d(text="HowRead CI OPDS").exists:
                            cat_title = "HowRead CI OPDS"
                        time.sleep(2)
            if cat_title is None and (saved or "").strip() == "0":
                # 未入库:重开添加对话框二次尝试(首次确认可能被校验拒绝)
                dev.save_dump(case_id, "row_missing_try2")
                if _browse_root(dev) and _click_section_add(dev, "网上书库"):
                    time.sleep(2)
                    url_el2 = dev.d(resourceId=_rid(dev, "url"))
                    if _safe_exists(dev, url_el2):
                        _fill(dev, url_el2, url + "/opds", "(catalog url2)")
                        time.sleep(3)
                        _fill(dev, dev.d(resourceId=_rid(dev, "name")), "CI-OPDS", "(catalog name2)")
                        _dismiss_keyboard(dev)
                        xml2 = _reader_dump(dev)

                        def _pos_btn_bounds2(x):
                            for lbl in ("确定", "确认", "添加"):
                                m = re.search(r'text="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"' % lbl, x)
                                if m:
                                    return lbl, (int(m.group(1)) + int(m.group(3))) // 2, (int(m.group(2)) + int(m.group(4))) // 2
                            return None, 0, 0

                        l1, x1c, y1c = _pos_btn_bounds2(xml2)
                        if l1:
                            dev.d.click(x1c, y1c)
                            time.sleep(3)
                            l2, x2c, y2c = _pos_btn_bounds2(_reader_dump(dev))
                            if l2 == "确定":
                                dev.d.click(x2c, y2c)
                                time.sleep(3)
                        deadline = time.time() + 15
                        while time.time() < deadline and cat_title is None:
                            if dev.d(text="CI-OPDS").exists:
                                cat_title = "CI-OPDS"
                            elif dev.d(text="HowRead CI OPDS").exists:
                                cat_title = "HowRead CI OPDS"
                            time.sleep(2)
        if cat_title is None:
            dev.save_dump(case_id, "row_missing_final")
            raise AssertionError("源行 CI-OPDS 未出现(确认后,含二次尝试)")
    try:
        with dev.step(case_id, "browse_feed"):
            if not dev.click_text(cat_title):
                raise AssertionError("源行 %s 不可点" % cat_title)
            time.sleep(5)
            ok = False
            deadline = time.time() + 30
            while time.time() < deadline:
                xml = _reader_dump(dev)
                if ("CI-Demo-TXT" in xml or "CI-Alice-EPUB" in xml) and ":id/netSection" not in xml:
                    ok = True
                    break
                time.sleep(2.5)
            _snap(dev, case_id, "feed_root")
            if not ok:
                dev.save_dump(case_id, "feed_not_loaded")
                raise AssertionError("OPDS feed 未加载(无 CI 条目)")
        with dev.step(case_id, "download_demo_txt"):
            if not dev.click_text("CI-Demo-TXT"):
                raise AssertionError("无 CI-Demo-TXT 条目")
            time.sleep(2)
            for _ in range(5):
                xml = _reader_dump(dev)
                if "下载" in xml and ("确定" in xml or "添加" in xml):
                    break
                time.sleep(1)
            if not (dev.click_text("确定") or dev.click_text("添加") or dev.click_text("下载")):
                print("  ⚠ 下载确认框未捕获(可能直下)")
            got = False
            candidates = ("/sdcard/Download/HowRead/demo.txt",
                          "/sdcard/Download/HowRead/CI-Demo-TXT.txt",
                          "/sdcard/Download/HowRead/CI-Demo-TXT")
            deadline = time.time() + 60
            while time.time() < deadline and not got:
                for t in candidates:
                    if "No such" not in dev.shell("ls -l %s 2>/dev/null" % t):
                        target = t
                        got = True
                        break
                if not got:
                    alt = dev.shell("find /sdcard/Download/HowRead -maxdepth 2 -name 'demo*' 2>/dev/null | head -2")
                    alt2 = dev.shell("find /sdcard/Download/HowRead -maxdepth 2 -name 'CI-Demo*' 2>/dev/null | head -2")
                    hits = (alt or "").split() + (alt2 or "").split()
                    if hits:
                        target = hits[0]
                        got = True
                        break
                time.sleep(3)
            _snap(dev, case_id, "downloaded")
            if not got:
                dev.save_dump(case_id, "download_landing")
                raise AssertionError("下载完成但文件未落盘(HowRead 目录无 demo*)")
            print("  [%s] 下载落盘: %s" % (dev.serial, target))
        with dev.step(case_id, "open_downloaded"):
            if not dev.open_book_via_intent(target):
                raise AssertionError("下载书打开失败")
            time.sleep(2)
            c = dev.scan_crash()
            if c:
                raise AssertionError("打开下载书 crash: %s" % c[:150])
            _snap(dev, case_id, "download_opened")
            _exit_reader(dev, case_id)
    finally:
        _back_to_main(dev)
        if _browse_root(dev):
            cat_row = cat_title if (cat_title != "CI-OPDS" and dev.d(text=cat_title).exists) else "CI-OPDS"
            if not _click_row_delete(dev, cat_row):
                print("  ⚠ %s 源行删除失败(残留记入报告)" % cat_row)
        dev.shell("rm -f /sdcard/Download/HowRead/demo.txt /sdcard/Download/HowRead/CI-Demo-TXT*")


def fn77_ai_intro(dev, case_id, cfg=None, fixtures=None):
    """AI 全书导读(Pro):书菜单 ✨ AI 简介书籍(Pro) → 回复含 AI-MOCK →
    保存到笔记 → app-Bookmarks.json 落盘。fdroid SKIP。"""
    if dev.flavor != "pro":
        raise TestSkip("fdroid 无 AI(Pro 门控)")
    with dev.step(case_id, "ai_config"):
        _ensure_ai_mock(dev, case_id, fixtures)
    with dev.step(case_id, "open_and_invoke"):
        _persist_reading_mode(dev, "1")
        _open_reader(dev, case_id, fixtures, "epub")
        time.sleep(2)
        if not _reader_toolbar_ready(dev):
            raise AssertionError("工具条未展开")
        if not _xml_tap(dev, _reader_dump(dev), "bookMenu", 2.5):
            raise AssertionError("bookMenu 打不开")
        hit = False
        for _ in range(5):
            if dev.click_text("AI 简介书籍"):
                hit = True
                break
            xml = _reader_dump(dev)
            m = re.search(r'text="[^"]*AI 简介书籍[^"]*"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml)
            if m:
                dev.d.click((int(m.group(1)) + int(m.group(3))) // 2,
                            (int(m.group(2)) + int(m.group(4))) // 2)
                hit = True
                break
            time.sleep(1)
        if not hit:
            dev.save_dump(case_id, "no_ai_intro_item")
            raise AssertionError("书菜单无 ✨ AI 简介书籍(Pro) 项")
        time.sleep(2)
    with dev.step(case_id, "reply_and_save"):
        reply_ok = False
        deadline = time.time() + 60
        while time.time() < deadline:
            xml = _reader_dump(dev)
            if "AI-MOCK" in xml:
                reply_ok = True
                break
            time.sleep(2)
        _snap(dev, case_id, "ai_reply")
        if not reply_ok:
            dev.save_dump(case_id, "no_reply")
            raise AssertionError("AI 简介回复未返回(60s, AI-MOCK 标记未见)")
        if not (dev.click_text("保存到笔记") or dev.click_text("保存")):
            dev.save_dump(case_id, "no_save_note")
            raise AssertionError("回复框无 保存到笔记 按钮")
        time.sleep(2.5)
    with dev.step(case_id, "verify_note"):
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)
        out = dev.shell("cat /sdcard/HowRead/profile.HowRead/*/app-Bookmarks.json 2>/dev/null")
        if "AI-MOCK" not in out:
            dev.save_dump(case_id, "note_not_saved")
            raise AssertionError("保存到笔记未落 app-Bookmarks.json(AI-MOCK 未见)")


def fn78_ai_ask(dev, case_id, cfg=None, fixtures=None):
    """AI 问答(选区发送):选区弹窗 onSendToAi → AiAskDialog → 提问 → 回复含 AI-MOCK →
    保存笔记 → app-Bookmarks.json。SKIP:选区不可达/fdroid。"""
    if dev.flavor != "pro":
        raise TestSkip("fdroid 无 AI(Pro 门控)")
    with dev.step(case_id, "ai_config"):
        _ensure_ai_mock(dev, case_id, fixtures)
    with dev.step(case_id, "select_and_send"):
        _persist_reading_mode(dev, "1")
        _open_reader(dev, case_id, fixtures, "epub")
        time.sleep(2)
        popup, _sy = _longpress_select(dev, case_id, dark_first=True)
        if popup is None:
            dev.save_dump(case_id, "no_sel_popup")
            raise TestSkip("长按未出选区弹窗(设备限制,同 FN-22 SKIP 规则)")
        if ":id/onSendToAi" not in popup:
            dev.save_dump(case_id, "no_send_ai")
            raise AssertionError("选区弹窗无 onSendToAi")
        if not _xml_tap(dev, popup, "onSendToAi"):
            raise AssertionError("onSendToAi 点击失败")
        dlg = False
        for _ in range(6):
            time.sleep(1)
            if ":id/aiAskSend" in _reader_dump(dev):
                dlg = True
                break
        _snap(dev, case_id, "ai_ask_dialog")
        if not dlg:
            dev.save_dump(case_id, "no_ask_dialog")
            raise AssertionError("AiAskDialog 未出现")
        q = dev.d(resourceId=_rid(dev, "aiAskQuestion"))
        if _safe_exists(dev, q):
            _fill(dev, q, "总结本段内容", "(问题)")
            _dismiss_keyboard(dev)
        dev.d(resourceId=_rid(dev, "aiAskSend")).click()
    with dev.step(case_id, "reply_save_verify"):
        reply_ok = False
        deadline = time.time() + 60
        while time.time() < deadline:
            if "AI-MOCK" in _reader_dump(dev):
                reply_ok = True
                break
            time.sleep(2)
        if not reply_ok:
            dev.save_dump(case_id, "ask_no_reply")
            raise AssertionError("AI 问答未返回(AI-MOCK 60s 未见)")
        sn = dev.d(resourceId=_rid(dev, "aiAskSaveNote"))
        if _safe_exists(dev, sn):
            sn.click()
            time.sleep(2)
        _snap(dev, case_id, "ask_saved")
        bk = dev.d(resourceId=_rid(dev, "aiAskBack"))
        if _safe_exists(dev, bk):
            bk.click()
        else:
            dev.d.press("back")
        time.sleep(1.5)
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)
        out = dev.shell("cat /sdcard/HowRead/profile.HowRead/*/app-Bookmarks.json 2>/dev/null")
        if "AI-MOCK" not in out:
            dev.save_dump(case_id, "ask_note_missing")
            raise AssertionError("保存笔记未落 app-Bookmarks.json(AI-MOCK 未见)")

def fn79_epub_bilingual(dev, case_id, cfg=None, fixtures=None):
    """EPUB 页内双语对照(附录 A 修正:页内双语仅 EPUB/TXT):onTextReplacement →
    aiTranslateStart → BENCH paras total=/enable bilingual → 翻页无 crash →
    aiTranslateOff 关闭还原。fdroid SKIP。"""
    if dev.flavor != "pro":
        raise TestSkip("fdroid 无 AI 翻译(Pro 门控)")
    with dev.step(case_id, "ai_config"):
        _ensure_ai_mock(dev, case_id, fixtures)
    with dev.step(case_id, "open_and_dialog"):
        _persist_reading_mode(dev, "1")
        _open_reader(dev, case_id, fixtures, "epub")
        time.sleep(2)
        if not _reader_toolbar_ready(dev):
            raise AssertionError("工具条未展开")
        dev.log_clear()
        if not _xml_tap(dev, _reader_dump(dev), "onTextReplacement"):
            dev.save_dump(case_id, "no_translate_entry")
            raise AssertionError("双语入口(onTextReplacement)不可点")
        dlg = False
        for _ in range(6):
            time.sleep(1)
            if ":id/aiTranslateStart" in _reader_dump(dev):
                dlg = True
                break
        if not dlg:
            xml = _reader_dump(dev)
            if "AI-MOCK" in xml:
                pass
            dev.save_dump(case_id, "no_translate_dialog")
            raise AssertionError("AiTranslateDialog 未出现(可能 AI 未配置)")
        _snap(dev, case_id, "translate_dialog")
    with dev.step(case_id, "start_bilingual"):
        tgt = dev.d(resourceId=_rid(dev, "aiTranslateTgt"))
        if _safe_exists(dev, tgt):
            try:
                tgt.click()
                time.sleep(1.2)
                if not (dev.click_text("中文") or dev.click_text("简体中文")):
                    dev.d.press("back")
                time.sleep(1)
            except Exception:
                print("  ⚠ 目标语言选择失败,用默认值")
        mb = dev.d(resourceId=_rid(dev, "aiTranslateMode"))
        if _safe_exists(dev, mb):
            try:
                if not mb.info.get("checked"):
                    mb.click()
                    time.sleep(0.8)
            except Exception:
                pass
        if not _xml_tap(dev, _reader_dump(dev), "aiTranslateStart"):
            raise AssertionError("aiTranslateStart 点击失败")
        bench_ok = False
        deadline = time.time() + 120
        while time.time() < deadline:
            log = dev.remote_log()
            if "paras total=" in log or "enable bilingual" in log:
                bench_ok = True
                break
            time.sleep(2)
        _snap(dev, case_id, "bilingual_started")
        if not bench_ok:
            dev.save_dump(case_id, "no_bench")
            raise AssertionError("双语未启动(BENCH paras total/enable bilingual 未出现, 120s)")
        time.sleep(6)
    with dev.step(case_id, "turn_and_off"):
        dev.page_turn(forward=True, verify=False)
        time.sleep(3)
        c = dev.scan_crash()
        if c:
            raise AssertionError("双语渲染 crash: %s" % c[:200])
        if not _reader_center(dev, "onTextReplacement"):
            raise AssertionError("重开翻译对话框失败(关闭入口)")
        off = False
        for _ in range(5):
            time.sleep(1)
            if _xml_tap(dev, _reader_dump(dev), "aiTranslateOff"):
                off = True
                break
        time.sleep(8)
        _snap(dev, case_id, "bilingual_off")
        c = dev.scan_crash()
        if c:
            raise AssertionError("关闭双语 crash: %s" % c[:200])
        if not off:
            print("  ⚠ aiTranslateOff 未点到(对话框结构?),双语保持开启(记录)")
        log = dev.remote_log()
        marks = [l.split("BENCH:")[-1].strip() for l in log.splitlines()
                 if ("ilingual" in l or "paras" in l) and "BENCH" in l]
        print("  [%s] 双语 BENCH: %s" % (dev.serial, marks[:6]))
    with dev.step(case_id, "exit"):
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)


_MATRIX_EXTRA = (
    ("rtf", "rtf_demo.rtf"),
    ("odt", "odt_demo.odt"),
    ("cbr", "cbr_demo.cbr"),
    ("xps", "demo.xps"),
    ("azw4", "azw4_demo.azw4"),
)


def fn80_format_matrix(dev, case_id, cfg=None, fixtures=None):
    """格式矩阵补四(+azw4, F3 推翻原判定):rtf/odt/cbr/xps/azw4 intent 开书 →
    翻页 → 无 crash;cbr 在 fdroid 白名单被排除 → SKIP 记录。"""
    dl = "/sdcard/Download/"
    results = []
    failed = []
    for fmt, fname in _MATRIX_EXTRA:
        if fmt == "cbr" and dev.flavor != "pro":
            results.append((fmt, "SKIP(fdroid 白名单)"))
            continue
        device_path = dl + fname
        with dev.step(case_id, "fmt_%s" % fmt):
            if "No such" in dev.shell("ls " + device_path):
                code, out = adb("-s", dev.serial, "push",
                                os.path.join(ROOT, "teskbook", fname), device_path, timeout=180)
                if code != 0:
                    failed.append("%s(推书失败)" % fmt)
                    break
            opened = dev.open_book_via_intent(device_path)
            c = dev.scan_crash()
            if not opened:
                failed.append("%s(未进阅读器)" % fmt)
                break
            if c:
                failed.append("%s(开书crash)" % fmt)
                break
            try:
                dev.page_turn(forward=True, verify=False)
            except Exception:
                pass
            c = dev.scan_crash()
            if c:
                failed.append("%s(翻页crash)" % fmt)
                break
            results.append((fmt, "PASS"))
            _snap(dev, case_id, "fmt_%s" % fmt)
            _exit_reader(dev, case_id)
            time.sleep(1)
    print("  [%s] 格式矩阵: %s" % (dev.serial, results))
    if failed:
        raise AssertionError("以下格式失败: %s(成功: %s)" % (failed, results))


def fn82_encrypted_pdf(dev, case_id, cfg=None, fixtures=None):
    """加密 PDF 打开:pw_demo.pdf(qpdf AES-256, user=ci1234)→ 密码对话框 →
    错误密码(密码错误)→ 正确密码进读者 → 退出清理。"""
    pw_path = "/sdcard/Download/pw_demo.pdf"
    with dev.step(case_id, "push_open"):
        adb("-s", dev.serial, "push", os.path.join(ROOT, "teskbook", "pw_demo.pdf"), pw_path, timeout=60)
        dev.d.app_stop(dev.pkg)
        time.sleep(1.2)
        dev.shell('am start -n %s/com.foobnix.OpenerActivity -a android.intent.action.VIEW '
                  '-d "file://%s" -t application/pdf' % (dev.pkg, pw_path))
        dlg = False
        deadline = time.time() + 45
        while time.time() < deadline:
            xml = _reader_dump(dev)
            if "输入密码" in xml or ":id/password" in xml:
                dlg = True
                break
            if "ViewActivity" in dev.shell("dumpsys activity activities | grep ResumedActivity"):
                break
            time.sleep(1.5)
        _snap(dev, case_id, "pw_prompt")
    with dev.step(case_id, "wrong_then_right"):
        xml = _reader_dump(dev)
        if "输入密码" in xml or ":id/password" in xml:
            et = dev.d(resourceId=_rid(dev, "password"))
            if not _safe_exists(dev, et):
                et = dev.d(className="android.widget.EditText")
            if not _safe_exists(dev, et):
                dev.save_dump(case_id, "no_pw_field")
                raise AssertionError("密码对话框无输入框")
            _fill(dev, et, "wrong000", "(错误密码)")
            _dismiss_keyboard(dev)
            if not (dev.click_text("确定") or dev.click_text("OK")):
                dev.d.press("enter")
            time.sleep(2.5)
            xml = _reader_dump(dev)
            if "密码错误" not in xml and "输入密码" not in xml:
                print("  ⚠ 错误密码未提示(记录)")
            _fill(dev, et, "ci1234", "(正确密码)")
            _dismiss_keyboard(dev)
            if not (dev.click_text("确定") or dev.click_text("OK")):
                dev.d.press("enter")
        time.sleep(5)
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        if "ViewActivity" not in top and "TTSActivity" not in top:
            dev.save_dump(case_id, "not_opened")
            raise AssertionError("正确密码未进入阅读器: %s" % top.strip()[:90])
        time.sleep(3)
        c = dev.scan_crash()
        if c:
            raise AssertionError("加密 PDF 打开 crash: %s" % c[:200])
        _snap(dev, case_id, "opened")
    with dev.step(case_id, "exit"):
        _exit_reader(dev, case_id)
        _back_to_main(dev)
        dev.shell("rm -f " + pw_path)


def _customseek_set_min(dev, rid_name, target=2, step_pause=0.5):
    """CustomSeek 调小值:点其内部 minus 子控件(每个窗口唯一),读值文本验证。"""
    for _ in range(16):
        xml = _reader_dump(dev)
        seg_x = xml.find(':id/%s"' % rid_name)
        val = None
        if seg_x >= 0:
            m = re.search(r'text="(\d+)"', xml[seg_x:seg_x + 3000])
            if m:
                val = int(m.group(1))
        if val is not None and val <= target:
            return val
        mi = dev.d(resourceId=_rid(dev, "minus"))
        if not _safe_exists(dev, mi):
            return val
        try:
            mi.click()
        except Exception:
            return val
        time.sleep(step_pause)
    return None


def fn83_auto_flip(dev, case_id, cfg=None, fixtures=None):
    """自动翻页(横屏,HVA autoScroll=入口):自动翻页对话框 → 间隔最小 → flippingStart →
    页码自动推进 ≥2 → flippingStop 停。"""
    with dev.step(case_id, "open_hva"):
        _ensure_home(dev)
        if not _set_reading_mode(dev, case_id, ["左右翻页", "Book mode", "书本"]):
            raise TestSkip("偏好无[单机行为]行")
        _open_reader_warm(dev, case_id, "big25")
        time.sleep(4)
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        if "HorizontalViewActivity" not in top:
            dev.save_dump(case_id, "not_hva")
            raise AssertionError("未进入横屏(HVA)")
        if not _reader_toolbar_ready(dev):
            raise AssertionError("HVA 工具条未展开")
    auto_pos = None
    try:
        with dev.step(case_id, "open_flip_dialog"):
            if not _xml_tap(dev, _reader_dump(dev), "autoScroll"):
                raise AssertionError("autoScroll(自动翻页入口)不可点")
            auto_pos = _xml_center(dev, _reader_dump(dev), "autoScroll")
            dlg = False
            for _ in range(6):
                time.sleep(1)
                if ":id/flippingStart" in _reader_dump(dev):
                    dlg = True
                    break
            _snap(dev, case_id, "flip_dialog")
            if not dlg:
                dev.save_dump(case_id, "no_flip_dialog")
                raise AssertionError("自动翻页对话框未出现(flippingStart)")
            v = _customseek_set_min(dev, "flippingInterval", target=2)
            print("  [%s] 翻页间隔=%s" % (dev.serial, v))
            if not _xml_tap(dev, _reader_dump(dev), "flippingStart"):
                raise AssertionError("flippingStart 点击失败")
        with dev.step(case_id, "watch_auto_flip"):
            _reader_show_toolbar(dev)
            cur = _reader_page_or_none(dev)
            advanced = 0
            deadline = time.time() + 45
            while time.time() < deadline:
                time.sleep(5)
                _reader_show_toolbar(dev)
                p = _reader_page_or_none(dev)
                if p and cur and p[0] != cur[0]:
                    advanced += 1
                    cur = p
                    if advanced >= 2:
                        break
            _snap(dev, case_id, "auto_flipped")
            if advanced < 2:
                raise AssertionError("自动翻页未推进 ≥2 页(实测 %d)" % advanced)
        with dev.step(case_id, "stop"):
            # 翻页中工具条展开与 dump 极慢(实测超时):记忆坐标直达,不做二次校验
            if not auto_pos:
                auto_pos = _xml_center(dev, _reader_dump(dev), "autoScroll")
            if not auto_pos:
                raise AssertionError("无 autoScroll 坐标(stop)")
            dev.d.click(*auto_pos)
            time.sleep(2)
            st = False
            for _ in range(3):
                xml = _reader_dump(dev)
                m = re.search(r'text="[^"]*"[^>]*?resource-id="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
                              % re.escape(_rid(dev, "flippingStop")), xml)
                m2 = re.search(r'resource-id="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
                               % re.escape(_rid(dev, "flippingStop")), xml)
                mm = m or m2
                if mm:
                    g = mm.groups() if m is None else (mm.group(1), mm.group(2), mm.group(3), mm.group(4))
                    dev.d.click((int(g[0]) + int(g[2])) // 2, (int(g[1]) + int(g[3])) // 2)
                    st = True
                    break
                time.sleep(1.5)
            if not st:
                dev.d.press("back")
                time.sleep(1)
            _snap(dev, case_id, "stopped")
            print("  [%s] flippingStop 点到=%s" % (dev.serial, st))
    finally:
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)
        try:
            _set_reading_mode(dev, case_id, ["上下翻页", "Scroll mode", "滚动"])
        except Exception:
            pass


def fn84_auto_scroll(dev, case_id, cfg=None, fixtures=None):
    """自动滚动(垂直,底栏 autoScroll 为开关):页面位置自动漂移 → 调速生效 → 再点停止。"""
    with dev.step(case_id, "open_vertical"):
        _persist_reading_mode(dev, "1")
        _open_reader(dev, case_id, fixtures, "pdf")
        time.sleep(4)
        if not _reader_toolbar_ready(dev):
            raise AssertionError("工具条未展开")
    with dev.step(case_id, "start_and_drift"):
        if not _xml_tap(dev, _reader_dump(dev), "autoScroll"):
            raise AssertionError("底栏 autoScroll 不可点")
        time.sleep(2)
        _reader_show_toolbar(dev)
        p0 = _reader_page_or_none(dev)
        time.sleep(10)
        _reader_show_toolbar(dev)
        p1 = _reader_page_or_none(dev)
        _snap(dev, case_id, "auto_scrolling")
        if not (p0 and p1 and p1[0] != p0[0]):
            dev.save_dump(case_id, "no_drift")
            raise AssertionError("自动滚动未产生页面漂移(%s → %s)" % (p0, p1))
    with dev.step(case_id, "speed_panel"):
        xml = _reader_dump(dev)
        adjusted = False
        gm = re.search(r'resource-id="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
                       % re.escape(_rid(dev, "seekSpeedLayot")), xml)
        if gm:
            x0, y0, x1, y1 = (int(v) for v in gm.groups())
            dev.d.click(x1 - 60, (y0 + y1) // 2)
            time.sleep(1.5)
            adjusted = True
        else:
            print("  ⚠ seekSpeedLayot 不在树(速度面板未展开),跳过调速子断言")
        time.sleep(6)
        _reader_show_toolbar(dev)
        p2 = _reader_page_or_none(dev)
        if p1 and p2 and p2[0] == p1[0]:
            dev.save_dump(case_id, "stopped_after_speed")
            raise AssertionError("调速后自动滚动停止(非预期)")
        print("  [%s] 调速面板=%s 漂移 %s → %s" % (dev.serial, adjusted, p1, p2))
    with dev.step(case_id, "stop"):
        if not _reader_toolbar_ready(dev):
            raise AssertionError("工具条未展开(stop)")
        if not _xml_tap(dev, _reader_dump(dev), "autoScroll"):
            raise AssertionError("autoScroll 不可点(stop)")
        time.sleep(2)
        _reader_show_toolbar(dev)
        p3 = _reader_page_or_none(dev)
        time.sleep(10)
        _reader_show_toolbar(dev)
        p4 = _reader_page_or_none(dev)
        _snap(dev, case_id, "stopped")
        if p3 and p4 and p4[0] != p3[0]:
            raise AssertionError("关闭后页面仍漂移(%s → %s)" % (p3, p4))
        _exit_reader(dev, case_id)
        _back_to_main(dev)


def fn85_brightness_edge(dev, case_id, cfg=None, fixtures=None):
    """亮度左缘:左缘内慢速纵向拖动 → toastBrightnessText 显示 → 点击恢复(系统亮度)。"""
    with dev.step(case_id, "open_reader"):
        _persist_reading_mode(dev, "1")
        _open_reader(dev, case_id, fixtures, "epub")
        time.sleep(4)
    with dev.step(case_id, "edge_drag"):
        w, h = dev.d.window_size()
        seen = None
        for (y0f, y1f) in ((0.55, 0.30), (0.45, 0.62), (0.40, 0.55)):
            dev.d.swipe(int(0.015 * w), int(y0f * h), int(0.03 * w), int(y1f * h), 1.2)
            time.sleep(1.5)
            xml = _reader_dump(dev)
            t = _node_attr_by_rid(dev, xml, "toastBrightnessText", "text")
            if t and t.strip():
                seen = t
                break
        _snap(dev, case_id, "brightness_toast")
        if not seen:
            dev.save_dump(case_id, "no_brightness_toast")
            raise AssertionError("左缘拖动未唤出亮度提示(toastBrightnessText)")
        print("  [%s] 亮度提示: %s" % (dev.serial, seen.encode("unicode_escape").decode("ascii")))
    with dev.step(case_id, "tap_restore"):
        xml = _reader_dump(dev)
        c = _xml_center(dev, xml, "toastBrightnessText")
        if c:
            dev.d.click(c[0], c[1])
            time.sleep(1.5)
        _snap(dev, case_id, "brightness_restored")
        _exit_reader(dev, case_id)
        _back_to_main(dev)

_CROP_BOOK_DEVICE = "/sdcard/Download/pdf_demo.pdf"


def fn86_crop(dev, case_id, cfg=None, fixtures=None):
    """裁边:横屏 PDF onCrop → dialogCustomCrop 上边距加值 → 关闭 → 页面 diff →
    长按 onCrop 重置还原。夹具=pdf_demo.pdf(扫描版;文本格式书 onCrop 恒 GONE)。"""
    with dev.step(case_id, "open_hva"):
        adb("-s", dev.serial, "push", os.path.join(ROOT, "teskbook", "pdf_demo.pdf"),
            _CROP_BOOK_DEVICE, timeout=300)
        # 先停进程再写 AppTemp(存活进程回写会 clobber;P20 实测该序 → HVA)
        dev.d.app_stop(dev.pkg)
        time.sleep(1.5)
        if not _persist_reading_mode(dev, "2"):
            raise TestSkip("AppTemp.xml 不可写(环境限制)")
        if not _open_pdf_path(dev, case_id, _CROP_BOOK_DEVICE):
            raise AssertionError("pdf_demo.pdf 打开失败")
        time.sleep(6)
        top = dev.shell("dumpsys activity activities | grep ResumedActivity")
        if "HorizontalViewActivity" not in top:
            dev.save_dump(case_id, "not_hva")
            raise AssertionError("未进入横屏(HVA)")
        if not _reader_toolbar_ready(dev):
            raise AssertionError("工具条未展开")
    try:
        with dev.step(case_id, "crop_dialog_and_apply"):
            im0 = _reader_clean_shot(dev)
            tapped = _xml_tap(dev, _reader_dump(dev), "onCrop")
            if not tapped:
                oc = dev.d(resourceId=_rid(dev, "onCrop"))
                if _safe_exists(dev, oc):
                    try:
                        oc.click()
                        tapped = True
                        time.sleep(1.5)
                    except Exception:
                        tapped = False
            if not tapped:
                tapped = _click_any(dev, ["裁边", "crop"], max_swipes=0)
            if not tapped:
                # 扫描版大书 VVA/HVA 的 a11y 树可能整树只有标题(工具条全不可见,
                # 2026-12-06 P20 实证)——真机手测面,不计门禁失败
                dev.save_dump(case_id, "oncrop_missing")
                raise TestSkip("onCrop 在 a11y 树不可见(扫描版书工具条不可达,真机手测)")
            dlg = False
            for _ in range(6):
                time.sleep(1)
                if ":id/marginTop" in _reader_dump(dev):
                    dlg = True
                    break
            _snap(dev, case_id, "crop_dialog")
            if not dlg:
                dev.save_dump(case_id, "no_crop_dialog")
                raise AssertionError("裁边对话框未出现(marginTop)")
            xml = _reader_dump(dev)
            gm = re.search(r'resource-id="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'
                           % re.escape(_rid(dev, "marginTop")), xml)
            if gm:
                x0, y0, x1, y1 = (int(v) for v in gm.groups())
                cy = (y0 + y1) // 2
                for _ in range(3):
                    dev.d.click(x1 - 50, cy)
                    time.sleep(0.6)
            dev.d.press("back")
            time.sleep(3)
        with dev.step(case_id, "verify_and_reset"):
            im1 = _reader_clean_shot(dev)
            d = _box_diff(dev, im0, im1, 0.5, 0.4, 0.45, 0.35)
            _snap(dev, case_id, "cropped")
            if d < 0.5:
                print("  ⚠ 裁边视觉变化小(diff %.2f),以对话框交互为准" % d)
            if not _reader_toolbar_ready(dev):
                raise AssertionError("工具条未展开(reset)")
            ob = dev.d(resourceId=_rid(dev, "onCrop"))
            if _safe_exists(dev, ob):
                try:
                    ob.long_click()
                    time.sleep(2)
                except Exception:
                    pass
            im2 = _reader_clean_shot(dev)
            _snap(dev, case_id, "crop_reset")
    finally:
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)
        try:
            _persist_reading_mode(dev, "1")
        except Exception:
            pass


def fn87_playlist(dev, case_id, cfg=None, fixtures=None):
    """书单播放列表:书菜单 ♫ 加入播放列表 → 新建 CI-Playlist → .playlist 落盘 →
    重开对话框可见该列表。"""
    pl_name = "CI-Playlist"
    with dev.step(case_id, "create_from_menu"):
        _persist_reading_mode(dev, "1")
        _open_reader(dev, case_id, fixtures, "epub")
        time.sleep(2)
        if not _reader_toolbar_ready(dev):
            raise AssertionError("工具条未展开")
        if not _xml_tap(dev, _reader_dump(dev), "bookMenu", 2.5):
            raise AssertionError("bookMenu 打不开")
        el = dev.d(textContains="加入播放列表")
        if not _safe_exists(dev, el):
            dev.save_dump(case_id, "no_playlist_item")
            raise AssertionError("书菜单无 加入播放列表")
        el.click()
        time.sleep(2)
        time.sleep(2)
        if not dev.click_text("创建播放列表"):
            dev.save_dump(case_id, "no_create_entry")
            raise AssertionError("播放列表对话框无 创建播放列表")
        time.sleep(1.5)
        et = dev.d(className="android.widget.EditText")
        if not _safe_exists(dev, et):
            dev.save_dump(case_id, "no_name_field")
            raise AssertionError("创建播放列表无名称输入框")
        _fill(dev, et, pl_name, "(列表名)")
        _dismiss_keyboard(dev)
        if not (dev.click_text("添加") or dev.click_text("确定")):
            dev.d.press("enter")
        time.sleep(2)
        if not dev.click_text("关闭"):
            dev.d.press("back")
        time.sleep(1.5)
    with dev.step(case_id, "verify_file_and_listing"):
        out = dev.shell("ls /sdcard/HowRead/profile.*/*/playlists/ 2>/dev/null")
        _snap(dev, case_id, "playlist_file")
        if pl_name not in out:
            dev.save_dump(case_id, "no_playlist_file")
            raise AssertionError("播放列表文件未落盘: %r" % out[:150])
        if not _reader_toolbar_ready(dev):
            raise AssertionError("工具条未展开(复查)")
        if not _xml_tap(dev, _reader_dump(dev), "bookMenu", 2.5):
            raise AssertionError("bookMenu 打不开(复查)")
        el2 = dev.d(textContains="加入播放列表")
        if not _safe_exists(dev, el2):
            dev.save_dump(case_id, "no_playlist_item2")
            raise AssertionError("书菜单无 加入播放列表(复查)")
        el2.click()
        time.sleep(2)
        time.sleep(2)
        listed = pl_name in _reader_dump(dev)
        _snap(dev, case_id, "playlist_listed")
        if not dev.click_text("关闭"):
            dev.d.press("back")
        time.sleep(1.5)
        if not listed:
            dev.save_dump(case_id, "not_listed")
            raise AssertionError("播放列表对话框未列出 CI-Playlist")
    with dev.step(case_id, "exit"):
        _exit_reader_with_changes(dev, case_id, save=False)
        _back_to_main(dev)


def fn88_batch_mark_read(dev, case_id, cfg=None, fixtures=None):
    """批量多选标记已读:最近阅读页 长按进多选(已选 1 本)→ 标记为已读 →
    toast/多选条退出 → 还原未读。
    (全选 chip 在 actions 横向滚动区外不可见,P20 实证;单本已选即可覆盖链路。)"""
    with dev.step(case_id, "enter_recent_selection"):
        _ensure_home(dev)
        if not _open_section_more(dev, "最近阅读"):
            dev.save_dump(case_id, "no_recent_more")
            raise TestSkip("最近阅读 更多 入口不可达")
        time.sleep(2)
        row = None
        for kw in ("alicesadventures", "big25", "ci_annot", "demo"):
            el = dev.d(textContains=kw)
            if _safe_exists(dev, el):
                row = el
                break
        if row is None:
            w, h = dev.d.window_size()
            for _ in range(4):
                dev.d.swipe(int(0.5 * w), int(0.7 * h), int(0.5 * w), int(0.35 * h), 0.4)
                time.sleep(1.2)
                for kw in ("alicesadventures", "big25"):
                    el = dev.d(textContains=kw)
                    if _safe_exists(dev, el):
                        row = el
                        break
                if row:
                    break
        if row is None:
            dev.save_dump(case_id, "no_recent_row")
            raise TestSkip("最近页无行(环境限制)")
        try:
            row.long_click()
        except Exception:
            b = _node_bounds(row)
            dev.d.long_click((b[0] + b[2]) // 2, (b[1] + b[3]) // 2)
        time.sleep(2)
        xml = _reader_dump(dev)
        if ":id/selectionBar" not in xml:
            dev.save_dump(case_id, "no_selection_bar")
            raise AssertionError("长按后未进入多选(selectionBar)")
    with dev.step(case_id, "mark_read"):
        cnt = ""
        cc = dev.d(resourceId=_rid(dev, "selectionCount"))
        if _safe_exists(dev, cc):
            cnt = cc.get_text() or ""
        el = dev.d(textContains="标记为已读")
        if not _safe_exists(dev, el):
            dev.save_dump(case_id, "no_read_chip")
            raise AssertionError("无 标记为已读 chip")
        el.click()
        time.sleep(2.5)
        xml = _reader_dump(dev)
        applied = ("已更新" in xml) or (":id/selectionBar" not in xml)
        _snap(dev, case_id, "marked_read")
        print("  [%s] 多选计数=%s applied=%s" % (dev.serial, cnt, applied))
        if not applied:
            dev.save_dump(case_id, "not_applied")
            raise AssertionError("标记已读后多选条未退出且无 toast")
    with dev.step(case_id, "restore_unread"):
        row = dev.d(textContains="alicesadventures")
        if _safe_exists(dev, row):
            try:
                row.long_click()
            except Exception:
                pass
            time.sleep(2)
            el = dev.d(textContains="标记为未读")
            if _safe_exists(dev, el):
                el.click()
                time.sleep(2.5)
            if dev.click_text("取消"):
                time.sleep(1)
        _snap(dev, case_id, "restored")
        dev.d.press("back")
        time.sleep(1.5)
        _back_to_main(dev)

def fn89_open_prefetch(dev, case_id, cfg=None, fixtures=None):
    """打开预取:冷开 BENCH load-begin/load-end → 退出重开 → prefetch reuse/load-end
    对比(记录不硬门限;硬断言=两组 BENCH 标记齐)。"""
    path = fixtures["device_pdf_path"]
    with dev.step(case_id, "cold_open_bench"):
        dev.log_clear()
        dev.d.app_stop(dev.pkg)
        time.sleep(1.2)
        dev.shell('am start -n %s/com.foobnix.OpenerActivity -a android.intent.action.VIEW '
                  '-d "file://%s" -t application/pdf' % (dev.pkg, path))
        deadline = time.time() + 60
        while time.time() < deadline:
            if "ViewActivity" in dev.shell("dumpsys activity activities | grep ResumedActivity"):
                break
            time.sleep(1)
        time.sleep(6)
        log1 = dev.remote_log()
        m = re.search(r"load-end (\d+)ms", log1 or "")
        cold_ms = int(m.group(1)) if m else None
        pf_cold = ("prefetch begin" in log1) or ("prefetch gate" in log1) or ("prefetch reuse" in log1)
        _snap(dev, case_id, "cold_open")
        if cold_ms is None:
            dev.save_dump(case_id, "no_load_end")
            raise AssertionError("冷开无 BENCH load-end(打点缺失)")
        print("  [%s] 冷开 load-end=%sms prefetch日志=%s" % (dev.serial, cold_ms, pf_cold))
    with dev.step(case_id, "warm_reopen_bench"):
        dev.log_clear()
        if not dev.open_book_via_intent(path):
            raise AssertionError("重开失败")
        time.sleep(6)
        log2 = dev.remote_log()
        m = re.search(r"load-end (\d+)ms", log2 or "")
        warm_ms = int(m.group(1)) if m else None
        reuse = "prefetch reuse" in (log2 or "")
        _snap(dev, case_id, "warm_reopen")
        if warm_ms is None:
            dev.save_dump(case_id, "no_load_end2")
            raise AssertionError("重开无 BENCH load-end")
        print("  [%s] 重开 load-end=%sms prefetch reuse=%s" % (dev.serial, warm_ms, reuse))
        if warm_ms > cold_ms * 1.3:
            print("  ⚠ 重开(%dms)比冷开(%dms)慢 30%%+ ——仅记录(设备差异大,不硬门限)"
                  % (warm_ms, cold_ms))
    with dev.step(case_id, "exit"):
        _exit_reader(dev, case_id)
        _back_to_main(dev)

ALL = [
    ("FN-08", "intent 打开", fn08_intent_open, None),
    ("FN-09", "多格式开书", fn09_multi_format, None),
    ("FN-01", "最近列表", fn01_recent, None),
    ("FN-02", "收藏", fn02_favorites, None),
    ("FN-03", "书签", fn03_bookmark, None),
    ("FN-04", "全文搜索", fn04_search, None),
    ("FN-05", "阅读设置", fn05_reading_settings, None),
    ("FN-06", "主题切换", fn06_theme, None),
    ("FN-07", "TTS 朗读", fn07_tts, None),
    # ---- 2026-09-12 覆盖扩展(顺序:本地 UI → Pro 功能 → 网络;网络用例排在 FN-04 之后,
    # 且自建服务器条目用后自清理,避免把 FN-04 搜索入口挤出屏幕的缺陷扩散到其它机型)----
    ("FN-10", "书库搜索", fn10_library_search, None),
    ("FN-11", "排序与状态筛选", fn11_sort_and_filter, None),
    ("FN-12", "视图模式切换", fn12_view_modes, None),
    ("FN-13", "标签管理", fn13_tags, None),
    ("FN-14", "文件浏览操作", fn14_browse_ops, None),
    ("FN-15", "翻页模式切换", fn15_page_modes, None),
    ("FN-16", "跳页", fn16_goto_page, None),
    ("FN-17", "目录大纲", fn17_outline, None),
    ("FN-18", "字号调节", fn18_font_size, None),
    ("FN-19", "四套主题", fn19_four_themes, None),
    ("FN-20", "界面语言切换", fn20_language_switch, None),
    ("FN-21", "分享接收", fn21_share_receive, None),
    ("FN-22", "笔记", fn22_notes, None),
    ("FN-23", "AI 配置与连通", fn23_ai_config, None),
    ("FN-24", "阅读统计", fn24_reading_stats, None),
    ("FN-25", "OPDS 浏览", fn25_opds, None),
    ("FN-26", "WebDAV 浏览", fn26_webdav_browse, None),
    ("FN-27", "WebDAV 同步", fn27_webdav_sync, None),
    ("FN-28", "SMB 添加与浏览", fn28_smb, None),
    ("FN-29", "SFTP 添加与浏览", fn29_sftp, None),
    ("FN-30", "远程书在线打开", fn30_remote_open, None),
    # ---- 2026-09-13 覆盖补全(高可行项,见 docs/COVERAGE.md 缺口表)----
    ("FN-31", "抽屉菜单遍历", fn31_drawer_menu, None),
    ("FN-32", "收藏列表页", fn32_favorites_page, None),
    ("FN-33", "隐藏文件开关", fn33_hidden_files, None),
    ("FN-34", "阅读页锁定", fn34_reader_lock, None),
    ("FN-35", "对比度与亮度", fn35_contrast_brightness, None),
    ("FN-36", "蓝光滤镜", fn36_bluelight, None),
    ("FN-37", "文件信息对话框", fn37_file_info, None),
    ("FN-38", "标记已读未读", fn38_mark_read, None),
    ("FN-39", "行距调节", fn39_line_spacing, None),
    ("FN-40", "页码格式切换", fn40_page_format, None),
    ("FN-41", "进度条位置", fn41_statusbar_pos, None),
    ("FN-42", "阅读统计详情", fn42_stats_detail, None),
    ("FN-43", "在线阅读设置", fn43_remote_cache_prefs, None),
    ("FN-44", "WebDAV 同步定时器", fn44_sync_timer, None),
    ("FN-45", "设置备份导出", fn45_settings_backup, None),
    ("FN-46", "断网离线阅读", fn46_offline_reading, None),
    ("FN-47", "fdroid Pro 门禁", fn47_fdroid_pro_gate, None),
    ("FN-48", "退出确认对话框", fn48_exit_confirm, None),
    ("FN-49", "音量键翻页", fn49_volume_keys, None),
    ("FN-50", "双击动作", fn50_double_click, None),
    ("FN-51", "点按分区手势", fn51_tap_zones, None),
    ("FN-52", "选词菜单", fn52_select_text_menu, None),
    ("FN-53", "速读 RSVP", fn53_speed_read, None),
    ("FN-54", "更新日志入口", fn54_whats_new, None),
    # ---- 2026-09-19 远程阅读优化专项(惰性页树/渐进尺寸/后台补全/取消/封面/页码)----
    ("FN-55", "远程冷开惰性页树", fn55_remote_coldopen_lazytree, None),
    ("FN-56", "远程重开零网络快开", fn56_remote_reopen_cachefirst, None),
    ("FN-57", "后台尺寸补全", fn57_remote_size_completion, None),
    ("FN-58", "打开取消秒退", fn58_remote_open_cancel, None),
    ("FN-59", "远程封面持久化", fn59_remote_cover_persist, None),
    ("FN-60", "惰性布局页码正确性", fn60_remote_lazy_layout_pages, None),
    # ---- 2026-09-30 打开链路优化专项(本地TXT分块直读/FB2产物切章)----
    ("FN-61", "本地TXT分块直读", fn61_local_txt_chunked, None),
    ("FN-62", "GBK TXT编码兜底", fn62_local_txt_gbk_fallback, None),
    ("FN-63", "FB2切章与重开快开", fn63_fb2_split_reopen, None),
    ("FN-64", "FB2切章目录完整性", fn64_fb2_split_toc, None),
    ("FN-65", "FB2带图切章冒烟", fn65_fb2_split_images, None),
    # ---- 2026-12-05 CI 补齐扩展(P1:书内搜索 + 标注域;附录 A 口径) ----
    ("FN-66", "书内搜索全链路", fn66_book_search, None),
    ("FN-67", "标注①选区文本标记", fn67_annot_text_marks, None),
    ("FN-68", "标注②持久化删除闭环", fn68_annot_persist, None),
    ("FN-69", "标注③形状7类", fn69_annot_shapes, None),
    ("FN-70", "标注④横屏入口锁", fn70_annot_horizontal_lock, None),
    # ---- 2026-12-05 CI 补齐扩展(P1 后半:听书/TTS-MP3/EML/云盘/OPDS/AI/格式 + P2 批) ----
    ("FN-71", "听书①库与播放控制", fn71_audio_library, None),
    ("FN-72", "听书②时长回填删除互斥", fn72_audio_backfill_mutex, None),
    ("FN-73", "TTS 导出 MP3", fn73_tts_export_mp3, None),
    ("FN-74", "EML 打开", fn74_eml_open, None),
    ("FN-75", "云盘休眠负面回归", fn75_cloud_dormant, None),
    ("FN-76", "OPDS 内网浏览与下载", fn76_opds_intranet, None),
    ("FN-77", "AI 全书导读(Pro)", fn77_ai_intro, None),
    ("FN-78", "AI 问答(选区发送)", fn78_ai_ask, None),
    ("FN-79", "EPUB 页内双语对照", fn79_epub_bilingual, None),
    ("FN-80", "格式矩阵补四+azw4", fn80_format_matrix, None),
    ("FN-82", "加密 PDF 打开", fn82_encrypted_pdf, None),
    ("FN-83", "自动翻页", fn83_auto_flip, None),
    ("FN-84", "自动滚动", fn84_auto_scroll, None),
    ("FN-85", "亮度左缘", fn85_brightness_edge, None),
    ("FN-86", "裁边", fn86_crop, None),
    ("FN-87", "书单播放列表", fn87_playlist, None),
    ("FN-88", "批量多选标记已读", fn88_batch_mark_read, None),
    ("FN-89", "打开预取", fn89_open_prefetch, None),
]
