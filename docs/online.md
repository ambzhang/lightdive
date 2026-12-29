# 轻指 0.7 · 运行方式与模型连接

[English](#english) · [返回使用说明](../README.md)

## 如何选择

- **离线**是首次安装的默认值。内置 X-ASR、Qwen、本机 OCR 和辅助功能操作。无需提供密钥，启动不会访问模型服务。打开网站、在聊天应用内发送消息等动作仍可能触发目标应用联网。
- **在线 + 本机语音**适合日常使用。语音在 Mac 上转成文字，复杂任务交给所选视觉模型。应用定位、后台鼠标、明确的消息流程等仍优先使用本机能力。
- **在线 + 云端听写**适合本机识别不准时使用。OpenAI 实时转写与分段转写、GPT Live、DeepSeek 语音按所选连接提供。要按键说话，开启「按住 F8 说话」。部分 Mac 键盘需要同时按 Fn。全局按键监测依赖系统授权，按键仍可能触发其他应用的快捷键。

<p align="center"><img src="model-zh.png" alt="在线设置，可选模型服务、模型 ID、听写和连接测试" width="484"></p>

1. 右键声波或从菜单栏打开设置，选择「在线」。使用自己的 API Key 和可用的模型 ID。兼容接口需支持图片、函数工具、流式响应。模型名可以修改。
2. 选择「保存并启用」或「保存并测试红圆图」。测试会提交一张合成图片，核对返回结果是否为红色圆形。开通模型、额度、网络和服务端功能可能影响连接。
3. 回到悬浮窗，说出目标。建议先用[练习页](../Tests/Workbench.html)，例如「看看这个页面，帮我指出保存按钮」。继续说「把刚才的圈改成箭头」或「清除标注」。
4. 切回「离线」会断开连接，保留连接配置供以后重选。退出设置前请看左上角实际生效的运行方式。关闭设置会恢复之前的聆听状态。

## 连接差异与数据范围

| 连接 | 实现和要求 |
| --- | --- |
| OpenAI API | 使用 Responses。单个任务内可复用 WebSocket，无法建立连接时可退回 HTTP 流。可选优先处理。模型需支持图片与函数调用 |
| DeepSeek | 使用 Chat Completions。模型需支持图片和工具调用，分段语音使用服务的 ASR 接口。模型名和服务支持以账号实际可用范围为准 |
| ChatGPT 订阅 | 需要另装[官方 Codex CLI](https://developers.openai.com/codex/cli/)。选择可执行文件，登录由 CLI 完成。使用独立的应用数据目录。该连接按完整回复读取计划，每轮启动一个临时进程。使用本机听写 |
| 兼容接口 | 可选 Responses 或 Chat Completions。HTTPS 根地址或本机回环 HTTP 地址。更换地址时不传递旧密钥 |

在线模型可能收到指令、最近的对话、偏好、执行结果和任务窗口截图。跨应用任务可能依次涉及多个窗口。OpenAI API 请求设置 `store: false`，数据处理仍以服务商条款为准。服务提供方可能计费。API Key 由 macOS 钥匙串保存，打包内容没有个人配置。ChatGPT 路径在独立临时目录写入本轮任务与图片，正常退出时清理。登录信息由 CLI 管理。

本机听写不会上传音频。OpenAI 实时转写会上传检测到的语音和手动热词。两种分段听写将有声音的片段发给相应服务。GPT Live 在聆听时持续传输麦克风音频，采用音频 WebSocket，视觉模型另按任务获取窗口画面。没有持续共享整块显示器的视频流。

「执行与费用」可手填每百万 token 的美元单价和预算。按服务返回的 token 估算，到达所设金额后在下一轮检查。未上报用量、未完成请求、订阅连接、语音及不同计费档位可能导致估算偏差，单次请求也可能超出剩余额度。实际费用以提供方账单为准。

## 执行、回看和中断

在线 API 模式按完整动作逐条解析。程序在点击前对比目标附近的画面，必要时重新定位。模型标出精细目标时可放大局部。点击后的等待取决于窗口变化。手动接管在线视觉任务时，尚未发出的旧动作失效，停手约三秒后重新观察。说「停止」可中断任务，已经发出的输入无法撤销。聊天对象、草稿与回执仍走专用核对流程。可选的「请模型在发送、删除或付款前询问」依赖模型遵循提示，默认关闭。

模型可以提出编号选项、追问缺失信息、等待画面变化、按住或释放按键、切换显示器上的窗口、回看任务画面，以及绘制、编辑和移除标注。滚动时会尝试按内容重新对齐标注。回看只涵盖实际观察过的任务窗口，内存内保留约 20 秒近期画面和最多 40 个稳定页面，稳定页面最长 30 分钟，共享 96 MiB 上限。可说「清除画面记录」。问答保存默认关闭，开启后在本机偏好中保留最多 200 条在线问答，按七天滚动清理。设置可手动清除。

## 操作和响应设置

- 「按住说话」可选 F8、右 Control、Control + Option、鼠标侧键。按键事件仍可被原应用接收。「麦克风与快捷键」只改变轻指的输入设备。在线任务用 ⌃⌥⇧F9 暂停或恢复，⌃⌥⇧回车确认待定操作。
- 「执行与费用」默认使用单次请求。慢时补发会在 2.5 秒还未收到完整动作时再发一份，双路竞速会同时发两份。仅带图片的 API 任务使用该策略，只有最先给出完整动作的一路能执行。两次都可能收费，费用计数可能漏掉被取消的一路。
- OpenAI 和 DeepSeek 可分别设置首轮、后续思考强度。具体档位由服务决定。高清截图会增加传输量。打开「点击无变化时复查局部」后，轻指会把点击处放大，让模型核对目标。
- 标注和解释会出现在目标旁。长文、过小窗口、无法确认所处窗口时，文字显示在顶部。右键声波可复制或重新显示上一次回复。切换目标窗口后，重新显示的旧回复不再指向原坐标。

[功能对照表](feature-map.md)

## 验证

`bash check-local.sh` 构建本机测试。之后运行 `python3 Tests/OnlineMock.py` 以回环模拟服务测试正式执行器。另用 `bash test.sh` 验证兼容接口和转写事件。测试只用模拟数据。具体云端模型、订阅登录、真实麦克风识别效果、应用兼容性和延迟需要在对应服务与设备上分别验证。

## English

First launch is offline, with local X-ASR, Qwen, OCR and macOS Accessibility. Tasks can still cause the controlled application to access its network. Choose **Settings → Online** for visual planning. Local dictation is the default even online. Select a provider, enter a vision model ID, choose dictation and save. **Save and test sample** submits a synthetic image and a color question. Expect a red circle. Switching to **Offline** disconnects model sessions and keeps saved profiles.

<p align="center"><img src="model-en.png" alt="English provider, dictation and test controls" width="484"></p>

OpenAI uses Responses with a per-task WebSocket and HTTP fallback. DeepSeek uses Chat Completions. Custom endpoints must support images, tool calls and streaming. HTTPS is required outside loopback. The optional subscription path needs a separate [official Codex CLI](https://developers.openai.com/codex/cli/) installation and CLI-managed browser login. It uses a separate app data directory and a temporary folder for the task and image. It runs per turn, consumes a completed plan and uses local dictation.

Online providers can receive requests, recent context, preferences, observations and images of task windows. API keys are stored in Keychain. Streaming OpenAI dictation shares detected speech and manual terms. Segment-based cloud dictation uploads speech segments. GPT Live continuously shares microphone audio while listening. The visual model receives task images separately. There is no continuous full-display video upload.

Complete API steps may run before the full reply arrives. Say “stop” to interrupt. Already dispatched input cannot be undone. Optional confirmation depends on model behavior. Manual input during visual tasks causes re-observation after about three seconds of inactivity. Hold F8 to talk is optional and may require Fn. The hotkey can still reach other applications.

Recent task views are held in memory for up to 20 seconds, with up to 40 stable pages for 30 minutes within a shared 96 MiB budget. Optional online conversation history keeps up to 200 local exchanges for seven days. Token estimates use provider reports and manual prices, omit dictation and cannot guarantee a hard billing cap. Check the provider's bill. The included loopback tests use no live credentials.

### Controls and latency

Select F8, Right Control, Control + Option or either side button for push-to-talk. The microphone picker changes Lightdive's audio input only. Press ⌃⌥⇧F9 to pause or resume a visual task, or ⌃⌥⇧Return to accept a pending confirmation. The front app may also receive a shortcut.

Image requests use a single stream by default. The delayed option starts another request after 2.5 seconds without a complete step. Parallel mode starts both immediately. Only one stream can act. Both requests may cost money, including cancelled requests omitted from estimates. Initial and subsequent reasoning levels depend on provider support.

See the [feature comparison](feature-map.md#english).
