# MULTI_PLATFORM.md — HowRead 多平台代码结构方案（2026-12 现状刷新）

发布矩阵：**手机端（Android / HarmonyOS / iOS 预留）+ 桌面端（Desktop-Qt 主力 / Desktop Compose）**，Android 按商店分为 `pro`（Google Play/官网）、`fdroid`（纯净开源）、`huawei`（华为 AppGallery）三个现行渠道（`xiaomi` 预留；旧 `howread` flavor 已于 2026-09-09 删除）。

> 最近刷新：2026-12-03（与 `BRAND.md`、`D:\zcode\HowRead\AGENTS.md` 及仓库各平台真源对齐）。

---

## 1. 平台 → 商店 划分（总览）

```
                     L0 共享原生引擎（仓库根共享层）
              C/C++：MuPDF 1.23.7 单一源码树 + djvu/hqx/lame/mobi/libsmb2…
              Builder/mupdf-1.23.7  →  prebuilt/ 各端预编译产物
                     ▲ 薄胶水层（每平台各写各的，只做绑定不写业务）
        ┌────────────┼──────────────┬──────────────┬──────────────┐
   android(JNI)  harmony(NAPI)  desktop-qt(C++) desktop(JNI)    ios(预留)
    Builder/jni   mupdf_napi    engine-bridge   mupdf_java64    Swift/C
        └────────────┴──────────────┴──────────────┴──────────────┘
     业务逻辑 + UI 各端原生（鸿蒙 ArkTS / 桌面 C++ Qt & Compose / 安卓 Java）
        ┌────────────┴──────────────┐
   android 三现行渠道               harmony=华为 Pro / desktop-qt=Win(MXE)&Qt6
   pro | fdroid | huawei (+xiaomi)  (ios 预留)
   + admobAds / hmsAds / noAds
```

## 2. 代码目录（现状）

```
LibreraReader/                          ← 单仓库（git 根）
│
├─ android/                             [平台] 安卓 Gradle 工程（原仓库根，2026-09-02 下沉）
│   ├─ settings.gradle.kts              含 :Builder → projectDir=../Builder
│   ├─ gradlew gradle/ app/ libDepFree/ libDepPro/ libReflow/
│   ├─ fastlane/                        Play 商店元数据（纯安卓）
│   ├─ signing/                         howread.keystore / debug.keystore / signing.properties（不入库，NFS 共用）
│   └─ app/src/
│       ├─ main/                        [广告/GMS 无关] 平台共享代码
│       ├─ pro/                         flavor=pro（Play/官网旗舰，广告休眠 + IAP 桩）
│       ├─ fdroid/                      flavor=fdroid（GMS-free、零广告、无 IAP）
│       ├─ huawei/                      flavor=huawei（AppGallery，含 agconnect-services.json）
│       ├─ xiaomi/                      预留渠道占位
│       └─ admobAds/ hmsAds/ noAds/     三组互斥广告+计费源集
├─ harmony/                             [平台] 鸿蒙 NEXT 工程（API 24；AppScope + entry + NAPI）
├─ desktop-qt/                          [平台·主力] C++17 + Qt5/Qt6 桌面端（engine-bridge + app + qtprobe + build-mxe）
├─ desktop/                             [平台] Kotlin + Compose Desktop（engine + core + app + launcher + scripts）
├─ ios/                                 [平台·预留] 未来 iOS（README + VERSION_PLACEHOLDER）
│
├─ Builder/                             [共享 L0] 引擎源码 + JNI 胶水 + libsmb2（harmony/desktop 共享引用）
├─ prebuilt/                            [共享 L0 产物] native/(安卓4ABI) harmony/(2ABI+net) windows/ linux/ gradle 离线种子
├─ scripts/                             [共享工具] 离线构建种子等脚本
├─ store/                               [发布] 按平台/商店的上架清单
├─ ci/                                  [测试/CI] autotest/(安卓) + autotest-hmos/(鸿蒙)
├─ docs/                                [官网] Jekyll 营销站（与代码文档隔离）
├─ README.md CHANGES.md LICENSE.txt logo.jpg VERSION
└─ MULTI_PLATFORM.md                    本文档
```

历史清理记录（2026-09-02）：已删除 KMP 试验种子（`composeApp/ shared/ iosApp/`）、原 `platform/` 占位目录、死代码 Google Drive 同步（`GFile` / 14 个 `com/google/**` 假类 / `src/gmsStubs` / `SynctornizatoinWorker` / `GoogleDriveFragment2`）与 5 个上游遗留 UI flavor（`pdf_classic/ebooka/pdf_v2/tts_reader/epub_reader`），`main` 保持零 GMS / 零 Google 类型。

### Android 广告与计费分层
- 广告接口（`main`，零依赖）：`com.foobnix.ads.AdsProvider` + `RewardListener`；`ADS` 为纯门面。
- 计费接口（`main`，零依赖）：`mobi.librera.libgoogle.BillingManager` → 按渠道分派 `BillingDelegate`。
- 三组互斥源集（同 FQCN `AdsProviderFactory` / `BillingDelegateFactory`，每包只编一组）：
  - `src/admobAds`（`pro`）：`AdMobAdsProvider`（默认广告位留空=休眠，经 `android/signing/signing.properties` 配 `pro_admob*` 启用）+ `StubBillingDelegate`（`IapStub.UNLOCKED || AppSP.iapProUnlocked`）；
  - `src/hmsAds`（`huawei`）：`HuaweiAdsProvider`（`hw_*` 测试位，上架前必换真实位或删除）+ `HuaweiBillingDelegate`（真实 HMS IAP，商品 ID `howread_pro_unlock`，透明 `IapPurchaseActivity` 承接回环；Manifest 移除 `AGConnectInitializeProvider`）；
  - `src/noAds`（`fdroid`）：`NoAdsProvider` + `StubBillingDelegate`（恒未解锁），APK 零广告/零 GMS 类。

## 3. 构建命令（Ubuntu 构建服务器，禁止 Windows 侧构建安卓/鸿蒙/MXE）

```bash
# Android 全量 6 任务（3 flavor × debug/release = 30 APKs；版本真源 android/app/gradle.properties）：
ssh -i C:\Users\lee\.ssh\id_ed25519 lee@<BUILD_HOST> "source ~/.bashrc && cd /docker/opt/librera/LibreraReader/android && ./gradlew assembleProDebug assembleFdroidDebug assembleHuaweiDebug assembleProRelease assembleFdroidRelease assembleHuaweiRelease --console=plain"

# HarmonyOS（仅出 Pro，同时产出 debug + release × arm64 + x86_64；版本真源 harmony/AppScope/app.json5）：
ssh -i C:\Users\lee\.ssh\id_ed25519 lee@<BUILD_HOST> "source ~/.bashrc && bash /docker/opt/librera/LibreraReader/harmony/build_hap_all.sh pro"

# Desktop-Qt（C++17 + Qt5.15 MXE 静态交叉编译；版本真源 desktop-qt/VERSION）：
#   输出 desktop-qt/build-mxe/HowReadQt.exe + mupdfqt64.dll（本机亦支持 Qt6 MinGW）

# Desktop Compose（Kotlin + Compose Desktop；版本真源 desktop/VERSION）：
#   bash desktop/scripts/build_engine_cmake.sh all && cd desktop && ./gradlew :app:dist
```

## 4. 商店 × 变现 / 广告矩阵

| 平台 | 商店 / 形态 | 代码位置 / flavor | 广告与计费方案 | 关键要求 |
|---|---|---|---|---|
| Android | F-Droid | `android/` flavor `fdroid` | 零广告（`NoAdsProvider`）、无 IAP、无 Pro | 全开源依赖、零 GMS/广告类、`scan_apk_ads.py` 闸门 |
| Android | Google Play / 官网 | `android/` flavor `pro` | AdMob（`src/admobAds`，默认休眠）+ `StubBillingDelegate` | DATA SAFETY/隐私页；Play Billing 接入前保持门控 |
| Android | 华为 AppGallery | `android/` flavor `huawei` | 华为 Ads（`src/hmsAds`）+ 真实 HMS IAP（`howread_pro_unlock`） | 无 GMS；同 `pro` 包名；上架前将测试广告位换正式位或删除 |
| Android | 小米 | [预留] `src/xiaomi` | 待定（独立源集） | 备案/隐私/加固重签 |
| HarmonyOS | 华为应用市场 | `harmony/`（Pro-only） | 华为 IAP（`howread_pro_unlock`）+ 华为广告（默认空=静默） | AGC Profile；v0.9.69 已完成上架接入，待 AGC 正式位配置 |
| Desktop | Windows / 跨平台（主力） | `desktop-qt/` | 无广告；Pro 不锁 | MXE 静态 Qt5.15 / Qt6 双兼容，单目录便携分发 |
| Desktop | Windows（JVM 线） | `desktop/` | 无广告；Pro 不锁 | Compose Desktop + 自带 JRE 便携包 |
| iOS | App Store | [预留] `ios/` | 待定 | 占位状态，尚未立项编码 |

## 5. 各端现状速览（2026-12-03）

- **Android（`android/`）**：版本 **`1.3.22 / versionCode 7357`**；三现行渠道（`pro`/`fdroid`/`huawei`）+ `xiaomi` 预留；`prebuilt/native/mupdf-1.23.7/*/libMuPDF.so` 已含 `fb2-chunk` / `txt-chunk` / `mobi-chunk` 原生分块支持。
- **HarmonyOS（`harmony/`）**：版本 **`0.9.71 / versionCode 223`**；NEXT API 24；**40 个 ArkTS 文件** + **50 个 NAPI 导出函数**（`mupdf_napi.cpp` 40 + `remote_net_napi.cpp` 10）；Pro-only 出包；已具备独立最近/珍藏/书签笔记页、章节锚同步、远程三协议、AI 与双语、华为 IAP+静默广告。
- **Desktop-Qt（`desktop-qt/`）**：版本 **`1.15.13`**；C++17 + Qt5/Qt6；主力桌面端，书库/阅读/块缓存/三协议远程+OPDS/AI/TTS/StarDict/章节锚跨端同步已落地。
- **Desktop Compose（`desktop/`）**：版本 **`0.58.0`**；Kotlin + Compose Desktop；已完结 M0~M6 与三批次安卓对齐适配。
- **iOS（`ios/`）**：预留占位，无业务代码。

## 6. 构建环境与 CI

- 构建服务器：主 `192.168.50.111`（Ubuntu 26.04.1 LTS，当前离线时无缝切换备用机 `192.168.50.104`，同 Ubuntu 26.04.1 LTS、同 `/docker` NFS）；Gradle 用户目录按机独立于 `/docker/opt/gradle/<50111|50104>`。
- 签名配置：Android 统一在 `android/signing/`（不入库、NFS 共用）；HarmonyOS 在 `harmony/signing/`（不入库）。
- 自动测试与合规门禁：
  - `ci/autotest/`：Android 真机/AVD 黑盒回归（`devices.json` 维护 `pro`/`fdroid`/`huawei` 包名真源）；
  - `ci/autotest-hmos/`：HarmonyOS Pro 模拟器/真机门禁（L0/L1/L2，依赖 `TestLog.ets`）；
  - `Z:\opt\librera\bench\scan_apk_ads.py`：F-Droid 零广告/零 GMS 字节扫描闸门。

## 7. 迁移历史（2026-09-02 已完成，勿再执行）
原"仓库根=安卓工程"已整体迁入 `android/`（gradle 根 = `android/`）。要点备忘：
- `app/build.gradle` jniLibs 用 `${rootDir}/../prebuilt/native/...`；
- `settings.gradle.kts` 中 `:Builder` 的 `projectDir=../Builder`；
- `Builder/` `prebuilt/` `scripts/` 留在仓库根供多平台共享；
- 签名目录已于 2026-09-28 从用户级 `~/.gradle` 统一迁至 `android/signing/`；工作区规格文件现位于本机 `D:\zcode\HowRead\AGENTS.md`（历史路径曾为 `Z:\opt\zcode\AGENTS.md`）。

## 8. 明确不做
Flutter/KMP 大重写、CloudRail 复活、多端 UI 强行统一框架。
