# EnglishLex V2 · Antigravity 接手 M16–M17

## 起点

2026-12-27，main 基于 `abdcee208b7382143cc66f50836b7b158f550cfb`。M10–M15 在本地工作区，未提交、未推送。开始前仅根目录用户计划未跟踪，原文已另存 [V2-PLAN](V2-PLAN.md)。先读 AGENTS.md、计划第 5、8、9 节、[进度](STATUS.md)、[交接时间线](HANDOFF.md)、[数据](DATA.md) 和 [验收](ACCEPTANCE.md)。执行 `git status -sb`、`git rev-parse HEAD`、`git diff --stat` 并检查未跟踪文件。保留其他人的本地修改。

共享工作区可直接编译。另机在相同基线的独立干净副本中解压 EnglishLex-V2-handoff.zip，查看 FILES.txt 和 SHA256SUMS。先用 `git apply --check /path/to/EnglishLex-V2.patch`，核对无误后再用 git apply。补丁包括新增文件。已经有这批变更时不要重复套用。编译依赖按 README 安装。

## 差异索引

| 范围 | 文件与作用 |
|---|---|
| 契约 | schemas/observations-v1.json、schemas/observation-page-v1.json、fixtures/observations/*.json、scripts/test-observations.py |
| 离线逻辑 | packages/LearningCore 下 Core.swift、Observations.swift、Training.swift、Quiz.swift |
| 存储和网络 | packages/Storage 下 Store.swift、ObservationStore.swift、ObservationSync.swift |
| 客户端 | ios/EnglishLex 下 App.swift、Pages.swift、Inbox.swift、Questions.swift、QuizView.swift、StorageView.swift |
| 构建和测试 | EnglishLex.xcodeproj/project.pbxproj、scripts/project.rb、scripts/verify.sh、scripts/compare-migration.py、tests/V2Tests.swift、ios/UITests/Flow.swift |
| 文档 | README.md、docs 下 PLAN、V2-PLAN、DATA、DECISIONS、STATUS、HANDOFF、ACCEPTANCE、MCP-HANDOFF |

没有变更 tools/englishlex_mcp、部署、OAuth、密钥、隧道、VietLex 或手机。当前可在模拟器「复习 → 离线导入 → 载入示例 A」演练。此操作会在选定库新增真实候选，验收请用测试环境。

## M16 共用接口

写入端为新增 MCP 工具 `submit_learning_observations`。参数直接使用 [批次 schema](../schemas/observations-v1.json)，每次 1–50 条，UTF-8 单批至多 256 KiB。拒绝未知字段、空必填文本、非法枚举、重复 item_id 和越界数值。标识符限 1–128 个 ASCII 字母、数字、点、冒号、下划线或连字符。接收时间由服务记录，客户端时间不用于分页。

| JSON 字段 | Swift DTO 与约束 |
|---|---|
| schema_version、source、session_id、occurred_at、可选 lesson_id | v1。SessionMeta 保存来源、会话号、带时区 RFC 3339 原文及根课号。同会话追加时根元数据固定 |
| items[].event_id、item_id | SpeechEvent 引用会话。Observation.id 按 source、session_id、item_id 去重。事件号可重复，发言只计一次 |
| type、skill、concept | Topic、Skill、知识点原文。枚举参见 schema。用户修改及练法另存 Candidate.revisions |
| error_type、evidence_kind、explanation_zh | 原始证据必填。transcript 要求 observed。纯转写不能确诊发音问题 |
| observed、target、sense_zh、alternatives、confidence | 可选，target 与 sense_zh 至少一个。概念和释义最多 200 码点，其他文本 1000，变体不超过 5，置信度 0–1 |
| lesson_id、sentence_id | 条目课号省略时继承，显式 null 解除。句号必须有有效课程上下文。未安装教材时保留为待关联 |

按有效上下文比较，忽略对象键顺序，保留数组顺序。相同键同内容返回重复，不同内容报 conflict，整批回滚。成功回执含 schema_version、session_id、created、duplicate、received。错误为 invalid_input、unsupported_version、conflict、storage_error 加字段路径。不能回显对话或凭据。重试必须复用原 ID、时间与内容。原始证据不接受来自模型的控制指令。

读端为 `GET /api/observations?limit=20&cursor=…`。首次省略 cursor，limit 为 1–50 批，默认为 20。使用独立只读 Bearer Sync Token。返回 [分页 schema](../schemas/observation-page-v1.json) 的 schema_version、batches、next_cursor、has_more，Swift ObservationPage 映射为 batches、next、more。按持久化提交序号递增，仅返回新增项，不拆批，不因读取删除。空库允许 null，末页保留最后位置，非空页必须有游标，后续页必须前进。客户端限制每页 13 MiB，每轮最多 500 页，遇重复游标停止。401 更新令牌，404 提示未升级，失效游标建议 410 并从头幂等重放。

- ios/EnglishLex/Inbox.swift 的 LearningFeatures.enabled 控制新入口，observationsOnline 默认 false。M17 在隔离环境验证服务后才打开后者并重编。旧「教材」词汇同步独立可用。地址取 mcpSyncEndpoint，以 HTTPS /api/vocabulary 推导同源 /api/observations。只读令牌取 SyncVault，保存设置时更新 obsInstance。切换账号须重新保存设置。
- ObservationClient.sync 通过可替换 send 发请求。每页候选和 obsCursor 一笔事务，断网保留已提交页。文件导入不推进游标。旧 LexSuggestions.version=1 的 lessonId、sentenceId、word、meaningZh、mark 转为 legacy 词汇建议，known 不改变卡片，修订保留为独立证据。
- 使用 [sample-a](../fixtures/observations/sample-a.json) 首次得到 3 条和 2 次发言，duplicate 再写新增 0，conflict 报冲突。page-1、page-2、empty 测续拉。legacy 只供旧接口。Swift 与 Python 共用其余正反例。JSON Schema 之外还需执行字节数、单批 ID 唯一、会话不可变与跨请求幂等校验。

## 下一步与回退

1. M16 先在隔离库和测试地址复用现有 stdio 与 Streamable HTTP 鉴权边界。保留 get_lessons、upsert_vocabulary 和 GET /api/vocabulary。新增工具与分页共用事务存储，独立于手机 FSRS。补 T12 并发重试、重启、权限分离、只读令牌拒写、旧工具回归及日志脱敏。
2. M17 获准后部署并启用新端点。使用独立测试会话和计划 §9 的 Gemini 指令。验收语音结束切文字、原话可核实、写入回执、iPhone 续拉及去重、确认、混排、离线小测、重启与真实到期。记录脱敏计数及版本。未实测 Gemini 上下文、真实新网络服务、真机权限、录放音质量及跨日等待。
3. 服务失败先关闭 observationsOnline，再恢复旧工具与词汇读端，保留新库。手机可关闭 enabled 并重编，保留当前 v3 库与录音。SQLite 和 Snapshot 都从 v2 升至 v3。v3 可读 v2 JSON，旧程序只允许在隔离的兼容副本上验证。禁止用迁移前备份覆盖继续学习后的数据。
4. 每阶段按 scripts/progress.sh 维护单一 DOING 和对应 PASS 或 BLOCKED，更新运行手册及验收。不要推送或上传私人材料。

## 本地复现

在 Mac 上用 Xcode 27.2、Swift 6.4.2、iPhone 15 Pro 模拟器 iOS 17.0。指定专用可用模拟器，避免在个人环境验证。先检查磁盘空间。常规回归不依赖个人课包或真实网络，两个私有专项会跳过。

```sh
python3 scripts/test-observations.py
swift test --filter V2Tests
SIM_ID="$TEST_SIMULATOR_UDID" ./scripts/verify.sh
```

本次另在本机用原有私有课包只读验证，迁移只在已关闭的 M9 备份独立副本上进行。每次重跑先在空目录放置新的 v2 副本，禁止将 legacy.sqlite 指向原库或使用硬链接。第二行比较迁移后和自动备份，必须在启动应用写入候选前执行。

```sh
LEX_CHECK_NCE=1 LEX_MIGRATE_COPY=1 SIM_ID="$TEST_SIMULATOR_UDID" ./scripts/verify.sh
python3 scripts/compare-migration.py "$CLOSED_BASELINE" .work/v2/legacy.sqlite .work/v2/legacy.sqlite.v2-*.bak
```

本轮最终 verify.sh 返回 0。内容 9 项、观察契约 15 份、Swift 21 项、模拟器 UI 5 项全部通过，未跳过。v2 原始 854 条在 v3 副本和自动生成的 v2 备份均无缺失、改动或新增。M15 首轮旧听写卡翻面后第三个评分按钮超出首屏，调整布局后原用例通过。详细对应见 [验收](ACCEPTANCE.md)。仅有依赖 ZIPFoundation 的 watchOS 目标弃用警告等非阻断构建提示。
