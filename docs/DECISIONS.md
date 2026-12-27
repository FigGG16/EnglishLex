# EnglishLex 技术决策

## 2026-12-26 · iOS 17 个人版

- 现场 Xcode 27.2 (27B52)、Swift 6.4.2、Python 3.11.4。保留 iOS 17 和 Swift 5 语言模式。模拟器安装 iOS 17.0、17.4、27.2，回归目标为 17.0 的 iPhone 15 Pro。发现一台 iOS 27.3 真机，未配置个人签名，未安装。源码根目录与 Git 基线见 HANDOFF。
- 使用根 SwiftPM 的 Lex 模块和四个源码目录。iOS target 编译同一份代码。SwiftPM 用 Package.resolved 固定 MIT swift-fsrs 6.0.0、ZIPFoundation 0.9.19。Xcode 首次独立拉取远程包停滞，故工程直接使用根 .build/checkouts 的本地包，先跑 swift package resolve。替换版本要同时跑 swift test 和模拟器，不能只更新工程。Xcodegen 未安装，工程用已有 Ruby xcodeproj 生成。无须重新生成即可打开。
- 采用系统 SQLite3 和 FTS5，减少第三方依赖。Swift Codable 存储分类型记录，课程内以嵌套句子、知识点和出现位置代替多表联结。模型边界使用 Scheduler、Provider，UI 当前直接调用 Store 和 Player。该做法降低首版迁移工作量，但查询统计和大型课程的内存成本高于规范化分表。下一次结构调整建议逐步迁移媒体至内容寻址文件和流式备份。
- 使用 FSRS-6 固定默认权重，事件日志写入算法版本。每天新卡数量和以每分钟两张估算的积压预算取较小值。若更换算法保留日志和旧状态，通过新版本迁移回放验证，不重置用户卡片。
- 对外发送默认关闭。API 采用 [Gemini generateContent](https://ai.google.dev/api/generate-content)，使用 [官方密钥说明](https://ai.google.dev/gemini-api/docs/api-key) 中的请求头，不预置模型。可用性需要用户 API 项目通过 [模型列表](https://ai.google.dev/api/models) 核验。联网失败时切回文件方式。无后台模型服务，不读取 VietLex。
- 回退前导出当前数据，保留现库。v1 数据库迁移时自动生成同目录独立备份，旧代码只在独立副本上读取对应版本；不要把旧数据覆盖到继续学习后的库。课程更新采用修订号递增，旧文本保留在 history。
