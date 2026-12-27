# 数据字典和恢复

## 课程 ZIP v1

见 schemas/manifest-v1.json、schemas/lesson-v1.json 和 PLAN §4.3。生成后用 `unzip -p fixtures/demo.zip lessons/demo.b02.l001.json` 查看完整例。book 是本实现新增必填字段。最小无音频课如下。

```json
{"lessonId":"pilot.b02.l001","book":2,"lessonNumbers":[1],"title":"A walk","audio":null,"sentences":[{"id":"s1","text":"I left home early."}],"points":[]}
```

manifest.json 列出版本、包 ID、修订、来源、edition、课号映射及业务文件。checksums.json 为除自身外各路径到 SHA-256 的映射。lessons/ 只接受稳定 ID 对应的 JSON，media/ 只接受 MP3、M4A。多课可引用同一路径。单条上限 100 MB，总解压 512 MB，最多 5000 项。逐条读入隔离内存，拒绝目录、符号链接、重复、越界、摘要不符或无效引用，验证后才写入事务。摘要用于检测损坏，不能证明文件来源。

startMs、endMs 为毫秒，时间区间单调且互不重叠，缺任一端不能逐句定位。原声不可对齐时使用整课和设备朗读。词位基于 UTF-16，左闭右开；表情可能占两个单位。词元、词性优先由 macOS NaturalLanguage 分析，非 Mac 使用有限规则，遇到歧义通过预览课对象的 dictionary 覆盖，例如 `{"s1:bank":{"lemma":"bank","pos":"noun","sense":"river-bank"}}`。分册和总频次以本次生成的全部课文为统计范围。原文、译文、speaker、location 和 raw 来自原始输入。AI 结果在缓存中单独审核。

## SQLite user_version 2（M9 历史）

位置为 App Application Support/study.sqlite，测试使用单独 UUID 文件。v1 建 records(kind,id,body)，复合主键保证实体唯一。v2 建 FTS5 search，按课程标题、课号、句子和译文重建。body 使用 JSONEncoder，Date 为相对 2001-01-01 UTC 的秒数。学习日按当前日历计算。

| kind | 主键及内容 |
|---|---|
| imports、digest、owner | 包 ID → manifest、摘要，课程 ID → 包 ID |
| lessons、history、media | 课程 ID → 课文、词位和证据，旧课 ID 加替代修订号 → 快照，包 ID 加相对路径 → 音频字节 |
| settings | current → 课、句、模式、预算、阈值和录音偏好 |
| attempts、drafts、mistakes | UUID 和任务复合 ID，答案、提示、原因、耗时、自评或听写结果、录音文件名 |
| cards、pending | 课程、项或语义标识、能力组合唯一。包含 FSRS 卡状态、创建时间、暂停位 |
| review_logs | UUID、卡 ID、评级、算法、操作与到期时间，同事务更新卡和错题 |
| favorites、notes、kept | 课收藏、课笔记、录音长期保留标识 |
| tasks、ai_runs、coach_notes | 陪练任务、按 taskId 去重的反馈、自由笔记 |

## 备份 JSON v2（M9 历史）

我的 → 存储与备份 → 导出完整备份。JSON 外层含 data 和 checksum，内部为 Snapshot(version, rows, voices)。包含课程音频与 Voice/*.m4a，排除临时回放、钥匙串、系统设置。恢复先校验摘要和录音名，再于事务内检查课程归属、卡片和日志，失败回滚。替换前保存 Application Support/before-restore.json，旧录音不主动删除。恢复旧版程序前先单独拷贝备份，正式恢复使用相同版本的导入入口。建议先在隔离模拟器验证。自动化复现用 swift test --filter testBackupMigration。不要手工改库或上传个人备份。

## M10 基线核对

abdcee2 的 SQLite 和 Snapshot 均为 v2。主表 records 以 (kind,id) 为键，body 为 Codable JSON。Flash 原有课句、技能、FSRS Card、暂停和创建时间，Attempt 保存原答和提示，Review 以 event 作幂等键。启动 reload 与 issue 均会尝试释放 pending。旧词汇建议以 mcpSuggestions/current 为整份快照，Reader 按课筛选。课程与音频只在设备端事务写入。独立复制的 M9 备份 quick_check 正常，含 279 课、279 条媒体以及旧卡、复习历史、收藏、设置和词汇快照。未对原库执行迁移。

## M11–M15 · 当前 SQLite 和 Snapshot 均为 v3

课程和词汇格式仍为 v1。首次打开 v1/v2 文件库时用 VACUUM INTO 生成同目录独立的 .v版本-UUID.bak，检查 quick_check、版本及 records 可读性，再在事务内升级。失败保留旧库与备份。首次启动预留至少一份完整数据库及临时文件的空间。旧库原有记录逐字节保留，应用启动后才适配旧词汇并按原预算释放待发卡。旧 JSON 备份 v2 与 v3 均可恢复。导入先检查摘要、实体关联、媒体、历史和录音路径，失败回滚。恢复清除 obsCursor，重放时按原 ID 去重。未知 kind 随 records 保存。不要把完整备份、录音或学习数据放入 Git。

| records.kind | 主键及用途 |
|---|---|
| obsSession / obsEvent | source 与 session_id 组成会话键，事件再附 event_id。时间保留原时区文本 |
| observation / candidate | 会话键加 item_id。前者保存有效课句与不可变证据，后者保存用户 revisions、status、conceptID |
| concept | 本地 UUID，包含类型、名称、释义、别名、课与证据 ID 集合 |
| training | conceptID 和 skill，保存 sourceID、题面版本及原卡或新卡 ID。待补材料时题面和卡号均为空 |
| pending / cards | 旧 ID 不变，新建卡使用 concept 前缀加训练键。Flash.lesson 和 line 可空。释放时遵守每日卡数与分钟预算 |
| review_logs / reviewAnswer / trainingMistake | 正式 event 关联 FSRS 日志、新题作答和重来项。原有课内 Attempt、mistakes 独立 |
| quiz | UUID 对应一份有序试卷，含题面、来源、原答锁、评分、交卷时间及强化关联。强化复用已有卡，仅加一次额外练习 |
| obsCursor | v1、观察端点和本地服务实例标识的摘要，含最后成功时间及不透明游标。凭据单独使用 Keychain |

Question 保存 id、version、conceptID、evidenceID、topic、skill、format、prompt、answer、variants、explanation、lesson、line、media。ResponseRecord.id 即 attempt_id，包含 Question 快照、原答、hint、skipped、correct、scorer、seconds、date 和互斥的 reviewEvent / quizID。独立答对只计非跳过、未提示且答对，分母为有结果的作答。自评、提示和跳过按原始次数展示。
