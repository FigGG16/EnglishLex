# 四册资源接入 · 2026-12-27

> 2026-12-27 14:14 UTC+08 · M6.phone PASS。iPhone 18 Pro Max 已完成签名原位更新，机内导入四册后重启复核 348 课号、276 条录音摘要、6040 个双语时段，临时包已清除。原库备份与两次一致的回执保存在 Git 忽略的 private/phone。Debug 版仅显式开发启动参数 --import-nce 或 --verify-nce 触发专项流程。后续仍需人工验收真机听感、耳机、锁屏、录音及中断。以下旧记录以此为准。


## 实料验收 PASS

2026-12-27 00:13 UTC+08，按用户要求仅在本机个人学习环境处理。[GitHub 资源快照](https://github.com/songguangqi/NCE__iChochy/tree/b75eb81481ba1d54d418fbaf79b5c17e3c485836) 的 552 个 MP3/LRC 对象与仓库文件摘要一致。对应 iChochy 常规版目录，不混用 85 版。原播放器外链 HEAD 曾返回 403，本次改用公开 GitHub 仓库实际文件。未核实出版方对第三方上传的授权。私有数据置于 Git 忽略的 private/nce，禁止随源码公开分发。

| 包 | 课号 | 课文及音轨 | 双语时段 | 时长（毫秒） |
|---|---:|---:|---:|---:|
| nce.b01.r2.zip | 144 | 72 | 1510 | 6256439 |
| nce.b02.r2.zip | 96 | 96 | 1428 | 9237330 |
| nce.b03.r2.zip | 60 | 60 | 1725 | 11406765 |
| nce.b04.r2.zip | 48 | 48 | 1377 | 9561857 |

第一册每组两个课号，共 276 个朗读单元，未导入教材整页、配套练习册或额外习题。四个 r2 ZIP 位于 private/nce，在 iPhone 教材 → 导入中逐个选择，无需再导入 pilot。真机已安装并完成导入。单册最大约 202 MB，全库约 854 MiB，完整 JSON 备份的内存消耗需在真机另测。

第二册前三课 51 个双语片段先在 iPhone 15 Pro iOS 17.0 模拟器导入。随后升级为全册，重开后只读检查 SQLite quick_check、全文索引、每个音频摘要和课号映射。原音频 FFmpeg 全程解码 276/276 无报错。原始 LRC 和音频保持不变。校对文件限定原文 SHA-256，按音频停顿修复第一册 127/128 的四个时间点和第四册 8 的一个时间点，第二册 10 的 13 个空译文由 AI 补译。解析器处理第二册 75 的秒数标签，保留冒号、斜线原文。6,040 段英文逐条比对通过，不代表全部译文和切句已经人工核听。

## 本机复测

源码包不含教材。私有目录中的 verified.json、decode.json、pack-verification.json 分别记录来源、解码及成品校验。模拟器导入只在 Debug 且带 --import-nce 参数时启用，App 自己事务写库。先构建 Debug 模拟器版，设置 SIM_ID。仅在需要重新导入时运行 scripts/import-nce-sim.sh。

```bash
python3 tools/content/check_nce.py
LEX_CHECK_NCE=1 swift test
python3 tools/content/check_simulator.py "$(xcrun simctl get_app_container "$SIM_ID" local.study.EnglishLex data)/Library/Application Support/study.sqlite"
```

## 重建方法

来源见 [播放器说明](https://github.com/iChochy/NCE)、[外研社一书一码](https://www.fltrp.com/c/2019-08-22/494029.shtml)。播放器的 MIT 许可未确认涵盖教材或录音。官方扫码获取音频不保证允许导出。

在 private/nce/NCE1 至 NCE4 各目录放可离线使用的文件。若换机器，可在每册目录提供对应 book.json，units 含 filename。每单元同名 MP3 或 M4A 和 LRC 或 TXT。支持完整文件主名、课号部分、2-001 或 1 等数字命名。勿混入不同版次或口音。

在仓库根目录执行以下命令。试点需要 LRC 时间轴，核对分句、中文和实际录音后才继续整册。第二册正式包修订 2 延续试点 ID。ZIP 从 iPhone 教材页导入。整册使用 TXT 时仅整课播放。

```bash
python3 tools/content/nce.py private/nce
python3 tools/content/nce.py private/nce --pilot --build
python3 tools/content/nce.py private/nce --book 2 --build
python3 tools/content/nce.py private/nce --build
```

scripts/test-content.sh 共 9 项通过。test_nce_local 使用原创材料代测首册配对、试点、缺件拦截。真实数据由上述专项命令验证。
