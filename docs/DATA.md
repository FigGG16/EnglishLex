# 数据字典和恢复

## 课程 ZIP v1

见 schemas/manifest-v1.json、schemas/lesson-v1.json 和 PLAN §4.3。生成后用 `unzip -p fixtures/demo.zip lessons/demo.b02.l001.json` 查看完整例。book 是本实现新增必填字段。最小无音频课如下。

```json
{"lessonId":"pilot.b02.l001","book":2,"lessonNumbers":[1],"title":"A walk","audio":null,"sentences":[{"id":"s1","text":"I left home early."}],"points":[]}
```

manifest.json 列出版本、包 ID、修订、来源、edition、课号映射及业务文件。checksums.json 为除自身外各路径到 SHA-256 的映射。lessons/ 只接受稳定 ID 对应的 JSON，media/ 只接受 MP3、M4A。多课可引用同一路径。单条上限 100 MB，总解压 512 MB，最多 5000 项。逐条读入隔离内存，拒绝目录、符号链接、重复、越界、摘要不符或无效引用，验证后才写入事务。摘要用于检测损坏，不能证明文件来源。

startMs、endMs 为毫秒，时间区间单调且互不重叠，缺任一端不能逐句定位。原声不可对齐时使用整课和设备朗读。词位基于 UTF-16，左闭右开；表情可能占两个单位。词元、词性优先由 macOS NaturalLanguage 分析，非 Mac 使用有限规则，遇到歧义通过预览课对象的 dictionary 覆盖，例如 `{"s1:bank":{"lemma":"bank","pos":"noun","sense":"river-bank"}}`。分册和总频次以本次生成的全部课文为统计范围。原文、译文、speaker、location 和 raw 来自原始输入。AI 结果在缓存中单独审核。

## SQLite user_version 2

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

## 备份 JSON v2

我的 → 存储与备份 → 导出完整备份。JSON 外层含 data 和 checksum，内部为 Snapshot(version, rows, voices)。包含课程音频与 Voice/*.m4a，排除临时回放、钥匙串、系统设置。恢复先校验摘要和录音名，再于事务内检查课程归属、卡片和日志，失败回滚。替换前保存 Application Support/before-restore.json，旧录音不主动删除。恢复旧版程序前先单独拷贝备份，正式恢复使用相同版本的导入入口。建议先在隔离模拟器验证。自动化复现用 swift test --filter testBackupMigration。不要手工改库或上传个人备份。
