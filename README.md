# 听墨 TingMo

从电脑播放的声音或麦克风生成置顶字幕。可以只看字幕，也可以把整场会议或其中一段保存成带时间戳的 TXT 或 SRT。语音在本机处理，应用不保存录音。

[下载 Windows x64 版](https://github.com/Whitesoak/TingMo/releases/latest/download/TingMo-Windows-x64.zip) · [下载 Apple 芯片 Mac 版](https://github.com/Whitesoak/TingMo/releases/latest/download/TingMo-macOS-arm64.zip) · [版本说明与校验值](https://github.com/Whitesoak/TingMo/releases/latest)

<p><img src="Docs/Console.png" width="376" alt="听墨的 Mac 控制台"></p>
<p><img src="Docs/Floating.png" width="600" alt="拖动字幕浮窗可调整位置"></p>

图片为 Mac 版。浮窗示例来自 [FunASR 的普通话语音样本](https://github.com/modelscope/FunASR/blob/main/runtime/funasr_api/asr_example.wav)，已在术语表中加入机构名称。

## 第一次使用

| 平台 | 安装与权限 |
| --- | --- |
| Windows 10 2004 或更高版本 / Windows 11 x64 | 完整解压压缩包，双击目录内的 `TingMo.exe`。保留相邻的 DLL 和 `models` 文件夹。已附带 .NET 和模型，离线可用。若电脑缺少 VC++ 运行库，可联系 IT 安装[微软 x64 运行库](https://aka.ms/vs/17/release/vc_redist.x64.exe)。 |
| macOS 26 或更高版本，Apple 芯片 | 解压后打开「听墨」。选择系统声音时允许录制系统音频，选择麦克风时允许麦克风访问。首次选择某种语言可能需要系统联网下载语音资源。 |

Windows 版本未签名。Mac 版本使用临时签名，未做 Apple 公证。工作电脑如有安装限制，请按单位要求使用。录制会议前请确认参会者知情并遵循保密要求。

1. **选来源和语言。** 视频、网课或会议对方的声音选「系统声音」。身边的人讲话选「麦克风」。每次只监听一个来源，更换设备后请结束再开始。
2. **选文件夹。** 点「记录目录」右边的「更改」。默认目录是用户文档下的「听墨记录」。点击目录名即可打开。网盘目录可能会同步文字。
3. **开始识别。** 按住气泡任意位置拖动，包括右上角的按钮。轻点按钮时才会执行命令。正常退出后会记住位置。控制台可以最小化。关闭浮窗仍会继续识别。设置里可修改字号、背景透明度和固定纠错规则。
4. **按需记录。** 默认打开自动记录。关闭后按「开始识别」只看字幕，按「开始记录」保存当前片段。停止记录后可以继续看字幕，再次记录会创建新文件。空闲时按「开始记录」会同时启动识别。
5. **结束识别。** 等待最后一句定稿。文件按定稿逐段写入，未定稿的草稿可能变化。停止后仍可在「查看全文」复制内容。开始新会话会清空上一次全文。

### 清玻璃与磨砂

点击浮窗上的 **◐** 或打开控制台的「字幕设置」。可以分别调节两个滑块，字幕和按钮始终保持清晰。

- **背景不透明度** 控制深色底。拉到最左侧去掉底色，拉到最右侧遮住后面的内容。
- **磨砂程度** 控制系统模糊层的强度。拉到 0% 会移除模糊层。底色完全不透明时看不到磨砂变化。
- **清玻璃** 一键将两项归零，隔着气泡能直接看清后面的文字。细边缘和字幕阴影仍会保留。面板保留极低的点击检测层，透明处也能拖动。

Mac 使用系统窗口背后的磨砂材质。若系统开启「降低透明度」，听墨会遵循该设置。Windows 11 使用系统桌面合成器，磨砂效果受系统设置和显卡驱动影响。Windows 10 或系统不支持磨砂时，仍能使用清玻璃和背景不透明度。浮窗无需录屏权限来绘制背景。

### 断句与换行

1.2 版会一起考虑整句的所有换行位置。遇到「我们今天先把会议纪要发出去，好吗？」这类句子，会尽量让「好吗？」留在上一行。金额、时间、小数和版本号也会尽量保持完整。

浮窗保留最近两行。连着两次预览都在同一处换行，且后文已有几个字也一致时，优先保持该位置。识别器修正前文后，受影响的部分会重新排版。全文、TXT 和 SRT 使用独立定稿的分段。

Windows 用本地 CT-Transformer 恢复中文标点，请完整解压并保留 `models/punct.int8.onnx`。Mac 使用系统识别、分词与实测停顿。连续讲话仍可能断错。[开源项目调研与断句实测](Docs/Captioning.md)介绍了采用的方法和局限。

### 识别和纠错

- 两版都能在设置里写固定替换规则，每行一条，例如 `听莫 => 听墨`。规则会直接替换匹配的文字，建议仅用于明确的错词。下次识别时生效。
- **Mac** 使用 [SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/) 和 [Core Audio Tap](https://developer.apple.com/documentation/CoreAudio/capturing-system-audio-with-core-audio-taps)。默认用快速流显示字幕，用独立的标准识别流定稿。可关闭「高精度定稿」降低开销。术语表支持单独一行写入名称。普通话模式对 3 到 12 个汉字的术语尝试纠正一个同音同调的错字。控制台关闭后，可从菜单栏波形图标重新打开或停止。
- **Windows** 使用 WASAPI 获取声音，转为 16 kHz 单声道，由 [Silero VAD](https://github.com/snakers4/silero-vad) 切分语音，再通过 [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) 调用阿里巴巴 FunAudioLLM 团队的 [SenseVoiceSmall](https://github.com/FunAudioLLM/SenseVoice) 预训练模型。每累计约 0.8 秒有效音频更新预览，停顿时重新识别整段。长句会分段。可选普通话、英语、日语、韩语、粤语或自动识别。默认勾选「保留口述数字」，保留中文数字并独立补标点。取消勾选后会自动格式化数字。

## 普通话对比测试

见 [测试结果与复现方法](Docs/Benchmark.md)。样本来自 20 位说话者的 40 段普通话朗读音频。字幕预览会修订，测试以最终文本为准。嘈杂办公室、多人重叠、远场和专业名词仍可能出现误识别。

## 从源码构建

**macOS** 需要 Swift 6.2 或更新版本和 macOS 26 或更新版本的 SDK。

```sh
swift test
./Scripts/build.sh
open dist/听墨.app
```

有本地中文语音文件时可执行 `TINGMO_WAV="/path/to/test.wav" TINGMO_REALTIME=1 swift test`。省略该文件时跳过语音集成测试。调试版本支持 `TINGMO_DEMO="/path/to/test.wav" swift run TingMo`，从文件回放，自动开始文字记录。

**Windows** 需要 .NET 10 SDK、Python 3.9+ 和 curl。可在 Windows、macOS 或 Linux 上交叉发布。

```sh
python3 Scripts/windows.py
```

在 Windows 终端中可将 `python3` 换成 `python`。脚本会下载、核对模型 SHA-256，在 `dist` 生成完整压缩包。模型权重不进入源码仓库。[组件来源与许可](Windows/Licenses/Sources.txt)随 Windows 包一起分发。
