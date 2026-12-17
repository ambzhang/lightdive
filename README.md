# 轻指 · Lightdive

简体中文 · [English](README.en.md) · [Apache-2.0](LICENSE)

用语音操作 Mac。说出目标，轻指在本机识别语音、查找应用窗口、匹配控件并执行操作。遇到多个同名按钮，可以接着说「第二个」。执行任务时仍可说「停止」。

**0.4.3 开发版** · macOS 14 及以上 · Intel x86_64 · Swift / AppKit / SwiftUI

![轻指操作演示。从听写指令、选择第二个按钮到查看结果，最后连按两次 Esc 暂停。](docs/guide-zh.gif)

### 跟着动图试一次

1. [构建并启动轻指](#在-intel-mac-上构建)，在项目目录运行 `open Tests/Workbench.html`，打开本机练习页。
2. 输入任意便签标题，点击「保存便签」。页面上会出现两个「选取位置」按钮。
3. 对轻指说 **「点击选取位置」**，等它列出两个编号，再说 **「第二个」**。练习页右侧按钮会变深，结果栏会显示「右侧」。
4. 连按两次 **Esc** 暂停聆听。点击声波条即可恢复。

动图使用轻指的实际悬浮窗和模拟输入，练习数据只保留在当前页面。

## 先试这几句

| 想做的事 | 说法 |
| --- | --- |
| 打开应用 | 打开文本编辑 |
| 点击图标 | 点击左下角的加号 |
| 让另一个应用处理点击 | 在后台点击备忘录的保存 |
| 在目标窗口滚动 | 后台让备忘录向下滚动 |
| 根据画面继续操作 | 等到出现就绪后点击继续 |
| 根据画面选择下一步 | 如果出现就绪就点击继续，否则点击刷新 |
| 按住和松开 | 按住左方向键两秒，或分两次说「按住右方向键」「松开」 |
| 实验性跟踪 | 跟踪红球三秒 |

按钮名以目标窗口实际显示的内容为准。主要菜单、设置和权限说明支持简体中文和英文。常用英文指令见 [English](README.en.md)，复杂对话和部分动态回执仍以中文为主。

## 说话停顿和热词

轻指默认等你停顿约 **1.5 秒** 再执行。说「打开」，停一下，再说「微信」，中间继续讲话会重新计时。说完一条指令后想让它单独执行，等它提交再说下一条。在设置里拖动「停顿多久算说完」可调到 0.6 至 3 秒。时间以识别器检测到的静音为准。最快档遇到单个字会多等约 0.3 秒，避免把「打开」拆成两个字。单独说「停止」会优先响应。

在设置的「离线热词与应用纠错」里添加常用人名和术语。轻指会根据这台 Mac 上安装的应用、系统显示名称和已纠正的目标生成离线热词。多词应用名还会提取末尾的产品名。听写可能仍有误差。

打开应用时，轻指先匹配名称，再比较多词名称中的单词、拼写和读音。找不到候选时查询聚焦索引。说出浏览器这个类别时，候选来自这台 Mac 的网页处理程序。遇到误听，可以紧接着说「我说的是」加真实应用名。出现多个候选时可以说编号。轻指成功打开你纠正或选中的目标后，在本机记住对应关系。下次听到相近的叫法时也会参考这些记录。你可以在设置里修改或删除它们。应用名纠错只处理目标应用，不替换输入、搜索或消息正文。

说「带我去」加页面描述时，轻指会匹配当前窗口提供的标签，必要时由本机模型从标签里选择。选项可能不准确。同一会话里，轻指可以记住你在同一应用、同一组候选中的明确选择，并按最新坐标操作。新会话会清除这类页面选择，模型自行推断的结果不会成为偏好。

## 在 Intel Mac 上构建

需要 Xcode 命令行工具、Python 3、Git 和两个本地模型。首次准备依赖会联网。仓库不包含模型权重和预编译的运行库。

1. 下载并解压 [X-ASR](https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2)。将模型目录放进 `~/Models`，保留目录名。该目录须包含 `encoder.int8.onnx`、`decoder.onnx`、`joiner.int8.onnx` 和 `tokens.txt`。
2. 下载 [Qwen2.5-1.5B-Instruct GGUF](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF) 的单文件量化权重，例如 Q4_K_M。下例使用 `~/Models/Qwen.gguf`，也可将环境变量改为你的实际路径。
3. 运行以下命令。依赖脚本校验下载包的 SHA-256，并在本机编译 CPU 推理库。

```bash
git clone https://github.com/ambzhang/lightdive.git
cd lightdive
python3 Tools/bootstrap.py

export LIGHTCUE_SPEECH_DIR="$HOME/Models/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05"
export LIGHTCUE_QWEN_MODEL="$HOME/Models/Qwen.gguf"
bash build.sh
open lightdive.app
```

脚本生成临时签名的本机应用。首次打开后，右键点声波条进入设置。麦克风用于听写，辅助功能用于操作窗口，屏幕录制用于识别目标窗口。重新构建后，macOS 可能要求重新授权。

<p align="center">
  <img src="docs/settings-zh.png" alt="轻指中文设置页，麦克风、辅助功能和屏幕录制均显示已允许" width="484">
</p>

| 快捷键 | 用途 |
| --- | --- |
| ⌃⌥ 空格 | 显示或收起 |
| ⌃⌥ M | 开始或暂停聆听 |
| ⌃⌥ . | 停止任务 |
| 连按两次 Esc | 停止任务并暂停聆听 |

## 后台鼠标怎么工作

说「在某应用里点击某按钮」时，轻指优先使用该应用已打开的窗口。说「打开某应用」仍会切到前台。多个窗口或控件匹配时会列出编号，选中后会核对窗口身份。明确说「后台」时，找不到目标窗口会给出提示。

轻指先尝试辅助功能的 `AXPress`。对自绘控件，可以结合 Vision 文字识别、加减号形状和颜色匹配，把鼠标事件定向投递给目标进程。回执区分按钮响应、界面变化和操作结果未核实。界面变化不能证明消息发送成功。

窗口移动或缩放时，轻指会在发送前回到同一进程的同一窗口，最多重新定位两次。按下后取消任务也会释放鼠标。已发出的动作不会因画面没有变化而自动重复。

定向点击使用了 Apple 未公开文档化的 `CGEventSetWindowLocation`，不同系统版本或应用的行为可能不同。滚动属于实验功能，部分应用会主动激活窗口或忽略事件。识别彩色圆球和持续按键可分别使用，目前没有自动游戏控制器。

## 数据和操作范围

语音识别、文字识别、指令解析在本机完成。常规构建不包含云端转写客户端。网页搜索和聊天发送等操作仍由目标应用联网完成。语音识别可能出错，明确指令可直接触发真实操作，包括发送消息或删除内容。停止任务无法撤销已执行的动作。

本地日志位于 `~/Library/Logs/LightCue/`，记录步骤、应用标识、命中数和耗时等信息。请勿在公开 issue 中粘贴个人日志、账号信息或聊天截图。

## 测试和代码入口

```bash
bash check-local.sh
.build/local-tests --automation
.build/local-tests --background-practice
bash Tests/voice-replay.sh
python3 Tests/PauseReplay.py
bash test.sh
```

也可以直接运行已构建的 `lightdive.app/Contents/MacOS/lightdive --check-background-mouse`。自检只向自己启动的空白子窗口发送 24 次单击、1 次双击、1 次右击和两次反向滚动。它核对顺序、坐标、按下与抬起、滚动量、遮挡层命中数，以及前台和指针的变化。自检期间请暂时不要移动鼠标或切换应用。

语音回放需要 macOS 的 Tingting 语音。最后一项单独编译兼容测试，使用本机回环模拟服务。

- [语音输入](Sources/OfflineSpeech.swift) · [任务调度](Sources/Pilot.swift) · [英文指令](Sources/CommandsEN.swift)
- [后台鼠标](Sources/WindowMouse.swift) · [连续识别与跟踪](Sources/LiveTargets.swift) · [回归测试](Tests/AutomationChecks.swift)

轻指代码采用 [Apache-2.0](LICENSE)。再分发时请保留适用的版权和许可声明，标明对文件所做的修改。依赖和模型的许可见 [第三方说明](THIRD_PARTY.md) 和 [NOTICE](NOTICE)。
