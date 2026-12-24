# 听墨 1.2 的实时字幕与换行

1.1 遇到满足长度条件的第一个逗号就可能换行。比如「我们今天先把会议纪要发出去，好吗？明天继续讨论。」会留下单独一行「好吗？」。1.2 会看完当前识别到的文字，再衡量每种分行方式。

```text
我们今天先把会议纪要发出去，好吗？
明天继续讨论。
```

## 查阅的开源实现

| 项目与相关源码 | 原项目的思路 | 在听墨里的应用 |
| --- | --- | --- |
| [Subtitle Edit 的 TextPartition](https://github.com/SubtitleEdit/subtitleedit/blob/e209e0a964e874eac83a13e949593efeed574ff8/src/libse/Common/TextPartition.cs) 和 [Utilities](https://github.com/SubtitleEdit/subtitleedit/blob/e209e0a964e874eac83a13e949593efeed574ff8/src/libse/Common/Utilities.cs#L461-L532) | 同时安排一段文本的断点，平衡各行长度，为标点处换行降低代价。 | 两端都用动态规划比较分行方案。中文无需空格，行数由算法选取。加入时长和实测停顿，避开金额、时间、版本号等位置。 |
| [VideoLingo 的逗号处理](https://github.com/Huanshere/VideoLingo/blob/7c658ff8ba17542325b0d63bfb99e1e24dc9f798/core/spacy_utils/split_by_comma.py#L9-L44) 和 [连接词处理](https://github.com/Huanshere/VideoLingo/blob/7c658ff8ba17542325b0d63bfb99e1e24dc9f798/core/spacy_utils/split_by_connector.py) | 检查逗号前后有多少词、后半句是否完整，并按语言处理连接词。 | 给过短的前后半句增加代价。结合连接词、中文助词和 Mac 系统分词，避免下一句的长度干扰当前句的换行。没有引入 Python 或 spaCy 运行依赖。 |
| [stable-ts 的词级重组](https://github.com/jianfch/stable-ts/blob/e312072cc024ae9fceb25b057d7d18524873a02b/stable_whisper/result.py#L788-L832) | 结合词级时间、间隙、保护位置与均衡长度来分段。 | 停顿强度和文字边界共同决定换行。Mac 会把落在空格和标点上的静音移到下一词前计分。时间戳沿用语音识别结果。 |
| [Whisper-Streaming 的 HypothesisBuffer](https://github.com/ufal/whisper_streaming/blob/6da90b44b7e50d79695e68166d2a2c7609c75abb/whisper_online.py#L396-L418) | 比对连续两版识别结果，确认相同的前缀。 | 连续两次预览中相同的断点，要在它后面还有至少三个一致的字符才会固定。修改前文时放开受影响的断点。草稿不写入文件，定稿独立重排。 |

以上方法独立实现在 [Swift](../Sources/TingMo/CaptionBreaker.swift) 和 [C#](../Windows/Core/CaptionBreaker.cs) 中。语音识别引擎保持不变。

## 断句对照

使用[普通话测试的 40 段录音](Benchmark.md)，按文件名排序，每五段拼成一个样本。每条录音在首次和末次绝对振幅达到 250 的采样点外各保留约 40 毫秒。分别插入 0、180、600 毫秒的静音。每组有 8 个样本和 32 个已知接缝。0 毫秒表示没有额外插入静音，原录音自身可能有停顿。

| 平台 | 额外静音 | 命中接缝，1.1 → 1.2 | 额外换行，1.1 → 1.2 | 断点 F1，1.1 → 1.2 |
| --- | ---: | ---: | ---: | ---: |
| Mac | 0 ms | 23 → 25 | 9 → 8 | 71.9% → 76.9% |
| Mac | 180 ms | 26 → 28 | 7 → 4 | 80.0% → 87.5% |
| Mac | 600 ms | 32 → 32 | 2 → 1 | 97.0% → 98.5% |
| Windows 引擎 | 0 ms | 26 → 28 | 10 → 10 | 76.5% → 80.0% |
| Windows 引擎 | 180 ms | 31 → 31 | 7 → 7 | 88.6% → 88.6% |
| Windows 引擎 | 600 ms | 30 → 31 | 7 → 7 | 87.0% → 88.6% |

每行只保留字母、汉字和数字。用编辑距离对齐参考稿与转写，把接缝映射到输出，允许前后相差一个字符，每个断点只计一次。F1 等于两倍命中数除以参考断点数与输出断点数之和。长句为了可读性主动换行也会计作额外换行。此测试只衡量定稿断点对已知接缝的还原程度。三组复用了同一批朗读样本，并用于调整规则，无法代表真实办公室对话或未见数据。系统识别结果会有波动。

两套引擎在同一台 Apple 芯片 Mac 上完成接缝对照，Windows 引擎通过 .NET 运行。[Windows x64 原生验证](https://github.com/Whitesoak/TingMo/actions/runs/51609165499)另外覆盖窗口启动、拖动与按钮区域、预览改字、录制边界、SRT 和单段识别。测试未模拟 Windows 上实体鼠标拖动。

### 为什么 Mac 没有多装一个标点模型

用同一份 Mac 识别文本和时间戳做本地试验。给已有苹果标点的识别结果再补 CT-Transformer 预测的内部标点，可能把一个长停顿附近的词组切碎。在第一轮排版规则下，600 毫秒组从命中 32 个接缝降至 29 个。调整静音位置、只对少量缺标点的长句和问句补标点后，三个组的命中数都没有超过单独使用新排版的结果，600 毫秒组仍多换了一行。因此 Mac 继续使用苹果系统标点，Windows 保留已有的离线模型。

## 复现

按[构建与测试说明](Benchmark.md)准备样本、Mac 测试程序和 Windows 模型，运行以下命令。基线为 1.1.0 的应用源码，使用相同的 1.2 版测试程序输出逐行结果。比较时需要在下一次运行前保留或计分上一次结果。

```sh
python3 Benchmarks/joins.py
.build/benchMac .build/joins
dotnet run --project Windows/Bench -c Release -- dist/TingMo-Windows-x64/models .build/joins
python3 Benchmarks/joins.py .mac .win
```
