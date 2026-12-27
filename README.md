# EnglishLex · 英语精学助手

## 版本边界

- 离线课程、FSRS 与学习记录由 iOS 本机管理。旧 JSON 陪练在「我的 → 陪练与模型」使用任务 ID 回传反馈。
- M7–M9 已随 `abdcee2` 进入 main。现有 MCP 工具为 `get_lessons` 和 `upsert_vocabulary`，Drive 导出供阅读。「教材」保留原有词汇 JSON 导入和使用独立只读令牌的 GET /api/vocabulary。
- [V2 计划](docs/V2-PLAN.md) 的观察协议与旧词汇快照独立。新端点默认关闭，M16 服务实现与 M17 真机联调尚未验收。


## 试用 V2

打开「复习 → 离线导入 → 载入示例 A」，核对预览后导入。进入「待确认」，分别确认 have lunch 和一般现在时错误。返回复习页逐题作答，查看参考后选择四档评分。进「课后小测」可选择优先课程或自由对话。锁答后退出，回来从历史续答。建议用独立模拟器体验，示例也会写入当前学习库。

本地验收与 M16–M17 接手说明见 [MCP 交接](docs/MCP-HANDOFF.md)。首次升级会生成旧库副本，确保本机有足够空间。[恢复说明](docs/DATA.md) 包含 SQLite 与 JSON 备份版本。

## 应用说明

个人 iPhone 离线学习应用，最低 iOS 17。首次启动直接装入三篇原创样课。《The last train》《An unexpected stop》《A delayed build》均使用本机合成语音。仓库不含商业教材。

## 从空目录开始

在 Mac 安装完整 Xcode、iPhone 模拟器、Python 3.11+、ffmpeg 与系统英语语音 Samantha。可选 Poppler 解析 PDF，Tesseract 识别扫描页。首次解析 Swift 包和安装 Python 依赖需要网络。下面命令均在包含 Package.swift 的仓库根目录运行。

```bash
# 已有工具可跳过对应安装
brew install python@3.11 ffmpeg poppler tesseract
python3.11 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
./scripts/doctor.sh
swift package resolve
./scripts/build-demo.sh
./scripts/test-content.sh
swift test
./scripts/test-ios.sh
open EnglishLex.xcodeproj
```

日常回归只需 `./scripts/verify.sh`，依次执行工具检查、生成 demo.zip、Python 测试、Swift 测试、模拟器构建与 XCUITest。成功末尾出现 `** TEST SUCCEEDED **` 和 `PASS scripts/test-ios.sh`。返回 1 时先查看最早 FAIL，2 表示环境缺项。仅缺 OCR 不影响样课。用 `SIM_ID=模拟器UUID ./scripts/test-ios.sh` 指定设备。测试以 UUID 选择独立 SQLite 文件。无 Mac 可用 Python 对自有测试数据跑 content.py，无法执行系统语音合成和 Xcode。

在 Xcode 选择 EnglishLex scheme 和 iPhone 模拟器，按 ⌘R。若缺 FSRS 或 ZIPFoundation，先在根目录执行 `swift package resolve`，再重开项目。若缺 demo.zip，检查 `say -v '?'`、ffprobe 与 Python 依赖后执行 build-demo。工程已生成，只有新增文件或更换项目设置时才需要 Ruby xcodeproj 1.24.0 及 scripts/project.rb。重新生成前核对自定义签名设置。真机在 Signing & Capabilities 选择个人团队和唯一 Bundle ID。无需把团队、密钥写进仓库。

## 试学

1. 今日选择时长，可在调整计划中改预算、新卡上限和目标。盲听两遍后先交大意，再进入教材关闭遮挡，点词选能力。底部有可跳过的起点测试及每周陌生材料。
2. 训练中选听写、跟读或写作。开放题先锁定作答再自评。拒绝麦克风仍可打字。答错后回今日进入复习，显示答案并选择四档。复习卡按能力独立，录音回放不代表发音评分。
3. 我的 → 陪练与模型。复制任务交给任意模型，按任务指定格式粘贴或导入 JSON，核对后确认。原答只保留在记录中。可选 Gemini 需单独开通 API，在本次页面开启，填入可用模型 ID，保存密钥并确认发送内容。费用和可用模型以自己的 API 项目为准。
4. 我的 → 存储与备份。导出含媒体的 JSON 至私人位置。恢复会替换课程和学习记录，先导出当前数据。备份包含个人答题和录音，请勿提交或公开。

## 自有教材

使用 Git 忽略的 private/。先用第二册前 3 课，确认逐句后再扩展。每课放同名 .lrc 与 .mp3/.m4a，或使用 UTF-8 .txt、可复制文字的 .pdf、结构化 .json。一个课号只放一种文本来源。文件名末尾数字作为默认课号。文本可含 Book 2、Lesson 1 Title、A: Hello. 等标记。LRC 支持同时间戳中英文两行或英文 | 中文。共享录音和多课映射在预览 JSON 校正。没有音频时保留文本，缺时间轴时只能整课播放原录音。

```bash
mkdir -p private/pilot
printf 'Lesson 1 A morning walk\nI left home early.\n' > private/pilot/01.txt
python3 tools/content/content.py private/pilot --id pilot --book 2
# 校对 private/pilot/_preview.json，查看 _ocr.json，扫描页可在首次解析时加 --ocr
python3 tools/content/content.py private/pilot --id pilot --build --revision 1
```

将 _course.zip 通过文件 App 交给教材 → 导入。校验报告在 _course.report.json。修订时沿用 packId、lessonId、句子和知识点 ID，递增 revision。预览以独占创建保护人工修改，重新解析请使用新目录。分批使用不同包 ID，尽量将单包控制在几十 MB 以内。导入及备份在内存中处理，大量音频需先用小包在目标设备试验。

授权来源可单独使用 `python3 tools/content/acquire.py private/inventory.json private/pilot` 盘点，核对空间后加 --apply。清单为数组，每项含 name、source（授权 HTTPS 地址或本地路径）、bytes 和 sha256。失败保留部分文件，可重跑。不要把含签名链接的清单放入教材输入目录。

批量陪练使用 `python3 tools/content/coach.py private/pilot/_preview.json private/cache --model file`。将每课 .request.json 交给获准使用的模型，把结果存成同前缀 .reply.json 后重跑。人工将 .cache.json 的 state 从 draft 改为 checked 或 rejected。用 --merge private/enriched.json 输出核对结果，检查后另存为新目录的 _preview.json 并复制对应音频再打包。缓存按输入、提示版本、模型和参数隔离。不要向未经授权的服务提供教材。

接手请看 [AGENTS.md](AGENTS.md)、[当前状态](docs/STATUS.md)、[交接](docs/HANDOFF.md)、[验收](docs/ACCEPTANCE.md)。

### 私有仓库与本机签名

克隆后在根目录运行上面的依赖解析和样课生成命令。真机签名优先在根目录新建已忽略的 `Signing.local.xcconfig`，填写一行 `DEVELOPMENT_TEAM = 你的团队ID`。请勿将开发者信息直接写入已跟踪的工程文件。课程包、手机数据和私有签名配置均须本地保管。
