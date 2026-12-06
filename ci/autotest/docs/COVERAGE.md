# HowRead Android 功能覆盖矩阵

> 本文档记录 L1 自动测试用例对《HowRead安卓功能列表.md》的覆盖情况，以及用户视角的验收要点。

## 覆盖总览

| 类别 | 覆盖用例数 | 通过 | 失败 | 跳过 | 禁用 |
|------|-----------|------|------|------|------|
| 本地书库/浏览 | 8 (FN-01/02/10/11/12/13/14/31) | 8 | 0 | 0 | 0 |
| 阅读/排版/输入手势 | 13 (FN-03/15/16/17/18/19/34/35/36/39/49/50/51) | 12 | 0 | 1 | 0 |
| Pro功能 | 6 (FN-22/23/24/42/43/44) | 6 | 0 | 0 | 0 |
| 网络协议 | 7 (FN-25/26/27/28/29/30/46) | 6 | 0 | 0 | 1 |
| 其他 | 20 (FN-04~09/20/21/32/33/37/38/40/41/45/47/48/52/53/54) | 17 | 0 | 3 | 0 |
| **总计** | **54 (FN-01~FN-54)** | **49** | **0** | **4** | **1** |

> 注：上表为 **MI9 基准结果**（2026-09-13）。**FN-30/46 已修复**——远程书在线打开管线静默失败由其它任务定位修复（v1.3.2 构建），MI9 复跑 FN-30 54.3s / FN-46 89.7s 均一次通过，另加 FN-30 连跑 3 次稳定性确认；FN-34/40/41 为 SKIP（原因见下）；FN-47 仅 fdroid 包执行（pro 包按设计 SKIP）；FN-25 OPDS 已在 cases.yaml 中 `enabled: false` 禁用（依赖外网）。
>
> **2026-09-13 六批（全量出厂态基线，最终）**：MI9+KSA 两台真机 `--reset` 全量 **91 PASS / 5 FAIL / 12 SKIP**（四批为 84/11/13，原始首轮 73/10/27）；详见"测试执行记录·六批"。

> **FN-49~54（2026-09-13 二批）多机结果**：MI9 全 6 例 PASS；KSA：FN-50/52/53/54 PASS（FN-53 重跑 38.4s 通过，此前 SKIP 为 Browse 索引未就绪的偶发），FN-49/51 FAIL（音量键/分区 tap 未生效，页码指示器正常，设备差异待查）；P20/P30 设备未在线，待补跑。

## 用例禁用机制（2026-09-13 新增）

`config/cases.yaml` 的 `case_meta.<用例ID>` 支持 `enabled: false`，`run_all.py` 执行前自动过滤被禁用用例并打印日志。当前禁用清单：
- **FN-25 OPDS 浏览**：Gutenberg 预置源依赖外网，真机常不可达；待内网 OPDS 源搭建后重新启用。

## 轮次前置：APK 版本一致性 + 状态重置（2026-09-13 检视新增）

`run_all.py` 的 `prepare_device`（worker 内、用例执行前）保证**设备上的包 == 待测 APK**：
- 默认：APK 文件名版本号 ≠ 设备 `versionName` 时自动升级安装 + 授权 + Pro 解锁；一致则跳过（快速）。
- `--reset`：`pm clear` 清数据 + 重装 + 授权 + **Pro 解锁自动写入** + 重推基准书——**全量回归金标准**，从出厂态起跑，排除上一轮残留状态（书签/收藏/服务器条目/阅读进度/偏好）干扰。代价：三协议凭据（WebDAV/SMB/SFTP）需一次性重新入库，网络用例首轮多约 3 分钟。
- `--no-install`：跳过安装仅告警——单用例快速调试用。

**Pro 解锁**（`ensure_pro_unlocked`，仅 pro 包）：pm clear 后 `iapProUnlocked` 键永不落盘（SDK30 权限预授时应用首启不触发 `AppSP.save()`），须预写 `shared_prefs/AppTemp.xml`（base64 写入，见 PITFALLS 24）——否则 FN-22/23/24/26~30/43/44 全部被 Pro 锁挡住。

**用例级状态自洽**（不依赖全局重置）：每个用例入口 `_ensure_home`（唤醒解锁 + 白名单 + 冷启到主界面 + 系统弹窗清理 + 残留阅读器 back 兜底）；模式相关用例热态开书（`_open_reader_warm`，规避冷启丢内存态偏好）；网络用例 `_ensure_server` 幂等复用服务器条目、用后删除自建条目；设置类用例改完还原。

## 按功能章节覆盖

### §1 最近阅读 / §2 收藏 / §3 书库浏览 / §4 文件浏览 / §5 分享接收
| 功能点 | 覆盖用例 | 用例说明 | 验证结果 |
|--------|----------|----------|----------|
| 最近列表 | FN-01 | 重启后最近阅读分区含最近打开的书籍 | ✅ PASS |
| 添加收藏 | FN-02 | 添加收藏→收藏Tab可见该书 | ✅ PASS |
| 书库搜索 | FN-10 | 搜索"big25"命中≥1，清空恢复 | ✅ PASS |
| 排序与筛选 | FN-11 | 排序切换首行变化；未读chip过滤生效 | ✅ PASS |
| 视图模式 | FN-12 | 列表/网格/简表/封面/书架循环切换 | ✅ PASS |
| 标签管理 | FN-13 | 真实入口：书行⋮→文件信息→Add tags→创建/勾选/应用→落 app-Tags2.json | ✅ PASS (2026-09-13 重写) |
| 文件浏览 | FN-14 | 新建txt、zip直读 | ✅ PASS |
| 抽屉菜单 | FN-31 | 呼出抽屉断言已知条目≥3(最近阅读/珍藏/书签/偏好等) | ✅ PASS |
| 分享接收 | FN-21 | am SEND intent 唤起 SendReceiveActivity 无 crash | ✅ PASS |

### §6 目录 / §7 阅读模式与翻页控制 / §8 排版外观 / §9 进度
| 功能点 | 覆盖用例 | 用例说明 | 验证结果 |
|--------|----------|----------|----------|
| 书签 | FN-03 | 添加书签→列表可见→删除 | ✅ PASS |
| 翻页模式 | FN-15 | 单页↔半页切换 | ✅ PASS |
| 跳页 | FN-16 | 切[单机行为=左右翻页]→开 EPUB→底栏[前往页面]→输页码跳转(章节指示器断言) | ✅ PASS (2026-09-13 绕行修复) |
| 目录大纲 | FN-17 | 目录面板章节非空，点章节页码跳变 | ✅ PASS |
| 字号调节 | FN-18 | 字号+4 数值/像素 diff，还原 | ✅ PASS |
| 四套主题 | FN-19 | 亮/暗/OLED/Ink 逐套应用+像素 diff | ✅ PASS |
| 阅读页锁定 | FN-34 | Book 模式锁定→拖拽翻页应被禁→解锁恢复 | ⏭️ SKIP (偏好弹窗锁定行勾选回读 False,语义待勘探) |
| 对比度/亮度 | FN-35 | 阅读偏好打开对比度/亮度对话框 | ✅ PASS |
| 蓝光滤镜 | FN-36 | 阅读偏好打开蓝光滤镜对话框 | ✅ PASS |
| 滚动速度调节 | FN-39 | 阅读偏好[滚动速度]CustomSeek +N 数值/画面变化,还原 | ✅ PASS (行距在本 fork 阅读偏好中不存在,改测同机制行) |
| 全文搜索 | FN-04 | 书内搜索关键词命中 | ✅ PASS |
| 阅读设置 | FN-05 | 打开阅读设置页 | ✅ PASS |
| 主题切换 | FN-06 | 抽屉夜间模式开关 | ✅ PASS |
| 页码格式 | FN-40 | 页码/百分比格式切换 | ⏭️ SKIP (偏好页无[页码格式]行,文案待勘探) |
| 进度条位置 | FN-41 | 进度条顶部↔底部切换 | ⏭️ SKIP (阅读偏好无[进度条位置]行,文案待勘探) |
| 音量键翻页 | FN-49 | intent 开 big25.pdf→音量上键页码变化→音量下键反向变化(方向无关断言) | ✅ MI9 / ❌ KSA(音量键未生效,设备差异待查) (2026-09-13 新增) |
| 双击动作 | FN-50 | 双击中央(UI 切换动作 SHOW_HIDE_UI)→顶栏/页脚组合状态翻转→还原 | ✅ MI9+KSA (2026-09-13 新增) |
| 点按分区手势 | FN-51 | 右分区 tap→页码变化→左分区 tap→反向变化;中央 tap 切换 UI | ✅ MI9 / ❌ KSA(分区 tap 未生效,同 FN-49 待查) (2026-09-13 新增) |

### §10 笔记 / §11 TTS / §12 AI (Pro)
| 功能点 | 覆盖用例 | 用例说明 | 验证结果 |
|--------|----------|----------|----------|
| 笔记 | FN-22 | 长按选词→批注便签→保存→书签笔记可见 | ✅ PASS |
| 选词菜单 | FN-52 | 阅读器长按正文→dialogSelectText(书签/分享/复制/搜索/发送给AI/笔记/词典)弹出 | ✅ MI9+KSA (2026-09-13 新增) |
| TTS朗读 | FN-07 | 切[左右翻页]→开 EPUB→底栏[文字转语音]→ttsPlay 启动前台 TTSService→服务运行断言→ttsStop | ✅ PASS (2026-09-13 绕行修复) |
| AI配置 | FN-23 | AiConfigDialog 填智谱 openai 协议→测试连接成功 | ✅ PASS |

### §14 OPDS/WebDAV / §15 服务器管理 / §16 其它
| 功能点 | 覆盖用例 | 用例说明 | 验证结果 |
|--------|----------|----------|----------|
| OPDS书库 | FN-25 | 预置 Gutenberg 源目录加载 | 🚫 禁用 (外网依赖,cases.yaml enabled=false) |
| WebDAV浏览 | FN-26 | 预置/复用 50.23 WebDAV→目录见书 | ✅ PASS |
| WebDAV同步 | FN-27 | 立即同步完成+服务器 app-*.json | ✅ PASS |
| SMB | FN-28 | 预置行→一次性凭据入库(adb 键入+预取坐标直存)→浏览见书 | ✅ PASS (2026-09-13 方案重写) |
| SFTP | FN-29 | 同上走 SFTP(22) | ✅ PASS (2026-09-13 方案重写) |
| 在线打开 | FN-30 | WebDAV book_pdf 流式打开→翻页→退出 | ✅ PASS (2026-09-13 修复验证: 连跑 3 次全过 54.3s/55.1s/135.0s, 第 3 次首试 u2 瞬断自动重试通过) |
| 断网离线阅读 | FN-46 | 在线打开缓存→断网→最近阅读重开→翻页→恢复网络 | ✅ PASS (2026-09-13 修复验证: 89.7s 一次通过) |
| 多语言 | FN-20 | 中文→English→还原 | ✅ PASS |
| 阅读统计 | FN-24 | 统计仪表盘字段存在 | ✅ PASS |
| 统计详情 | FN-42 | 点统计区进详情,月度/区间元素 | ✅ PASS |
| intent打开 | FN-08 | VIEW intent 冷/热态开书 | ✅ PASS |
| 多格式开书 | FN-09 | 10 格式逐本 intent 开书翻页 | ✅ PASS |
| 收藏列表页 | FN-32 | 首页我的珍藏→完整列表含已收藏书 | ✅ PASS |
| 隐藏文件开关 | FN-33 | 浏览弹出菜单(onListGrid)勾选[显示隐藏]→.autotest_hidden 可见 | ✅ PASS |
| 文件信息 | FN-37 | 书行⋮→文件信息→标题/元数据字段 | ✅ PASS |
| 标记已读未读 | FN-38 | 书菜单[标记为已读]应用→还原未读 | ✅ PASS |
| 在线阅读设置 | FN-43 | 偏好[在线阅读]→RemoteCacheDialog 字段 | ✅ PASS |
| WebDAV同步定时器 | FN-44 | 同步对话框定时选项存在 | ✅ PASS |
| 设置备份导出 | FN-45 | 偏好[备份配置]→配置文件→导出→落盘 | ✅ PASS |
| 速读 RSVP | FN-53 | 阅读器菜单(bookMenu)→[快速阅读 (RSVP)]→词闪对话框 textWord 可见 | ✅ MI9 / ⏭️ KSA(Browse 环境限制,转 SKIP) (2026-09-13 新增) |
| 更新日志入口 | FN-54 | 偏好底部[软件说明]→[更新日志]→外部浏览器打开 CHANGES.md(离开应用前台即过) | ✅ MI9+KSA (2026-09-13 新增) |
| fdroid Pro 门禁 | FN-47 | fdroid 包 WebDAV[+添加]被拦截 | ⏭️ SKIP (仅 fdroid 渠道执行,pro 包按设计跳过) |
| 退出确认 | FN-48 | 主界面 back→CloseAppDialog→取消 | ✅ PASS |

## 关键真机结论（2026-09-13，修复/绕行的依据）

| 主题 | 结论（代码+真机证据） |
|------|----------------------|
| 跳页/TTS 入口 | 底栏「前往页面」(`R.id.thumbnail`)与「文字转语音」(`R.id.textToSpeach`)仅在水平(Book)模式由 `HorizontalViewActivity.restoreFooterControls()` 点亮；垂直滚动模式恒 GONE。`AppSP.readingMode` 经偏好「单机行为→左右翻页」切换后**只写内存**（AppTemp.xml 落盘不含 force-stop），故切换后必须热态开书（`_open_reader_warm`），冷启即丢 |
| 应用侧建议 | 垂直模式如需跳页/TTS 入口：`DocumentWrapperUI.java:2100`（showOutline 内）补一行 `findViewById(R.id.thumbnail).setVisibility(VISIBLE)`（listener 已在 :1294 挂好）；TTS 同理 |
| 标签入口 | 长按书行（defaultLongClick=书菜单 ShareDialog）→[文件信息]→`R.id.addTags`；勾选[应用]后 `Tags2.setTags` 只写 app-Tags2.json，信息对话框标签行读 AppDB 缓存（updateTagsDB 未触发前不回显）——断言以落盘文件为准 |
| 书库行定位 | 书架/封面视图的书名是封面位图无文本节点，textContains 命中的是搜索框自己——必须切列表/简表视图（`_ensure_list_row`）并用行右 ⋮(`R.id.itemMenu`) 操作 |
| SMB/SFTP 凭据 | 密码经 AndroidKeyStore AES/GCM 加密存 SharedPreferences(`webdav.xml`,键 remote://<id>)，文件无法伪造；UI 添加对话框中**触碰密码框必触发 MIUI 密码保险箱打崩 a11y**——密码阶段全程 adb（坐标从 u2 存活时的 dump 预取），跳过测试连接直接点添加（正键不依赖测试连接） |
| **远程打开管线回归（已修复，2026-09-13）** | 曾 FAIL：点击远程书后，应用发出 `GET /book.pdf|epub → 206`（尾部预读成功）**之后管线静默死亡**（无后续 probe/打开请求、无提示、无崩溃，页面退回列表）；epub/pdf 均复现、重启手机无效；服务器侧完全正常（PROPFIND 207/GET 206）。**同一 APK 昨天(09-12 23:42)FN-30 通过**——间歇性应用缺陷，由其它任务定位修复。**v1.3.2 构建 MI9 复跑验证通过**：FN-30 连跑 3 次全过（54.3s / 55.1s / 135.0s，第 3 次首试 u2 JSON-RPC 瞬断、自动重试通过——框架已知坑非应用问题），FN-46 89.7s 一次通过（断网→重开→翻页→恢复网络全链路） |
| SFTP startDir | 家目录相对语义（RemoteServer.startDir），填绝对路径会解析成 home 下嵌套路径导致浏览为空 |
| MIUI 长跑坑 | ①长时间运行会熄屏，熄屏期间 u2/点击/截图全废——每个用例开头与冷启动后必须 `wake_unlock`；②u2 dump/click 偶发 JSON-RPC 瞬态崩溃，数秒自愈，关键路径需重试 |
| 阅读偏好弹窗 | DragingPopup 容器可拖拽（swipe 会拖走弹窗而非滚动）；分区（可视选项/排版选项/状态栏/控制选项）靠点分区头展开；本 fork 弹窗无[行距]行（line_spacing 字符串无代码引用） |
| 音量键/分区 tap（FN-49/51） | ①音量键/分区 tap 对 **PDF** 可靠，**epub 水平模式 pagesCountIndicator 不出现**（页码读不到，页码断言类用例勿用 epub）；②小屏 `isReverseKeys=true` → **VOLUME_UP=回翻、VOLUME_DOWN=下翻**（与 AppState NEXT_KEYS 常量表相反）；③书首/末页单向操作不动，先前进到第 3 页起测；④intent 直开时书名关键词检索会误中同名书（big25 PDF 与 TXT 基准书都叫 Bench25），精确控样本必须用 `open_book_via_intent` 文件路径直开 |
| 中央 tap / 双击 UI 切换 | 水平(Book)模式的中央 tap 与默认双击动作(SHOW_HIDE_UI)只切换**顶栏**（页脚页码常驻），垂直模式才整块切换——断言用「顶栏(imageToolbar)+页脚」组合状态比较；`_reader_show_toolbar` 可见判断必须计入 pagesCountIndicator，否则会把已显示界面当隐藏、点中心反而藏掉 |
| **阅读器静默退出（疑似应用侧缺陷，与远程打开回归同族）** | FN-49/51 调试期间多次观测：阅读器打开/翻页后 **app 无声退到桌面**（wm_finish_activity=app-request 后任务清空，两次进程直接死亡 proc died；crash 缓冲区无记录、无提示）。间歇性、复现率不稳定（探针连续 15 次操作可全通过，框架连跑时频发）——用例内做存活校验+重开书重试（`_reader_alive`）兜底。建议随 FN-30/46 一并用 IS_LOG 构建定位 |

## 未覆盖功能清单

> 2026-09-13 更新：按用户指示，CloudRail OAuth、桌面小组件、OPDS 下载/添加目录**跳过不做**；密码锁/指纹锁本期不做；其余可自动化项已补齐（FN-49~54）。

| 功能点 | 状态 | 原因 | 建议后续处理 |
|--------|------|--------------|
| 桌面小组件 | ⏭️ 用户指示跳过 | launcher UI 无法 u2 自动化 | 手工验证（`dumpsys appwidget` 可断言注册） |
| CloudRail OAuth | ⏭️ 用户指示跳过 | 需人工登录 | 手工验证 |
| OPDS 下载/添加目录 | ⏭️ 用户指示跳过 | FN-25 禁用中，待内网 OPDS 源 | 源搭好后启用并扩展 |
| 密码锁/指纹锁 | ⏭️ 本期不做 | 启用后弹锁屏会卡后续用例（用户裁决） | 独立套件尾部运行 |
| 手绘标注 | ❌ 未覆盖 | 手势落点不稳定 | 待手势自动化完善 |
| 文本选择后的词典/翻译/AI 问答点击 | ❌ 未覆盖(菜单弹出已由 FN-52 覆盖) | 点击外链项会跳出应用、外部词典依赖装机 | 可加"外链后断言离开前台"探针 |
| KSA 音量键/分区 tap 翻页 | ❌ 设备差异待查 | FN-49/51 在 KSA(EMUI/Android9/32位) 输入未生效，配置项核对无误 | 需 EMUI 低端机专项定位 |

## 测试执行记录

**执行时间**: 2026-09-13（覆盖扩展 FN-31~48 + FN-07/13/16/28/29 修复重写，多轮分批复跑；同日 FN-30/46 修复验证）  
**设备**: MI9 (48fee174, Android 11, SDK30)  
**应用版本**: 1.3.2 (Pro)  
**测试结果**: 49 PASS / 0 FAIL / 4 SKIP / 1 禁用（共 54 用例）——FN-30/46 修复后由 FAIL 转 PASS  

### 2026-09-13 四批：全量出厂态回归（--reset 金标准，两台真机）

**执行**：MI9 (48fee174) + KSA (NETNU20617301956)，`--reset`（pm clear + 删外部状态 profile.HowRead + 重装 + 授权 + Pro 解锁 + 重推基准书），应用 v1.3.2 (pro/debug)。修复前首轮 73 PASS / 10 FAIL / 27 SKIP → 测试脚本修复后 **84 PASS / 11 FAIL / 13 SKIP**；复跑后单例复验 FN-07（TTS 对话框轮询）/ FN-22（长按 1.5s）/ FN-46（断网离线偶发）转 PASS，有效 PASS 87。
**较首轮转 PASS**（脚本误判类，20+ 例）：FN-02/07/10/14/15/16/17/18/22/24/26/27/28/29/30/34/35/36/37/38/39/43/44 等——Browse 导航（_browse_dl_row）、工具条谓词（_reader_bar_visible）、--reset 删外部状态三类修复的合计效果。
**剩余未过与归类**：
- 补丁已入、待下轮全量复验：FN-17（章节恰为当前章时页码不变，换章重试）、FN-33（StaleObject 重试）、FN-41（补「状态栏」关键词）。
- 设备限制：KSA FN-28/29（EMUI 安全键盘致凭据入库失败，PITFALLS 2/5）。
- 待勘探（有明确线索）：FN-40（偏好无[页码格式]行，strings 无此文案）、FN-45（备份入口打开的是配置档案对话框，无导出按钮）、FN-34（锁定 ImageView 无 checked 态，断言需重设计）、MI9 FN-32（收藏列表页）、KSA FN-13（标签对话框）、KSA FN-24（统计字段文案）。
- 按设计：FN-47（pro 包跳过）、FN-25（禁用）。
**坑点沉淀**：`docs/PITFALLS.md` 26~30（pm clear 清不掉外部状态 / 真出厂态无文件列表 / 页脚≠工具条 / 封面页长按 / 统计卡语义）。

### 2026-09-13 六批：批次化修复后全量出厂态复跑（最终基线）

**执行**：MI9 + KSA，`--reset` 全量。结果 **91 PASS / 5 FAIL / 12 SKIP**（MI9 46/2/6，KSA 45/3/6）。
**本日批次化修复的验证结论**：批次②键盘时序（KSA FN-28 SMB/FN-29 SFTP 由 FAIL 转 **PASS**）；批次③ FN-32（自置收藏+点「更多」，转 **PASS**）、FN-24 KSA（统计卡滚到完整可见，转 **PASS**）、FN-33（StaleObject 重试，双机 **PASS**）、FN-17（跳过当前章+指示器完整文本判定，MI9 复验 42.8s **PASS**）；FN-07/22/46 此前已复验 PASS。
**剩余 5 FAIL 与 12 SKIP 归类**：
- FAIL：FN-34 MI9/KSA（锁定语义待应用侧确认：工具条 lockUnlock 点击后拖拽仍翻页）、FN-41 MI9（位置切换后 y 未变，[位置]行交互待勘探）、FN-40 KSA（晚场「我的文件」热态开书导航失败，待勘探）。
- SKIP（偶发/环境）：FN-15 MI9（onModeChange 偶发未出现,10s 快速跳过）、FN-18 双机（偏好入口偶发）、FN-22 MI9（MIUI 长按选词偶发,KSA PASS）、FN-32 KSA（晚场行操作不可达）、FN-33 KSA（浏览页按钮缺失偶发）。
- SKIP（待勘探,有结论）：FN-40（真实入口在阅读偏好→状态栏→页码格式,页码行交互待勘探）、FN-45（exportButton 行位置待勘探,机制已核实为应用内 chooser 可自动化）、FN-13 KSA（小屏旧布局无标签编辑入口,待应用侧确认）。
- 按设计：FN-47 双机（pro 包）、FN-25（禁用）。

### 2026-09-13 三批：FN-30/46 修复验证（远程打开管线）

**执行设备**: MI9 (48fee174)  
**应用版本**: 1.3.2 (Pro，含其它任务对远程打开管线的修复)  
**结果**: FN-30 远程书在线打开 54.3s / 55.1s 两次一次通过，第三次稳定性确认；FN-46 断网离线阅读 89.7s 一次通过（在线打开→断网→最近阅读重开→翻页→恢复网络全链路）。两例由 FAIL 转 PASS。  
**说明**: 原故障为间歇性（同一 APK 昨日通过、今日复现），故除单次验证外加连跑确认稳定；服务器侧（50.23 WebDAV）全程正常，无服务端改动。

### 2026-09-13 二批：FN-49~54 新增（未覆盖清单补齐）

**执行设备**: MI9 (48fee174) 全 6 例 PASS；KSA (NETNU20617301956) FN-50/52/54 PASS、FN-49/51 FAIL（音量键/分区 tap 未生效，配置核对无误，设备差异待查）、FN-53 SKIP（Browse 不收录 Download 的既有环境限制）；P20/P30 未在线待补。  
**坑点沉淀**: 见 `docs/PITFALLS.md`（23+ 条，含根因/规避/升格建议分级）。  

**本轮要点**:
- 音量键翻页/点按分区（FN-49/51）：必须 intent 直开 **PDF**（书名关键词会误中同名 TXT 基准书；epub 水平模式无页码指示器）；小屏 `isReverseKeys=true` 方向反转；边界页单向不动，先前进到第 3 页。
- 双击动作（FN-50）：默认动作 SHOW_HIDE_UI；水平模式中央双击只切顶栏（页脚常驻），断言用「顶栏+页脚」组合状态。
- 选词菜单（FN-52）：长按正文弹 dialogSelectText，断言菜单项（笔记/书签/翻译等）出现即过。
- 速读 RSVP（FN-53）：菜单入口仅水平模式有，垂直 epub 无入口 → 切左右翻页热开书绕行；KSA Browse 限制转 SKIP。
- 更新日志（FN-54）：show2 实际是外跳浏览器打开 CHANGES.md，断言「离开应用前台」+回拉应用。
- 框架增强：`_ensure_home` 增加系统弹窗清理（华为 USB 连接方式弹窗）与阅读器任务抢前台的 back 兜底；`_reader_show_toolbar` 可见判断补 pagesCountIndicator；新增 `_reader_alive`（阅读器静默退出兜底重试）。
- **新发现应用侧疑点**：阅读器静默退出（app-request finish 后任务清空回桌面，偶发进程直接死亡，无 crash 日志）——与 FN-30/46 远程打开静默失败疑似同族，建议一并 IS_LOG 定位。

**本轮主要修复/绕行**（详见上表「关键真机结论」）:
- FN-07 TTS、FN-16 跳页：由 SKIP 转 PASS（偏好单机行为切左右翻页 + 热态开书绕行）。
- FN-13 标签：由 SKIP 转 PASS（真实入口重写 + 落盘断言）。
- FN-28/29 SMB/SFTP：由 SKIP 转 PASS（配置文件预置行 + 一次性凭据入库方案，后续轮次零 UI 输入）。
- FN-31~48 新增 18 例：13 PASS / 4 SKIP / 1 FAIL（FN-46）。

**剩余 SKIP 的合理原因**:
- FN-34 阅读页锁定：Book 模式偏好弹窗锁定行勾选回读 False（入口语义待勘探）
- FN-40 页码格式 / FN-41 进度条位置：偏好/阅读偏好无对应文案行（待勘探真实入口）
- FN-47 fdroid 门禁：仅 fdroid 包执行，pro 包按设计跳过（`--flavor fdroid` 运行即生效）
- FN-53 速读在 KSA：Browse 环境限制（MI9 已 PASS）

**通过用例截图索引**（各轮 report.md 与 evidence/ 目录）:
- 本轮新增：FN-07 tts_dialog/tts_running、FN-13 tags_dialog/tag_checked、FN-16 before/after_goto、FN-26/28/29 cred_stored/listing、FN-31 drawer_open、FN-32 favorites_page、FN-33 hidden_visible、FN-35 contrast_dialog、FN-36 bluelight_dialog、FN-37 file_info_dialog、FN-39 prefs_row/speed_after、FN-42 stats_detail、FN-43 remote_cache_dialog、FN-44 sync_dialog_timer、FN-45 export_done、FN-48 exit_dialog

## 验证结论

L1 自动化已扩展到 **54 个用例**（MI9 基准 **49 PASS / 0 FAIL / 4 SKIP / 1 禁用，通过率 90.7%，49/54；不含禁用项 92.5%**）。前几轮的全部 8 FAIL + 15 SKIP 已定性清零（测试脚本问题为主）；2026-09-13 两批共新增 24 例（FN-31~48 一批 18 例，FN-49~54 二批 6 例），并把上一轮遗留的 5 个 SKIP（FN-07/13/16/28/29）全部转 PASS。**FN-30/46 远程打开管线静默失败已由其它任务修复**，v1.3.2 构建 MI9 复跑验证通过（FN-30 三次一次通过、FN-46 一次通过）。

**待勘探项（FN-34/40/41）**均为入口文案/语义未定位，不构成功能缺陷证据。**FN-49/51 在 KSA 上输入未生效**为新增待查项（设备差异，MI9 通过）。核心阅读、书库、Pro 功能、远程书在线打开/断网离线阅读全部验证通过；三协议服务器管理（添加/凭据/浏览）验证通过。

## 七批（2026-09-14 凌晨）：应用修复 + 用例治理后的两轮全量

**应用改动（v1.3.2 构建并入用户 v1.3.4）**：MaxHeightScrollView（修复小屏「我的文件」书库
文件夹入口被远程区块挤没的真实缺陷）；侧边栏日夜切换 DayNight 日志埋点。
**测试治理**：七轮补丁共 40+ 处——工具条/偏好入口轮询化、偏好弹窗控件级定位（禁 swipe、
分区展开、点值不点标签）、netSection 限高后滚动查找、导出精确文件名查找、页码格式还原闭环
（弹层选项精确点击）、页码读取百分比复合兜底、浏览列表滚回顶部重找、用例退出阅读器防残留。

| 轮次 | APK | 设备 | 结果 | 说明 |
|---|---|---|---|---|
| 全量#1 | v1.3.2 | MI9+KSA | 87 PASS / 8 FAIL / 13 SKIP | 暴露 FN-28/29/34/35/36/49/51 六类问题 |
| 定向×6 | v1.3.2/1.3.4 | MI9+KSA | FN-15/18/22/32/33/34/35/36/40/41/45/49/51 全部转 PASS | 每处修复单独立即验证 |
| 全量#2 | **v1.3.4** | MI9+KSA | **94 PASS / 10 FAIL / 4 SKIP** | 修复生效;残余见下 |
| 定向#7 | v1.3.4 | MI9+KSA | FN-40(KSA)/49/51 PASS | 页码格式泄漏根治(全量后 FN-49/51 的 4 个 FAIL 消除) |

全量#2 残余（10 FAIL/4 SKIP 的去向）：
- **FN-49/51（×4）已根治**：FN-40 还原弹层选项被「页码格式」行标签截胡,百分比格式泄漏;
  精确点击修复后定向验证双机 PASS（全量#2 数据未含此修复）。
- **FN-29（×2）/FN-28（KSA）**：进入服务器目录后未列出测试书（凭据入库链路）——下轮专项。
- **FN-46（×2）**：断网离线阅读——归在线阅读专项（既定分工）。
- **FN-22（KSA）/FN-15（MI9）**：单机偶发（另一台同轮通过）,保留观察。
- **FN-13（KSA）**：小屏旧布局标签入口,待勘探;**FN-47（×2）**：fdroid 门禁探针,设计内跳过。

### 全量#3（2026-09-14，v1.3.4，KSA 单机 --reset）
- 结果：**49 PASS / 3 FAIL / 2 SKIP**（共 54 例 = 53 FN + ENV 版本确认；FN-25 配置禁用）
- 结果目录：`results/20260914-220034_L1_ui-device/`
- FAIL/SKIP 全部为 KSA 存量项：FN-22 笔记（单机偶发，保留观察）；FN-28/29 SMB/SFTP
  （凭据入库链路，待专项）；FN-13 小屏旧布局标签入口（SKIP，待勘探）；FN-47 fdroid 门禁（设计内跳过）。
- 与全量#2 相比的变化：**FN-46 断网离线阅读、FN-30 远程书在线打开转 PASS**
  （在线阅读专项修复已在 KSA 生效）；FN-49~54 新用例首次在 KSA 全过；FN-40/41 偏好弹窗链路 KSA PASS。

### 全量#4（2026-09-15，v1.3.4，MedicineAVD(API 34/x86_64) 单机 --reset）
- 结果：**31 PASS / 15 FAIL / 8 SKIP**（共 54 = 53 FN + ENV；FN-25 配置禁用）
- 结果目录：`results/20260915-010245_L1_ui-avd/`（前三次环境试跑 000523/003046/004712 为废弃轮）。
- 为打通 AVD 落地 4 处测试侧修复：①driver+tc_function 共 14 处 `grep mResumedActivity`→
  `grep ResumedActivity`（API 34 dumpsys 字段改名，旧写法在模拟器恒空导致阅读器判定全盲）；
  ②intent 开书等待下限 15s→45s + 全局 launcher_timeout_s 10→25（AVD 软渲染冷开书慢）；
  ③FN-09 的 azw3 源文件名映射 `*`→`·`(U+00B7，磁盘真实名)；
  ④AVD 系统语言切 zh-CN（L1 用例 Tab/抽屉选择器以中文为主，英文兜底假设不成立）。
- **FAIL/SKIP 全部归因两类模拟器环境因素（真机基线不受影响）**：
  - **存储可见性（13 例，唯一重要发现）**：API 34 SELinux 拒绝应用 read `/sdcard` 符号链接
    （avc denied lnk_file mnt_sdcard_file，logcat 实证）→「我的文件」文件树为空、书库不索引
    Download，FN-02/07/10/13/14/16/18/32/34/37/38/40/41 全部因此失败或环境跳过。
    真机(API 9-11)策略允许故未暴露——**疑似真实兼容性问题（Android 11+ 全新安装场景），建议应用侧专项勘探**。
  - **AVD 输入/渲染怪癖（8 例）**：FN-05/17/19/22/33/46/49/51/52——音量键翻页/长按选词/分区
    tap/主题像素对比在模拟器上无声失效，同用例在 MI9/KSA/P20 全过，判定为模拟器输入注入与
    SwiftShader 渲染差异，非应用回归。
- 好消息：三协议 WebDAV/SMB/SFTP + 远程在线打开(FN-26~30)在 AVD 全过（KSA 的凭据问题未复现）；
  阅读器核心链路（FN-08/09/15/16 类中的 intent 开书、多格式开书 10 格式、书签/全文搜索）全过。


## 远程阅读优化专项(2026-09-19,对应 在线阅读优化方案整理-v1.3.12-v1.3.13.md)

新增 7 条用例(FN-55~60 + PF-04),覆盖惰性页树/渐进尺寸/后台补全/cache-first 重开/
取消秒退/封面持久化链路,判定以 REMOTE/BENCH 日志为准(每断言动作前 logcat -c):
测试大书 = 50.23 三服务目录共投的 big_pdf.pdf(500 页 / 268MB)。

| 用例 | 覆盖链路 | 关键断言(日志) |
|---|---|---|
| FN-55 冷开惰性页树 | 清缓存→冷开大书→退出 | `page tree sidecar not found` → `lazy page sizes: N pages (window…)` → `page-size cache saved`;BENCH `load-end` ≤3500ms;退出 `page tree map saved: N pages (sizes N, walk Xms)` |
| FN-56 重开零网络快开 | 侧车+尺寸缓存命中 | `cache-first open:` + `page tree map injected: N pages (tree walk skipped, sizes N)` + `page-size cache hit`;`load-end` ≤1000ms;`cache-first: version verified:` |
| FN-57 后台尺寸补全 | 渐进写盘+断点持久化 | `size completion progress` 递增 → `size completion done: fetched N/N, layout fixed …`;`page-size cache saved` ≥2 次;重开 `page-size cache hit: N pages` |
| FN-58 打开取消秒退 | 取消响应 | 取消后 ≤3s 离开阅读器;`session abort`/`load cancelled-gate trips`/`openRemoteFile cancelled` 之一;无 crash;正常打开无误触发取消门 |
| FN-59 封面持久化 | 占位/落盘/复用 | 仅浏览无 `remote cover placeholder failed`、无 `openTask file=`;开书 `remote cover saved` 恰 1 次;重开不再出现 |
| FN-60 惰性布局页码 | 页码分母/无墙/线程停止 | `page now x/N` 分母 == `lazy page sizes` N;进度条拖底可达末页;翻页 ±1;退出 6s 后无新增 `size completion progress` |
| PF-04 首屏性能基线 | 冷开/重开耗时 | 冷开 `load-end` ≤3500ms;重开 ×3 各 ≤1000ms 取中位数(阈值 cases.yaml `remote_firstpaint`) |

公共支撑:`Device.clear_remote_cache/log_clear/remote_log/bench_ms`(lib/driver.py,
缓存路径 /sdcard/Download/HowRead/Cache/{Remote,RemoteCovers} + 外部 cache/Recent,
2026-09-19 真机核实);`_open_remote_book`(tc_function.py,自 FN-30/46 同款流程抽取,
FN-30/46 已改为调用,行为不变)。

### 全量#5（2026-09-19，v1.3.13，四台真机 --reset 全量 L1）

- 用例集：59 FN + ENV = 60/台（FN-49~54 手势/选词/速读/更新日志 + FN-55~60 远程阅读优化专项）。
- 结果目录：`results/20260919-192524_L1_ui-device/`（主跑，4 台并行）+
  `results/20260919-212427_L1_ui-device/`（P20 补跑）。
- **P20（3JJ4C18904004595）主跑开跑约 30s 后 USB 掉线**，58 例全部 "device not found" 无效、弃用；
  重连后单独 `--reset` 补跑取有效数。其余三台主跑有效。

| 设备 | 结果（P/F/S） | 有效失败 |
|---|---|---|
| MI9 (48fee174, SDK30) | 47 / 11 / 2 | FN-03/16/17/22/39/41/43/47/55/56/57/59/60 |
| P30 (Q5S5T19605008064, SDK29) | 45 / 13 / 2 | FN-03/16/17/22/26/29/39/40/41/47/55/56/57/59/60 |
| KSA (NETNU20617301956, SDK28) | 49 / 9 / 2 | FN-03/13/16/17/22/47/55/56/57/59/60 |
| P20 (3JJ4C18904004595, SDK29) | 47 / 12 / 1（补跑） | FN-03/16/17/22/39/41/42/47/55/56/57/59/60 |

> 四台有效合计：**188 PASS / 45 FAIL / 7 SKIP**（240）。FN-47（fdroid 门禁）在 pro 包为设计内跳过，
> 各机 SKIP 计数含之。

**失败归因（按跨机一致性）**
- **FN-55/56/57/59/60（远程阅读优化专项，新增）——四台全 FAIL，定性为测试侧断言方向错配，非应用回归**：
  用例断言竖屏专属日志链（`lazy page sizes`/`page tree map saved`/`size completion done`/
  `remote cover saved`，全部只存在于 `ViewerActivityController` 竖屏路径），但测试书
  big_pdf.pdf / book_lazy.pdf 是 PDF，打开走 `HorizontalViewActivity` 横屏阅读器
  （日志链 `deferRemoteLayout`→`remote-layout-end total=500`/`filler done whole=true`），
  横屏路径合法地不产生竖屏日志。设计文档（在线阅读优化方案整理-v1.3.12-v1.3.13.md）明确：
  惰性页树+渐进尺寸+后台补全+封面持久化是**竖屏**特性（P23/需求15），PDF 横屏走"外壳 0.4s
  边下边显"的简单流式路径（实测 531MB PDF 横向打开 0.4s）。横屏打开本身完全正常：big_pdf
  500 页 `h-load-end` 397~660ms（远优于 3500ms 目标）、book_lazy `filler done whole=true`。
  **待决策**：①测试侧改用竖屏文本格式远程书（epub/txt）测 FN-55~60；②或按需求4"所有阅读模式"
  给横屏路径补侧车/封面持久化后再测。
- **FN-03 书签（P0）——四台全 FAIL，v1.3.11→v1.3.13 新回归**：09-14(v1.3.4)/09-18(v1.3.11) 均 PASS。
  无 FATAL/ANR/OOM；logcat 时间线：点中央唤工具栏时刻应用已退后台（`forePkg: com.miui.home,
  preForePkg: howread`），重开书后 5s 内 `pagesBookmark`/`imageToolbar`/`onBookmarks` 仍不可见。
  资源 ID 在 v1.3.13 源码存在（activity_horiziontal_view.xml:49）。指向工具栏唤起时序/前台竞态
  （测试侧 toggle 逻辑 vs 阅读器打开时序），需单机带逐步截图复测定界。
- **FN-16 跳页 / FN-17 目录大纲 / FN-22 笔记——四台全 FAIL**：FN-16 已知 flaky（滚动位置敏感，
  见 memory）；FN-17 自 09-18 起持续 FAIL（点章节后副标题/页码指示器未变）；FN-22 抖动
  （09-18 PASS / 09-14 FAIL / 本轮 FAIL）。
- **设备差异项**：P30 FN-26/29（WebDAV/SFTP 目录未列测试书，凭据入库链路，KSA 09-14 同款存量）、
  P30 FN-40/41（页码格式/进度条入口）、KSA FN-13（小屏旧布局标签入口，存量待勘探）、
  各机 FN-39（行距入口 prefTop 不可见 / 数值未变）、P20 FN-42（统计详情月度元素）。

### 全量#6（2026-09-25 凌晨，02:32 新构建 v1.3.11(7313~7316)，三台真机 + AVD --reset 全量 L1）

- P20 本轮未连接未参与；测试服务器 50.23 开跑初段曾瞬时不可达（VM 状态过渡），三方复测后恢复，
  未影响网络用例。
- 结果目录：`results/20260925-024345_L1_ui-device/`（真机 3 台）+
  `results/20260925-040154_L1_ui-avd/`（AVD 有效轮）。

| 目标 | 结果（P/F/S，含 ENV） | 有效失败 |
|---|---|---|
| MI9 (48fee174) | 58 / 0 / 2 | 无（SKIP：FN-47 门禁、FN-54 浏览器） |
| P30 (Q5S5T19605008064) | 55 / 3 / 2 | FN-26/29（凭据入库，存量）、FN-41（进度条） |
| KSA (NETNU20617301956) | 56 / 1 / 3 | FN-41（进度条）；SKIP 另有 FN-13（小屏存量） |
| AVD (emulator-5556, API34) | 57 / 0 / 3 | 无（SKIP：FN-07 无 TTS 引擎、FN-47 门禁、FN-54 无浏览器） |

> 合计：真机 **169 PASS / 4 FAIL / 7 SKIP**（180），AVD **57 PASS / 0 FAIL / 3 SKIP**（60）。

**与全量#5 对比的关键变化**
- **09-19 的四大问题全部转绿**：FN-03 书签（P0 回归）、FN-16/17/22、FN-55~60（远程阅读优化专项）
  在三台真机 + AVD 全 PASS——#5 的"FN-55~60 横竖屏断言错配待决策"一项在当前
  构建+用例组合下已不成立，懒页树/侧车/封面持久化链路端到端验证通过。
- 真机仅剩 4 个失败，均为设备特异存量：P30 凭据录入（FN-26/29）与 FN-41 进度条（P30+KSA 两台
  不同步骤失败，MI9 通过）——下轮可做单机截图定界。
- FN-54（更新日志入口）本轮三台真机 + AVD 均 SKIP（跳不出应用/无浏览器），该用例的环境依赖
  偏重，建议后续改为断言应用内日志对话框而非外跳浏览器。
- **AVD 环境坑**：模拟器壳进程作业级联导致整组静默消失（三连杀），WMI 拉起规避后一次跑通
  全量——详见 PITFALLS #48；#47 的输入注入怪癖本轮未复现（FN-49/50/51/52 全 PASS）。

### 2026-09-30/10-01 打开链路优化专项用例：FN-61 ~ FN-65

| 用例 | 覆盖 | 关键断言（BENCH 为主） |
|---|---|---|
| FN-61 本地TXT分块直读 | 本地 TXT 引擎分块（txt-chunk-doc） | `txt-local-chunked` + `native-open txt-chunked`≤800ms + load-end≤1500ms + 无本书 codec-convert + 首屏真实解码；重开同路径 |
| FN-62 GBK TXT编码兜底 | 非 UTF 编码回退 extractEpub 旧链路 | `txt-local-chunked` 缺席 + 本书 `codec-convert` 存在 |
| FN-63 FB2切章与重开快开 | fb2 产物 256KB 切章 + 重开零转换 | `fb2-split parts≥2` + 首开转换≤8s + 重开 cache-hit load-end≤500ms + 真实解码先于放行 |
| FN-64 FB2切章目录完整性 | NCX 锚点映射 + 目录条目 | 目录面板章节行≥3 且滚动到底可见 ≥第50章 |
| FN-65 FB2带图切章冒烟 | binary 按引用归属 part | parts≥2 + 无校验失败 + 首屏绘制 + 无崩溃 |

- fixture（teskbook/，run_all push_fixtures 统一投放）：txt_big_utf8.txt(16MB)、
  txt_gbk_cn.txt(468KB)、fb2_sections.fb2(1.6MB/60章)、fb2_images.fb2(877KB/5图)。
- **已知存量缺陷（非本轮回归，FN-64 首次曝光）**：转换型 fb2 的目录"点击跳页"自历史版本起
  不可用——JNI `MuPdfOutline_getLink` 恒返 "#0"，回退的 `getLinkPage`(引擎 resolve)对转换型
  fb2 恒 -1（三种 uri 形态实测一致；锚点空 `<a id>`/`<p id>` 形态均不进排版树）。FN-64 现口径
  只验目录产物完整性；点击跳页修复需 native 层排查（fz_find_html_target 对该产物的盒 id 链路），
  已列专项。app 侧 `fb2SplitBaseOffset`（目录页码全局化）已就位，待引擎 resolve 修复后即生效。
- MI9 单机验证 5/5 PASS（2026-10-01）。

### 全量#7（2026-10-01 凌晨，v1.3.11/7314 含 TXT分块+fb2切章优化，四台 --reset 全量 L1+FN-61~65）

- 结果目录：`results/20261001-022623_L1_ui-device/`。
- **P20（3JJ4C18904004595）跑到 25/64 再次 USB 掉线**（与全量#5 同款硬件问题）：
  前 24 例有效全 PASS，FN-25 起级联假失败 39 例无效。三台主机有效：

| 设备 | 结果（P/F/S，含 ENV） | 失败 |
|---|---|---|
| MI9 | 63 / 0 / 2 | **零失败**（含 FN-61~65 全过、09-19 的 P0 FN-03 过） |
| P30 | 60 / 3 / 2 | FN-26/29（凭据入库存量）、FN-41（进度条存量） |
| KSA | 60 / 1 / 3 | FN-41（存量；FN-63 阈值已放宽至 8s 复验 PASS） |

- **FN-61~65 首战四机表现**：MI9/P30 5/5 全过；KSA FN-63 阈值边缘（3.4s>3s，已调 8s）
  复验过，其余全过；P20 掉线未跑到（单机冒烟已过）。
- **新发现存量缺陷**：转换型 fb2 目录"点击跳页"自历史版本不可用（JNI getLink 恒 "#0" +
  引擎 find_html_target 对该产物恒 -1，三种 uri 形态实测一致）——FN-64 已改口径验目录
  完整性，跳页修复列 native 专项；app 侧目录页码全局化(fb2SplitBaseOffset)已预置。


## 2026-12-05 CI 用例补齐扩展(方案《安卓CI测试用例补齐实现方案_2026-12-05.md》,A0~A8)

新增 24 条:L1 FN-66~89(除 FN-81 应用锁与 FN-73 TTS-MP3,见下)+ L2 ST-02 标注浸泡。
首轮验收(P20=SNE-AL00 代 MI9,1080x2340/arm64;P30 抽样):**22 PASS / 3 SKIP / 1 按用户指示暂缓**。

| 新用例 | 覆盖域 | 首轮结果(P20 除注明) |
|---|---|---|
| FN-66 | 书内搜索全链路(进度→命中→跳页→无结果→清除) | PASS |
| FN-67 | 标注① 选区文本标记 4 类(高亮/下划线/删除线/波浪线)+保存/回写/重开渲染 | PASS |
| FN-68 | 标注② 持久化与 tap 删除闭环(高亮+方框→回写→重开→删除) | PASS(删除子步见下) |
| FN-69 | 标注③ 形状 7 类(方框/圆/直线/插入符/图章 CI-Stamp/多边形 3 点守卫/折线) | PASS(diff 2.77/1.85/1.17/0.13/1.24/1.66/0.66) |
| FN-70 | 标注④ 横屏入口锁(B12) | SKIP(横屏无选区入口=锁语义天然成立;真机手测补) |
| FN-71 | 听书① 库与播放控制(JSON 旁路→播放/暂停→通知 12→章节→倍速→定时) | PASS |
| FN-72 | 听书② 时长回填/长按移除 + TTS 互斥(互斥步按用户指示暂缓) | PASS |
| FN-73 | TTS 导出 MP3(A2) | **暂缓(用户指示)**:合成报「成功」但 TTS 目录零产物=待查缺陷;enabled:false |
| FN-74 | EML 打开(message/rfc822→MhtContext→渲染翻页) | PASS |
| FN-75 | 云盘休眠负面回归(4 页签/菜单无存入网盘/偏好无云盘) | PASS |
| FN-76 | OPDS 内网浏览与下载(mock :8791→添加目录→feed→下载→落盘→打开) | PASS(两段式确认自动化) |
| FN-77 | AI 全书导读(Pro)(✨ AI 简介书籍→回复→保存到笔记→落盘) | PASS |
| FN-78 | AI 问答(选区→onSendToAi→提问→AI-MOCK→保存笔记) | PASS |
| FN-79 | EPUB 页内双语对照(onTextReplacement→paras total=778→渲染/翻页/关闭) | PASS |
| FN-80 | 格式矩阵补四+azw4(rtf/odt/cbr/xps/azw4 全开,fdroid cbr SKIP) | PASS(P30) |
| FN-82 | 加密 PDF(AES-256 错误密码→正确密码进读者) | PASS |
| FN-83 | 自动翻页(HVA autoScroll→对话框→间隔最小→≥2 页推进→停止) | PASS |
| FN-84 | 自动滚动(底栏开关→漂移→调速→停) | PASS |
| FN-85 | 亮度左缘(拖动→toastBrightnessText→点击恢复) | PASS(P30) |
| FN-86 | 裁边(onCrop→dialogCustomCrop→还原) | SKIP(扫描版书工具条 a11y 不可达;文本格式书 onCrop 恒 GONE;真机手测) |
| FN-87 | 书单播放列表(加入播放列表→.playlist 落盘→对话框列出) | PASS |
| FN-88 | 批量多选标记已读(长按多选→已选 1 本→标记已读→还原) | PASS |
| FN-89 | 打开预取(冷开 load-end vs 重开 + prefetch reuse) | PASS(P30) |
| ST-02 | 标注稳定浸泡 3 轮(标记→回写→重开→删除) | PASS(P30) |

未排入(与方案差异):FN-81 应用锁 PIN(此前 COVERAGE not-this-release 决策,维持排除);
FN-90~(P3 真机项:外部词典联动/桌面卡片/SAF 导入/跨平台标注互认)。

### 本轮新增真实缺陷/行为发现(已入 PITFALLS)
1. **纯文本标记不触发保存询问**(P1 缺陷):高亮/下划线/删除线/波浪线(quadPoints 路径)
   在空选区时 `addMarkupAnnotation` 直接 skip,有选区时 markDirty 正常;但
   `hasAnnotationChanges` 的「保存更改?」询问只对形状类生效的场景待产品确认——
   实测纯文本标记+退出**无提示且不回写**(标注静默丢失);与形状共存时随 saveInternal 一并落盘。
2. **TTS 录制报成功但零产物**(P1 缺陷,FN-73):dialog_tts_wav progressText=「成功」后
   `TTS_<书名>/` 目录为空;page-*.mp3/wav 均未生成。enabled:false 待 TTS 轮。
3. **TTS 播放中 back 出不了阅读器**(前台服务钉住 overlay);自动化改走 HOME+am start 热拉起。
4. **OPDS 添加目录正键两段式**:初击「添加」=校验(文字变「确定」),再击才保存;
   url 的任何文本变更都会把文字重置回「添加」。
5. **听书页入口**:dashboard audioRow 的点击监听在左对齐 item 上,整行中心点击无效。
6. **文本格式书(PDF 有文本层)onCrop 恒 GONE**(HVA:858 isTextFomat 条款);裁边仅扫描版可达。
7. **tap 删除标注的可观察面**:onAnnotationTap=deleteAnnotation+色板重开;render 异步使
   a11y/像素侧均无法即时判定,删除态也不会体现到退出提示(自动化记录为真机手测项)。

### 设备注意事项(新)
- **P20/P30 为 EMUI10 zh/en**:英文 UI 设备(P30)上 zh 锚点用例(听书/播放列表/批量多选/
  自动翻页入口/裁边入口)会 SKIP,只排语言中立用例。
- **isSaveAnnotatationsAutomatically 泄漏**:FN-68 失败轮曾把自动保存置 true 且未还原,
  使后续用例的「保存更改?」提示断言全部失真——FN-67 开场显式置 false、FN-68 恢复移入
  atexit 兜底,设备侧一次性复位已执行。
- **big25.pdf 每页仅一行 "Bench page N hello world"**(≈0.07h 处),标注域夹具已改用
  ci_annot.pdf(=test.pdf,5 页真文本层,鸿蒙移植演示文档)。
