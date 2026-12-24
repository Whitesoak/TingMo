# 普通话转写测试

这组测试回答一个问题。把同一批普通话朗读录音分别送入两个版本，最终文字与参考稿相差多少？

## 结果

| 平台与设置 | 字符正确率 | 编辑距离总和 | 整句完全匹配 |
| --- | ---: | ---: | ---: |
| Windows x64，保留口述数字，发布版默认 | 96.50% | 20 | 28 / 40 |
| Windows x64，自动格式化数字 | 89.67% | 59 | 22 / 40 |
| macOS Apple 芯片，高精度定稿 | 89.84% | 58 | 25 / 40 |

表中 Windows 数值取自 [Windows x64 发布版测试](https://github.com/Whitesoak/TingMo/actions/runs/51601032587)。[首次对比](https://github.com/Whitesoak/TingMo/actions/runs/51600192874)中保留口述数字的整句匹配为 27 / 40，两次的总编辑距离相同。Windows 两种设置都用了同一个 SenseVoiceSmall 量化模型。根据这次对比，发布版将默认值改为保留口述数字。该选项也会影响标点。Mac 使用 Apple 本机语音模型。三组测试都没有输入术语或替换规则。

[1.1 版 Windows 复测](https://github.com/Whitesoak/TingMo/actions/runs/51603372347)在两种数字模式下的编辑距离仍为 20 和 59。Mac 复测为 58。字符计分会忽略标点和换行，无法据此推断断句质量。另有自动测试覆盖问句、句尾引号、数字、长句和停顿。

**数字格式会影响分数。** 参考稿用汉字写数字，模型输出阿拉伯数字时，即使两个写法表达相同的值，也会按字符差异计分。例如「二零一五年」与「2015年」算四次替换。因此这组数据能说明保留口述数字更接近这份参考稿，不能直接推断 Windows 在听辨语音上领先 Mac 同样的百分点。

**局限。** 样本总量小，来自普通话朗读，不包含真实办公室会议。模型可能在同类语料上训练过。数字、人名、同音字、多人重叠和强噪声仍需核对。这里测试从 PCM 到文字的流程，未测试实体麦克风、会议软件压缩、声卡或回声。测试快速送入音频，不用于衡量用户从开口到出字的实际延迟。

## 样本与算法

[TwinkStart/AISHELL-1 测试集](https://huggingface.co/datasets/TwinkStart/AISHELL-1) 从第 0 行起每隔 179 行取一条，到第 6981 行为止。共 40 条、20 位说话者、202.38 秒、571 个参考字符。抽样没有按识别结果筛选。40 个样本的标识符按顺序直接拼接后，SHA-256 为 `e453ae1b229276b4d27b33c7040d4274cb936ce3aff20d8186ecccb8dd9ea454`。

每条音频为 16 kHz 单声道。Mac 版使用应用内的采样转换、实时识别和定稿代码。Windows 版使用应用内的 Silero VAD 分段、预览和整段复核。两端只取最终文字。对参考与输出均做 Unicode NFKC 规范化，转小写，保留字母、汉字和数字。逐条计算最少插入、删除、替换次数，再跨录音求和。

```text
字符正确率 = 1 − Σ编辑距离 / Σ参考字符数
```

同一个引擎在不同平台、CPU 或系统模型版本下可能有小幅差异。Windows 引擎在 Apple 芯片 Mac 上的跨平台预跑分别得到 95.97% 和 90.19%。表中采用的是 Windows x64 环境的成绩。

## 复现

在项目根目录执行。下载测试音频需要 Python 3.9+ 和 curl。音频及参考稿仅存放在本机的 `.build/aishell`，不会加入 Git。

```sh
python3 Benchmarks/samples.py
```

在支持 SpeechAnalyzer 的 Mac 上执行以下命令。首次测试会安装普通话语音资源。

```sh
swiftc -O -parse-as-library Sources/TingMo/Audio.swift Sources/TingMo/Recognition.swift Sources/TingMo/Transcript.swift Sources/TingMo/CaptionBreaker.swift Benchmarks/Mac.swift -o .build/benchMac
.build/benchMac .build/aishell
python3 Benchmarks/score.py .mac
```

在 Windows x64 的 PowerShell 中使用 .NET 10 SDK 执行以下命令。每次运行会覆盖同一批 `.win` 结果，所以分别计分。

```powershell
python Scripts/windows.py --no-zip
dotnet run --project Windows/Bench -c Release -- dist/TingMo-Windows-x64/models .build/aishell
python Benchmarks/score.py .win
dotnet run --project Windows/Bench -c Release --no-build -- dist/TingMo-Windows-x64/models .build/aishell --formatted
python Benchmarks/score.py .win
```
