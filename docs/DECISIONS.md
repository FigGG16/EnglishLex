# EnglishLex 技术决策

## 2026-12-26 · iOS 17 个人版

- 现场 Xcode 27.2 (27B52)、Swift 6.4.2、Python 3.11.4。保留 iOS 17 和 Swift 5 语言模式。模拟器安装 iOS 17.0、17.4、27.2，回归目标为 17.0 的 iPhone 15 Pro。发现一台 iOS 27.3 真机，未配置个人签名，未安装。源码根目录与 Git 基线见 HANDOFF。
- 使用根 SwiftPM 的 Lex 模块和四个源码目录。iOS target 编译同一份代码。SwiftPM 用 Package.resolved 固定 MIT swift-fsrs 6.0.0、ZIPFoundation 0.9.19。Xcode 首次独立拉取远程包停滞，故工程直接使用根 .build/checkouts 的本地包，先跑 swift package resolve。替换版本要同时跑 swift test 和模拟器，不能只更新工程。Xcodegen 未安装，工程用已有 Ruby xcodeproj 生成。无须重新生成即可打开。
- 采用系统 SQLite3 和 FTS5，减少第三方依赖。Swift Codable 存储分类型记录，课程内以嵌套句子、知识点和出现位置代替多表联结。模型边界使用 Scheduler、Provider，UI 当前直接调用 Store 和 Player。该做法降低首版迁移工作量，但查询统计和大型课程的内存成本高于规范化分表。下一次结构调整建议逐步迁移媒体至内容寻址文件和流式备份。
- 使用 FSRS-6 固定默认权重，事件日志写入算法版本。每天新卡数量和以每分钟两张估算的积压预算取较小值。若更换算法保留日志和旧状态，通过新版本迁移回放验证，不重置用户卡片。
- 对外发送默认关闭。API 采用 [Gemini generateContent](https://ai.google.dev/api/generate-content)，使用 [官方密钥说明](https://ai.google.dev/gemini-api/docs/api-key) 中的请求头，不预置模型。可用性需要用户 API 项目通过 [模型列表](https://ai.google.dev/api/models) 核验。联网失败时切回文件方式。无后台模型服务，不读取 VietLex。
- 回退前导出当前数据，保留现库。v1 数据库迁移时自动生成同目录独立备份，旧代码只在独立副本上读取对应版本；不要把旧数据覆盖到继续学习后的库。课程更新采用修订号递增，旧文本保留在 history。

## 2026-12-27 · M8 远程 Streamable HTTP MCP 与独立 OAuth 2.1

- 保留 `tools/englishlex_mcp/server.py` 默认 `stdio` 模式供本机 Antigravity 使用，新增 `--transport streamable-http`（`stateless_http=True`，监听 `127.0.0.1:8131`，路径 `/mcp`），通过现有 Cloudflare Tunnel 新增独立子域名 `english-mcp.vietlex.bond`，不覆盖或共用任何 VietLex 路由与凭据。
- 采用 `mcp==1.29.0` 内置 OAuth 2.1 框架与独立 `EnglishLexOAuthProvider`（`oauth.py`）：支持 RFC 9728 / RFC 8414 发现、RFC 7591 动态客户端注册、PKCE S256、独立 scrypt 口令登录授权页（`/login`）、Refresh Token 轮换与 Token 吊销；口令散列与 Token 状态分别存于 Git 忽略的 `private/mcp/oauth_secret.json` 与 `private/mcp/oauth_state.json`（权限 `0600`）。
- 开启 `TransportSecuritySettings` DNS 重绑定保护，仅允许 `127.0.0.1:*`、`localhost:*` 与 `english-mcp.vietlex.bond`。使用 `stateless_http=True` 以兼容云端 Gemini 跨节点无状态调用。回退方式：停止 `scripts/run-mcp-http.sh` 并在 Cloudflare 控制台移除 `english-mcp.vietlex.bond` 路由即可，不影响本地 `stdio` 模式与 iOS 学习库。

## 2026-12-27 · M9 Google Drive 分课导出与 iOS 只读云端拉取

- 使用 `tools/content/export_drive.py` 从 `private/nce/` 四册课包生成只含原文、句子 ID 与译文的 Markdown 文件至 Git 忽略的 `private/drive-export/`，供 Gemini Live 通过 Google Drive/Docs 语音陪练读取，原课包与音频不上传。
- 在 `tools/englishlex_mcp/server.py` 增加只读 `GET /api/vocabulary`，采用独立于 OAuth 登录口令的 Sync Token（scrypt 散列存于 `private/mcp/sync_secret.json`）；iOS 端将 Sync Token 存于本机 Keychain（`EnglishLex.MCPSync`），拉取后复用原有课句校验与预览确认弹窗，不自动改写已有复习卡与 FSRS 状态。

## V2 · M10

客户端按 v1 协议实现，原 MCP 服务、OAuth、隧道、Drive 导出与令牌不参与测试。用新建 iOS 17 模拟器和副本隔离迁移；合成请求只通过注入的传输执行。保持五个 Tab，新流程集中在复习。原工具和旧教材快照的行为见 DATA.md。

## M11–M15 · 离线优先

- 本地 records 继续使用 Codable。更改恢复契约后版本升至 3。词义相同的相近建议由用户显式关联，原证据不改写。高确定性旧词卡匹配名称、技能与非空义项，模糊项须手选。已评分、已关联旧卡或已有小测历史时保护卡片。
- 知识点、能力与题型独立。原音听写需要精确课句和时间段，合成示范只在明确标识时使用。自由表达与发音由本人自评。题目变更保留旧答卷与原卡排期。
- 小测以题型与来源剩余配额做贪心选题，各知识点最多一次。来源按当前课、历史错误和会话计算，旧词汇无匹配来源时作为额外练习。题库不足允许短测。强化使用同一张已确认卡，未到期也只加练，绝不调用 grade 或 record。
- 新观察拉取在 M17 前关闭。文件与网络共享校验器，文件不更新网络进度。旧词汇快照只在确认后替换，未安装教材的建议保留为待关联。M16–M17 见 MCP-HANDOFF.md。
