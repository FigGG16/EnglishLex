# V2 客户端验收 · 2026-12-27

基线为 main 的 abdcee2。M10 隔离基线内容 9、Swift 8、UI 3 通过，私有教材专项默认跳过。最终使用专用 iOS 17.0 模拟器和独立旧库副本，按 [交接命令](MCP-HANDOFF.md) 启用两个专项。verify.sh 返回 0，内容 9、协议样例 15、Swift 21、UI 5 全部通过，零跳过。测试输出在本机忽略目录 .work/v2/final 与 comparison。仅本地只读校验四册已有课包，未接入真实观察服务。

| 用例 | 实际覆盖 |
|---|---|
| T01、T02 | testContract、testT01T02 验证预览零写入、重复与重启、冲突及整页回滚 |
| T03、T04 | testT03T04 验证两张卡、旧快照、跨课追加证据、更新题面、语法正式评分、撤销限制 |
| T05、T11 | testT05T11 用固定时钟验证技能独立、事件重放、实际到期前后、跨日预算。testOldCardMappingAndPause 验证暂停旧卡映射 |
| T06 | testT06 注入模拟传输，断网、续拉、401、404、410、重复游标、实例隔离与重放 |
| T07 | testT07 验证 known、修订、忽略、同形异义和未知课句 |
| T08 | testT08、testT03T04 与 testMicrophoneDenied 验证转写、缺原音、合法变体及模拟拒绝授权后跳过。未测试真机录音 |
| T09 | testT09、testFullQuiz 验证空题库、短测、10 题、冻结、重启、提示、自评、重复交卷与强化不改排期 |
| T10 | testBackupMigration、testT10、testIsolatedLegacyCopy、testT09 覆盖旧版、录音、游标、新实体、损坏回滚。旧库、迁移副本与自动备份通过完整性检查，854 条原记录按 kind、id 与 body 哈希逐一吻合，包含 279 课与 279 条媒体 |
| 界面 | testObservationReviewAndQuiz 走完离线导入、确认无课语法、四档评分中选 Good、锁答退出、重启续答、交卷和强化。另有拒绝麦克风与旧阅读、听写、写作。首轮旧听写第三个评分按钮被挤出首屏，翻面时收起顶部入口后原用例通过 |
| T12 与 M16 | PASS（2026-12-27 18:08）。`tools/englishlex_mcp/observations.py`、`server.py` 与 `test_m16_observations.py` 通过全部 15 份契约样例、256 KiB 限制、冲突回滚、会话不可变、5 路并发重试（1 created / 4 duplicate）、重启持久化、游标分页与 410 无效游标、Sync Token 与 OAuth Token 双向权限隔离，以及旧工具 `test_stdio.py`、`test_http_oauth.py` 回归 |
| M17 端到端验收 | PASS（2026-12-27 18:45）。开启 `Inbox.swift` `observationsOnline = true`，升级 `submit_learning_observations` 与 `upsert_vocabulary` 为强类型 `inputSchema` 并重载 `com.englishlex.mcp`；修复 `Flow.testMicrophoneDenied` 弹窗等待后 `./scripts/verify.sh` 全量通过（内容 9、契约 15、Swift 19、UI 5）；备份 `private/phone/before-m17.sqlite` 后原位部署至 iPhone 18 Pro Max，`--verify-nce` 复核 348/276/6040 通过（`private/phone/check-m17.txt`）；实测通过 Gemini 手机端调用 `submit_learning_observations` 写入 1 批 2 条观察（`grammar` + `word`）及 iPhone 真机拉取 `GET /api/observations?limit=20`（200 OK）。真实跨日到期与录音听感留待日常学习持续复核 |

# V1 验收记录

> 2026-12-27 16:57 UTC+08 · M9 PASS。`tools/content/export_drive.py` 导出新概念 1–4 册共 276 课（72/96/60/48）至 `private/drive-export/`；`tools/englishlex_mcp/server.py` 新增 `GET /api/vocabulary`（独立 Sync Token 鉴权），`test_http_oauth.py`、`test_stdio.py` 及公网 `https://english-mcp.vietlex.bond/api/vocabulary` 无令牌 401 / 带令牌 200 均通过；iOS `Pages.swift` 新增云端一键拉取与 Keychain 令牌配置，`./scripts/verify.sh`（内容 9/9、Swift 8/8、XCUITest 3/3）通过，备份 `private/phone/before-m9.sqlite` 后原位安装至 iPhone 18 Pro Max 并通过 `--verify-nce` 复核（`private/phone/check-m9.txt`）。人工待验：上传 `private/drive-export/` 至 Google Drive 供 Gemini Live 读取；iPhone 教材页首次点「拉取云端词汇建议」填入 Sync Token 完成真机一键拉取。


> 2026-12-27 16:40 UTC+08 · M8 PASS。新增 Streamable HTTP（`127.0.0.1:8131`，`stateless_http=True`）与独立 OAuth 2.1 授权（`tools/englishlex_mcp/oauth.py`，scrypt 口令校验、RFC 9728 / RFC 8414 发现、RFC 7591 动态注册、PKCE S256、Refresh 轮换、Revoke 吊销、Host 防重绑定）。`test_http_oauth.py` 与 `test_stdio.py` 全通过；复用现有 Cloudflare Tunnel 新增 `english-mcp.vietlex.bond`（不动 VietLex 路由与凭据），公网 `/health`（276 课）、OAuth 发现端点及 `/mcp` 未授权 401 全部通过；Gemini 网页端完成自定义应用关联与 OAuth 登录授权（`POST /token` 200、`ListToolsRequest` 200），Gemini 手机端实测调用 `get_lessons`（新概念第二册第 2 课）与 `upsert_vocabulary`（写入 `nce.b02.l002/s4` `lunchtime` 至 `private/mcp/EnglishLex-vocabulary.json`）端到端通过。


> 2026-12-27 15:45 UTC+08 · M7 PASS。已集成 `tools/englishlex_mcp`（仅 `get_lessons`、`upsert_vocabulary`），通过 `.work/lex-mcp/bin/python tools/englishlex_mcp/test_stdio.py`、新概念四册 r2 实料 stdio 验证，以及 Antigravity 真实 MCP 通道实测（自动热加载 `~/.gemini/config/mcp_config.json`，仅发现 2 个工具，`get_lessons` 实读第二册第 1–3 课、`upsert_vocabulary` 幂等写入 `private/mcp/EnglishLex-vocabulary.json` 均通过）；合入 `ios-import.patch`（`ios/EnglishLex/Pages.swift`）后 `./scripts/verify.sh`（内容 9/9、Swift 8/8、XCUITest 3/3）及 `LEX_CHECK_NCE=1 swift test`（9/9）全通过；真机更新前备份 `private/phone/before-m7.sqlite`，签名编译原位安装至 iPhone 18 Pro Max 并以 `--verify-nce` 复核四册 348 课号/276 音轨/6040 双语时段通过（`private/phone/check-m7.txt`），已有学习记录未改动。人工待验：iPhone 隔空投送 `private/mcp/EnglishLex-vocabulary.json` 实点「教材 → 导入词汇建议 → 打开第二册第 1 课 → 关闭遮挡原文」。


> 2026-12-27 14:14 UTC+08 · M6.phone PASS。iPhone 18 Pro Max 已完成签名原位更新，机内导入四册后重启复核 348 课号、276 条录音摘要、6040 个双语时段，临时包已清除。原库备份与两次一致的回执保存在 Git 忽略的 private/phone。Debug 版仅显式开发启动参数 --import-nce 或 --verify-nce 触发专项流程。后续仍需人工验收真机听感、耳机、锁屏、录音及中断。以下旧记录以此为准。


> 2026-12-27 00:13 UTC+08 更新，M6.NCE PASS。见 [四册实料验收](NCE.md)。已导入模拟器，重开验证 276 条音频、348 个课号、6040 个双语时段。Python 9/9、LEX_CHECK_NCE=1 swift test 9/9。原验收基线和下方历史事件保留。


2026-12-26，Mac mini arm64，UTC+08。测试入口在仓库根目录。只把实际执行的范围标为 PASS。

| 项目 | 状态 | 复现和观察 |
|---|---|---|
| 工具链与初次构建 | PASS | scripts/doctor.sh，Python 3.11.4、Xcode 27.2、Swift 6.4.2 |
| 原创样课 | PASS | scripts/build-demo.sh，3 篇、9 句、3 个独立 M4A，校验时间轴和词位，见 fixtures/demo.report.json。demo 修订 2 每课附一题，按题提交后显示错因和迁移任务 |
| 内容 | PASS | scripts/test-content.sh，7 项。断行、缩写、数字、引号、双语 LRC、批处理、重复课、异常时间轴、知识点缓存、分册和文件续传 |
| 核心 | PASS | swift test，8 项。testCycle、testRevision、testSchedule、testCoach、testBackupMigration、testUnsafeArchive、testDayAndFirstAnswer、testVersion |
| iOS 文本闭环 | PASS | scripts/test-ios.sh，iPhone 15 Pro iOS 17.0。testStudy 点击播放，输入错答，结束进程再启动，显示到期 1，选择 Good 后无到期卡。testReader 关闭遮挡、点词、登记阅读卡。testWriting 输入英文首稿、锁定、自评、回看 |
| 迁移与恢复 | PASS | 创建 v1 空库后迁移至 v2，独立内存库恢复，核对课程音频、收藏、作答 UUID、卡片到期、日志。截断和缺少关联的备份未覆盖现库。尚未人工在文件 App 中往返带真人录音的备份 |
| 文件陪练 | PASS | 合成响应解析、无效 JSON、未知引用、按任务去重、模拟 HTTP 429 后重试、取消路径。未使用真实凭据 |
| 干净目录演练 | PASS | 将 Git 未忽略的源码复制至 .work/handoff，全新 venv 安装 requirements，运行 ./scripts/verify.sh 返回 0。使用同机 Xcode 和包缓存。此演练在新增本地词性分析和样课修订 2 前进行，后续在根目录回归 |
| 独立接手 | BLOCKED | 未由另一位开发者或全新会话实操，不能以同一会话自检代替 |
| 真实教材 | PASS | 2026-12-27，四册真实朗读与字幕逐条校验，导入模拟器。见 NCE.md。未人工逐句核听 |
| 真机 | BLOCKED | 无个人签名配置，未安装或操作实体 iPhone。模拟器点击播放未验证听感、音频质量和硬件行为 |
| 真实联网 | BLOCKED | 未确认用户 API 模型、密钥或额度。未向 Google 发送任何用户资料 |

## 后续人工验收

1. 在测试 iPhone 签名安装后全程开飞行模式。按 PLAN §9 做首次盲听、点词、错误听写、杀进程重开、独立阅读卡与听辨卡隔离。验证切换深色、最大动态字体和 VoiceOver。
2. 测试锁屏、前后台切换、耳机拔出、电话打断与手动恢复，分别授权和拒绝录音。检查 30 天清理、长期收藏与临时回放。导出带真实录音备份到私人位置，在独立设备或隔离库恢复核对。
3. 按 README 对第二册前 3 课逐句校对，检查多人对话与课号映射，再分包扩展四册。对 PDF/OCR、MP3、授权 URL 断点续传进一步做实料回归。
4. 在 API 项目核验可用模型后，仅用原创答案做一次已确认的最小请求。检查接收反馈、取消、重复导入和首稿一致性。单独记录费用。
5. 由接手人只读仓库文档，在全新目录执行 README 和 HANDOFF。把差异、命令、时间、设备与失败项追加至本文件。
