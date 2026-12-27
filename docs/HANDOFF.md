# EnglishLex V2 · 交接入口

基线 main @ abdcee2，M7–M9 已入库。起始差异仅未跟踪的 EnglishLex-V2-Codex-Plan.md。见 [V2 任务书](V2-PLAN.md) 与文末按阶段追加的时间线。只对隔离库及合成请求执行测试，M16–M17 另行交接。

## 当前运行点 · M17 PASS

M10–M17 已全部完成并经用户授权推送至 `FigGG16/EnglishLex` `main`（以 `git log -1` 为准）。包括：M10–M15 离线 V2 客户端与 SQLite v3 迁移；M16 `observations.py`、`submit_learning_observations`（已升级强类型 Pydantic `ObservationItem` `inputSchema` 与字段级脱敏报错）、`GET /api/observations` 及 `test_m16_observations.py` / `test_http_oauth.py` / `test_stdio.py` 全绿；M17 开启 `observationsOnline = true`、重载 `com.englishlex.mcp` LaunchAgent、修复 `Flow.testMicrophoneDenied` 弹窗等待后 `./scripts/verify.sh` 全绿（5/5 UI）、备份 `private/phone/before-m17.sqlite` 原位部署至 iPhone 18 Pro Max 并通过 `--verify-nce`（348/276/6040），且已实测通过 Gemini 手机端写入 1 批 2 条观察及 iPhone 真机 `GET /api/observations?limit=20`（200 OK）拉取。后续如需跨日真实到期、录音/耳机听感复核，按 [验收记录](ACCEPTANCE.md) 执行。

## V1 历史基线



> 2026-12-27 16:57 UTC+08 · M9 PASS（已包含在 main 的 abdcee2）。已完成：① `tools/content/export_drive.py` 将新概念 1–4 册全部 276 课导出至 Git 忽略的 `private/drive-export/`（可直接拖入 Google Drive 供 Gemini Live 阅读）；② `tools/englishlex_mcp/server.py` 新增只读 `GET /api/vocabulary`（独立 Sync Token 散列存于 `private/mcp/sync_secret.json`），LaunchAgent `com.englishlex.mcp`（已接入 `外部 ServiceDesk`）已重载并通过公网 401/200 验收；③ iOS `Pages.swift` 新增「拉取云端词汇建议」与 Keychain 令牌设置，`./scripts/verify.sh` 全通过，已备份 `private/phone/before-m9.sqlite` 并原位安装至 iPhone 18 Pro Max，`--verify-nce` 复核 348/276/6040 通过。待用户手操作：将 `private/drive-export/` 上传 Google Drive；在 iPhone 教材页点「拉取云端词汇建议」填入 Sync Token 一键拉取测试。如需推送远端须另行授权。


> 2026-12-27 16:40 UTC+08 · M8 PASS（已包含在 main 的 abdcee2），本地改动包括 `tools/englishlex_mcp/`（`server.py`、`oauth.py`、`config.py`、`test_stdio.py`、`test_http_oauth.py`、`requirements.txt`）、`scripts/run-mcp-http.sh`、`ios/EnglishLex/Pages.swift` 及交接文档。EnglishLex 远程 MCP 通过 `./scripts/run-mcp-http.sh` 监听 `127.0.0.1:8131`（stateless Streamable HTTP + 独立 OAuth 2.1 + scrypt 口令登录页，凭据仅存于 Git 忽略的 `private/mcp/oauth_secret.json` 与 `oauth_state.json`，不进 Git、不与 VietLex 共用）；通过现有远端托管 Cloudflare Tunnel 新增独立子域名 `english-mcp.vietlex.bond -> http://127.0.0.1:8131`（未修改任何 VietLex 路由）。已完成 `test_http_oauth.py`、`test_stdio.py`、公网 HTTPS/OAuth 发现与未授权 401 验收，以及 Gemini 网页端自定义应用接入与 Gemini 手机端真实调用 `get_lessons` + `upsert_vocabulary`（已落盘 `private/mcp/EnglishLex-vocabulary.json`）。注意：重启电脑后需重新运行 `./scripts/run-mcp-http.sh`（或按需另行配置 LaunchAgent）；如需推送远端须另行授权。


> 2026-12-27 15:41 UTC+08 · M7 PASS（已包含在 main 的 abdcee2），本地改动为 `tools/englishlex_mcp/`、`ios/EnglishLex/Pages.swift` 及交接文档；`~/.gemini/config/mcp_config.json` 已配置 `englishlex` 指向 `.work/lex-mcp/bin/python`、`tools/englishlex_mcp/server.py`、新概念四册 `private/nce/nce.b01.r2.zip`–`nce.b04.r2.zip` 与状态目录 `private/mcp`。已通过 `test_stdio.py`、新概念四册实料 stdio 验证、`./scripts/verify.sh`、`LEX_CHECK_NCE=1 swift test`（9/9），并已完成真机库备份（`private/phone/before-m7.sqlite`，`user_version=2`）、iPhone 18 Pro Max 签名编译原位更新及 `--verify-nce` 复核（`private/phone/check-m7.txt`），已有学习记录保持不变。下一步由用户在 Antigravity 重载 MCP 服务，并将 `private/mcp/EnglishLex-vocabulary.json` 隔空投送至 iPhone 完成「教材 → 导入词汇建议」实点验收；如需推送远端须另行授权。


> 2026-12-27 14:21 UTC+08 · 用户授权首次提交至 GitHub 私有仓库 FigGG16/EnglishLex，分支 main。以 git status -sb 和 git log -1 为准。后续推送仍需明确授权。签名配置见 README，私有教材、备份和本机凭据不入库。


> 2026-12-27 14:14 UTC+08 · M6.phone PASS。iPhone 18 Pro Max 已完成签名原位更新，机内导入四册后重启复核 348 课号、276 条录音摘要、6040 个双语时段，临时包已清除。原库备份与两次一致的回执保存在 Git 忽略的 private/phone。Debug 版仅显式开发启动参数 --import-nce 或 --verify-nce 触发专项流程。后续仍需人工验收真机听感、耳机、锁屏、录音及中断。以下旧记录以此为准。


> 2026-12-27 00:13 UTC+08 更新，M6.NCE PASS。见 [四册实料验收](NCE.md)。已导入模拟器，重开验证 276 条音频、348 个课号、6040 个双语时段。Python 9/9、LEX_CHECK_NCE=1 swift test 9/9。原验收基线和下方历史事件保留。


更新时间 2026-12-26 23:59 UTC+08。请先读 AGENTS.md、PLAN、STATUS、DECISIONS 和 ACCEPTANCE，再看下方时间线。

- 首次建项基线为 main 无 HEAD、无提交。开始前仅有 docs/PLAN.md、STATUS.md、HANDOFF.md 三个未跟踪文件和空目录。保留初始记录，计划与附件 cmp 一致。其余工程、代码、文档、样课源与测试均为本轮新建。建项时未推送，没有改动 VietLex。请先看 git status -sb 和 git status --short -uall，不能用 git diff 为空推断无工作。
- 最近通过 M6.local。根目录执行 `./scripts/verify.sh`，预期返回 0，7 项内容、8 项 Swift、3 项 iOS UI。无签名设备构建使用 `xcodebuild -project EnglishLex.xcodeproj -scheme EnglishLex -configuration Release -destination 'generic/platform=iOS' -derivedDataPath .work/DeviceBuild CODE_SIGNING_ALLOWED=NO build`。输出为本地构建，不是可直接安装的 IPA。
- 运行点为 iPhone 15 Pro 模拟器 iOS 17.0，截图 Today.png。常规版四册课文及录音已导入模拟器，实体 iPhone 也已完成导入。SQLite user_version 2，课程 schemaVersion 1，demo revision 2，Mac 提示 coach-1，Gemini 请求由 Coach.swift 内 Assignment.prompt 生成。Swift 6.4.2，Xcode 27.2。备份及回退见 DATA.md，迁移前先导出并验证独立恢复。
- 最近遇到的构建问题已解决。原先 Release 的 .work/device 日志和 .work/Device 目录在大小写不敏感卷冲突，现使用 .work/DeviceBuild 和 .work/release.log。首次远程解析等待过久改为 SwiftPM 本地 checkout，输入框焦点和 Timer 标签已修正。testRevision 曾因修改句子后沿用旧 UTF-16 位置报错，修正测试数据后所有测试通过。ZIPFoundation 对旧 watchOS 平台有依赖警告，不影响本项目目标。
- 最早未完成的依赖是 M4 物理设备验收。可独立推进 M6 接手演练、人工核听和 M5.network。无授权实料时勿补造原文，无 API 时继续模拟；需要签名团队、唯一 Bundle ID、已授权教材来源或用户 API 项目时分别记录。
- 当前实现边界。课程、备份解码及多数存储操作仍在内存和前台执行，大课包需按册分批，已完成四册模拟器导入，尚未验证全量备份的内存峰值。词义区分依赖人工标注或已审核的知识点；周测为按周轮换的原创模板。目录和文本搜索已有 FTS5，统计按首次提交记录计算。UI 直接依赖 Store 和 Player，后续可抽离协议。应用为个人开发版，尚未做商店发布配置。
- 每次更新先写任务 ID 和下一步，只允许一个主任务 DOING。可执行 `scripts/progress.sh M4 DOING '下一步……'` 追加事件，并维护 STATUS 顶部摘要及本文最新运行点。勿把测试 UUID 数据当成用户数据。不要清理或回滚真实学习库。

## 原始记录与事件时间线

main 无提交，新建项目。M0 初始化中，下一步 swift test

2026-12-26 23:37:30 CST +0800 / M0 PASS / Package.swift、EnglishLex.xcodeproj 已建立，doctor + swift test 1/1，Xcode 27.2 Swift 6.4.2 Python 3.11.4 iPhone Duo 27.2

2026-12-26 23:37:30 CST +0800 / M1 DOING / 下一步构建离线样课与 Swift 导入、今日听写闭环

2026-12-26 23:39:58 CST +0800 / M1.core PASS / swift test --filter testCycle；重复导入、错答入卡、关闭后跨日续学。课程 schema v1 已落盘

2026-12-26 23:40:13 CST +0800 / M1 BLOCKED / 模拟器首次解析依赖停滞，已使用锁文件重跑，待核对 UI。核心通过

2026-12-26 23:40:13 CST +0800 / M2 DOING / 下一步内容批处理、三课、损坏与修订测试

2026-12-26 23:42:37 CST +0800 / M1 PASS / scripts/test-ios.sh iPhone 15 Pro iOS 17.0 testStudy 重开到期 1；修复输入焦点，SPM 采用本地锁定 checkout

2026-12-26 23:42:37 CST +0800 / M2.content PASS / scripts/build-demo.sh + scripts/test-content.sh 4/4；三篇原创与 348 模拟课号

2026-12-26 23:43:19 CST +0800 / M2 PASS / swift test --filter testRevision；篡改拒绝、修订保留笔记历史。导入预览并入下一次 UI 构建

2026-12-26 23:43:19 CST +0800 / M3 DOING / 下一步 FSRS 四档、能力隔离、预算积压和周统计

2026-12-26 23:44:44 CST +0800 / M3 PASS / swift test --filter testSchedule 验证新卡 Good 600s、跨日配额、同形异义、听读独立和幂等；趋势与搜索待 UI 检查

2026-12-26 23:44:44 CST +0800 / M4 DOING / 下一步音频会话、录音、全训练与自评流程

2026-12-26 23:46:29 CST +0800 / M4.sim PASS / scripts/test-ios.sh iOS 17.0 testStudy 通过；增加写作和复习 UI 用例重跑中

2026-12-26 23:46:29 CST +0800 / M4 BLOCKED / 真机耳机、打断、后台、录音需物理操作，未签名安装

2026-12-26 23:46:29 CST +0800 / M5 DOING / 核对 Gemini 官方文档，开发断网交换、模型契约和模拟测试

2026-12-26 23:47:20 CST +0800 / M4.text PASS / scripts/test-ios.sh testStudy + testWriting 2/2，验证重开、显示答案后评分和独立写作首稿

2026-12-26 23:48:27 CST +0800 / M5 PASS / swift test --filter testCoach、scripts/test-content.sh 通过，文件往返、拒绝错误引用、缓存、429、取消、去重

2026-12-26 23:48:27 CST +0800 / M5.network BLOCKED / 未提供经确认的模型与 API 额度，未发真实请求

2026-12-26 23:48:27 CST +0800 / M6 DOING / 下一步 SQLite 迁移、可验证全量备份、存储治理、验收交接

2026-12-26 23:49:40 CST +0800 / M6.storage PASS / swift test --filter testBackupMigration；v1→2、FTS、独立库恢复、摘要损坏与事务内关系失败均通过

2026-12-26 23:53:06 CST +0800 / M6.validation FAIL / swift test --filter testRevision 新增 UTF-16 校验抓到修订测试沿用旧词位，修正测试数据并复跑

2026-12-26 23:53:29 CST +0800 / M6.validation PASS / swift test 8/8，修正修订词位，验证路径穿越拒绝；scripts/test-content.sh 7/7，断点续做、分册分课

2026-12-26 23:54:34 CST +0800 / M6.ui PASS / scripts/test-ios.sh 3/3，新增 testReader 验证遮文、点词、发阅读卡；修复 Timer 参数名

2026-12-26 23:56:11 CST +0800 / M6.clean PASS / 全新 .work/handoff + 独立 venv 执行 verify.sh 返回 0；Python 7 Swift 8 XCUITest 3。generic/platform=iOS Release 未签名构建成功

2026-12-26 23:58:51 CST +0800 / M6.local PASS / 根目录 ./scripts/verify.sh 返回 0，7 Python + 8 Swift + 3 XCUITest。demo 修订 2 和本地词形验证，Release 未签名构建通过

2026-12-26 23:58:51 CST +0800 / M6 BLOCKED / 实料、物理设备和独立开发者接手未验收，见 ACCEPTANCE.md。所有本机自动验证通过

2026-12-27 00:02:43 CST +0800 / M6.NCE DOING / 核对授权来源和本机 NCE-main 资源，检查二册试点可行性

2026-12-27 00:04:24 CST +0800 / M6.NCE.index PASS / 四册 276 组覆盖 348 课号，无缺号。tools/content/nce.py 和 scripts/test-content.sh 8/8；见 docs/NCE.md

2026-12-27 00:04:24 CST +0800 / M6.NCE BLOCKED / 真实配对 0，第二册前三课六个 HEAD 请求 403。下一步提供可导出本地文件或授权来源后运行 --pilot --build

2026-12-27 00:06:00 CST +0800 / M6.NCE DOING / 按用户指定个人学习用途复查公开仓库中的实际课文朗读及 LRC 文件

2026-12-27 00:09:37 CST +0800 / M6.NCE.pilot PASS / 第二册 3 课 51 段已用模拟器 App 导入。276 MP3 全量解码 0 报错。发现两课时间回跳和一课译文空白，独立校对文件已落盘

2026-12-27 00:13:17 CST +0800 / M6.NCE PASS / 真材目录 348 课号，276 组离线课文录音，6040 个双语时段。模拟器试点后升级全册，重启后查验 SQLite、搜索、逐条媒体 SHA-256，详见 NCE.md

2026-12-27 00:13:40 CST +0800 / M6.NCE.regression PASS / 实料导入后 Python 9/9，Swift 含 testLocalNCE 9/9，XCUITest 3/3，模拟器复查通过。仅保留原始分课文件、校对与成品，移除本次下载中间压缩文件

2026-12-27 14:12:45 CST +0800 / M6.phone DOING / 核对直连设备、已安装 App 和本地四册，保留原进度导入并查验

2026-12-27 14:14:28 CST +0800 / M6.phone PASS / 已在直连 iPhone 18 Pro Max 原位更新并导入 r2 四册；重启后逐条 SHA-256、课号及双语时间检查通过，临时包已移除。未做物理听感验收。

2026-12-27 14:20:27 CST +0800 / M6.git DOING / 用户授权本次私有 GitHub 首次提交，检查排除项和签名配置

2026-12-27 14:21:29 CST +0800 / M6.git.preflight PASS / 私有仓库 FigGG16/EnglishLex 已创建，签名配置隔离后 iOS 构建、9 个 Python 及 9 个 Swift 测试通过

2026-12-27 14:21:49 CST +0800 / M6.git PASS / GitHub FigGG16/EnglishLex 已核实 private，默认分支 main，首个提交 8152689 与远端 SHA 一致。

2026-12-27 15:37:37 CST +0800 / M7 DOING / 集成两个 MCP 接口（get_lessons、upsert_vocabulary），用新概念真实教材验证，配置 Antigravity MCP，并完成 iOS 词汇建议导入、编译和真机验收

2026-12-27 15:38:51 CST +0800 / M7.mcp PASS / tools/englishlex_mcp 已集成并通过 test_stdio.py、新概念四册 r2 实料 stdio 验证及 ~/.gemini/config/mcp_config.json 配置验证（仅暴露 get_lessons、upsert_vocabulary）

2026-12-27 15:41:51 CST +0800 / M7.ios PASS / ios-import.patch 合入 Pages.swift；verify.sh（内容 9/9、Swift 8/8、XCUITest 3/3）与 LEX_CHECK_NCE=1 swift test（9/9）通过；已备份真机库至 private/phone/before-m7.sqlite，签名编译并原位安装至 iPhone 18 Pro Max，--verify-nce 复核四册 348/276/6040 通过

2026-12-27 15:41:51 CST +0800 / M7 PASS / 两个 MCP 接口集成、新概念四册实料验证、Antigravity MCP 配置、iOS 编译与真机原位部署全部完成，已有学习记录未改动；待用户重载 Antigravity MCP 并真机点选导入词汇建议 JSON

2026-12-27 15:45:17 CST +0800 / M7.agy PASS / Antigravity 已自动热加载 englishlex MCP 服务（仅发现 get_lessons、upsert_vocabulary），并通过 call_mcp_tool 实测读取新概念第二册第 1–3 课及幂等写入 private/mcp/EnglishLex-vocabulary.json 全部通过

2026-12-27 16:18:46 CST +0800 / M8 DOING / 新增 EnglishLex MCP Streamable HTTP（127.0.0.1:8131）与兼容 Gemini 的独立 OAuth 授权，保留 stdio 模式，本地验证后再复用现有 Cloudflare Tunnel 配置 english-mcp.vietlex.bond（不动 VietLex）

2026-12-27 16:21:55 CST +0800 / M8.local PASS / tools/englishlex_mcp 新增 Streamable HTTP 与独立 OAuth 2.1（oauth.py），test_http_oauth.py 与 test_stdio.py 全通过

2026-12-27 16:29:55 CST +0800 / M8.public PASS / 公网 https://english-mcp.vietlex.bond/health（276 课）、OAuth 发现端点、受保护资源发现端点及 /mcp 未授权 401 均已公网实测通过

2026-12-27 16:40:25 CST +0800 / M8 PASS / Gemini 网页端 OAuth 授权与 Gemini 手机端真实调用 english-mcp.vietlex.bond/mcp 全部通过（get_lessons 读取新概念第二册第 2 课、upsert_vocabulary 写入 nce.b02.l002/s4 lunchtime 至 private/mcp/EnglishLex-vocabulary.json），本地 stdio 模式零回退，未动 VietLex

2026-12-27 16:43:21 CST +0800 / M8.servicedesk PASS / 已注册 ~/Library/LaunchAgents/com.englishlex.mcp.plist 并接入 外部 ServiceDesk（EnglishLex · mcp · 8131），重编 ~/Applications/本机服务台.app；launchd 接管后本机与公网 /health 均正常，VietLex 服务未受影响

2026-12-27 16:53:11 CST +0800 / M9 DOING / 导出新概念 1–4 册至 Google Drive 友好分课文本（private/drive-export），并为 MCP 服务与 iOS App 增加独立鉴权的云端词汇建议一键拉取（GET /api/vocabulary）

2026-12-27 16:57:37 CST +0800 / M9 PASS / 1–4 册 276 课已导出至 private/drive-export/；GET /api/vocabulary（独立只读 Sync Token）已重载上线并通过公网 401/200 验证；iOS 一键拉取云端词汇建议编译、verify.sh、真机备份及原位安装 --verify-nce 全部通过

2026-12-27 17:45:19 CST +0800 / M10 DOING / 核对 abdcee2、独立模拟器基线、备份版本与旧 MCP 边界

2026-12-27 17:47:13 CST +0800 / M10 PASS / SIM_ID=<隔离模拟器> ./scripts/verify.sh 返回 0，Python 9、Swift 8 通过及私有材料 1 跳过、UI 3。旧库与 MCP 路径见 DATA.md

2026-12-27 17:47:13 CST +0800 / M11 DOING / 定义观察 v1、正反例及事务，升级副本并验证恢复

2026-12-27 17:49:33 CST +0800 / M11 PASS / 两份 schema 与共享样例，python3 scripts/test-observations.py 15 项，LEX_MIGRATE_COPY=1 swift test --filter V2Tests 4/4。旧库副本与自动备份各 854 条原记录哈希一致

2026-12-27 17:49:33 CST +0800 / M12 DOING / 实现真实 GET 客户端、注入模拟传输、旧词汇增量适配与候选确认入口

2026-12-27 17:52:30 CST +0800 / M12 PASS / V2Tests.testT06/testT07 离线分页、重放、旧快照和修订通过。专用 iOS 17 模拟器构建成功；新 GET 默认关闭

2026-12-27 17:52:30 CST +0800 / M13 DOING / 实现六类复习题、发卡事务、旧卡映射和分技能评分，测试 T03–T05 T08 T11

2026-12-27 17:56:52 CST +0800 / M13 PASS / 模拟器编译通过，swift test --filter V2Tests 执行 9 项，8 通过，隔离迁移按开关跳过。T03–05、08、11 覆盖双击、跨课、无教材语法评分、音频与预算。实际麦克风授权另验。

2026-12-27 17:56:52 CST +0800 / M14 DOING / 离线选题、锁答、续答、交卷及建议强化，不写正式评分。

2026-12-27 17:58:46 CST +0800 / M14 PASS / 模拟器编译通过，V2Tests 10 项通过、隔离迁移另测。T09 覆盖空、3、10 题，锁答重启、换题面、重复提交、强化、损坏回滚和原到期日不变。

2026-12-27 17:58:46 CST +0800 / M15 DOING / 新增模拟器端到端用例，复核旧库、全量回归及 M16–17 移交。

2026-12-27 18:03:50 CST +0800 / M15 PASS / 完整 verify.sh 返回 0，内容 9、契约 15、Swift 21、模拟器 UI 5 全通过。854 条原记录及自动备份哈希一致。交接 docs/MCP-HANDOFF.md，T12 与真实服务和设备留给 M16–M17。

2026-12-27 18:07:31 CST +0800 / M16 DOING / 实现 MCP 工具 submit_learning_observations、SQLite 事务观察库与 GET /api/observations 分页读端，并在隔离环境补全 T12 并发重试、权限分离与旧工具回归测试

2026-12-27 18:09:28 CST +0800 / M16 PASS / 实现 observations.py、submit_learning_observations 与 GET /api/observations，隔离通过 test_m16_observations.py（含 15 份契约样例、256 KiB、冲突回滚、T12 并发重试、权限分离与 410 游标）、test_http_oauth.py 与 test_stdio.py

2026-12-27 18:09:28 CST +0800 / M17 DOING / 开启 Inbox.swift observationsOnline，重载 com.englishlex.mcp 公网验证，运行 verify.sh 并备份真机库原位部署 iPhone 18 Pro Max

2026-12-27 18:15:00 CST +0800 / M17.deploy PASS / observationsOnline=true 已启用；com.englishlex.mcp 已重载并通过公网 /api/observations 401/200 验收；verify.sh 全量通过（5/5 UI）；已备份 private/phone/before-m17.sqlite 并原位部署 V2 App 至 iPhone 18 Pro Max，--verify-nce 复核 348/276/6040 通过；待人工 Gemini 语音转文字提交与 iPhone 同步实点验收

2026-12-27 18:45:35 CST +0800 / M17 PASS / MCP 强类型 inputSchema 升级完成；Gemini 手机端实测调用 submit_learning_observations 写入 1 批 2 条观察，iPhone 真机实点「复习 → 同步建议」拉取 GET /api/observations?limit=20 返回 200 OK；经用户授权推送 M10–M17 至 origin/main
