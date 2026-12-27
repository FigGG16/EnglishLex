# V1 验收记录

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
