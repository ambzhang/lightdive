# 从 SayHand 到轻指

[English](#english) · [配置说明](online.md) · [返回首页](../README.md)

按 [SayHand 的动作定义](https://github.com/Lenfaa/SayHand/blob/7e62835/src/action.rs) 和[设置说明](https://github.com/Lenfaa/SayHand/tree/7e62835/defaults) 对照。轻指用原生 macOS 接口实现，表中的功能范围区分了离线、在线和待验证的部分。

![便签练习窗口的标注和浮动回复](marks-zh.png)

| 操作 | 怎么用 | 实现范围 |
| --- | --- | --- |
| 声音、键盘、热词 | 直接说、按住说、右键声波打字 | 离线中英文 X-ASR、动态词表、改口、编号选择、可选输入设备。按住说话支持 F8、右 Control、Control + Option、鼠标侧键 |
| 提问、教学、定位 | 「圈出保存便签」「把刚才的圈改成箭头」「改成蓝色」 | 离线按可定位的控件名称标注。在线模型可根据画面解释，绘制多个圈、框、箭头、线条、路径和标签 |
| 屏幕回复 | 「再显示刚才的回复」「清除标注」「恢复标注」 | 回复避开目标，允许鼠标穿透。按内容估算停留时间。在线可指定持久显示、逐行修改、移动、关联标注或恢复。滚动跟随依靠画面特征，窗口变化后重新定位 |
| 打开与操作 | 「打开备忘录」「点击保存」「向下滚动」 | 支持打开应用、单击、双击、右键、移动、拖拽、按住及释放、滚动、输入、组合键。后台鼠标使用本机支持的窗口。在线跨显示器操作通过激活对应屏幕上的应用窗口实现 |
| 边听边做 | 补充要求、说「不对」或「停止」 | 本机可在语音未结束时预先定位和启动应用。在线 API 逐个执行已完整接收的步骤。支持任务名、持久任务上下文、补充正文、暂停、等待手动步骤或画面变化、选项及可选确认 |
| 手动接管 | 点击或按键，或按 ⌃⌥⇧F9 | 在线任务作废尚未发出的旧动作，停手约三秒后复看。再次按快捷键解除手动暂停。双按 Esc 停止在线任务或暂停聆听，已经发出的操作不能撤销 |
| 观察和回看 | 「刚才弹出了什么」「清除画面记录」 | 只回看曾观察的任务窗口。在线支持指定区域、局部放大、前后帧核对、等待变化、按序回看。本机可对缓存帧再次读字。回看缓存限于内存 |
| 个性化 | 「请记住……」或编辑长期偏好 | 在线任务可以使用偏好、任务笔记、最近上下文。按日期回顾需自行启用本机七天问答记录。可以清除记录 |
| 连接与速度 | 设置中选择在线、服务、模型、听写和执行选项 | OpenAI、DeepSeek、兼容接口，或通过官方 Codex CLI 连接 ChatGPT。支持分轮思考、优先处理、单路、慢时补发和双路竞速。模型档位取决于服务支持 |
| 费用 | 配置单价、每日和累计预算 | API 依据已返回用量估算。GPT Live 按时长估算。其他语音、订阅、取消的请求、并行请求等费用可能未计入，服务方账单为准 |

## 差异与验证边界

- 首次安装保持离线。离线能处理本机识别与操作流程，任意画面推理和复杂讲解需要用户配置视觉模型。
- GPT Live 支持音频 WebSocket，也可用 WebRTC 持续发送所选显示器画面和语音。可调节语音意图、句子完整度和应用预判阈值。支持同一任务模型最多 4 个并发文字预判，最终操作仍由当前指令决定。
- ChatGPT 路径用官方 CLI 登录和获取完整计划。在线模型能力、转写服务、真实账号、成本与速度需要分别实测。本地模拟接口只验证协议和执行逻辑。
- 窗口操作、麦克风、快捷键和权限采用 macOS 机制。新增应用代理、可选快捷键、平滑指针、动画速度、静止等待、局部放大图和日志保留设置。与 Windows 原程序仍有差别，包括系统代理机制、任意热键组合、配置文件格式和日志字段。日志只保留步骤元数据，不记录原话、消息或模型思维过程。屏幕回看按窗口保留，滚动跟踪在重复纹理、缩放或布局重排时可能失准。

## English

![Annotations and an on-screen reply on a sample note](marks-en.png)

Lightdive starts offline. It uses local bilingual speech recognition, OCR and Accessibility for routine actions. Try “Circle Save”, “Clear marks”, “Restore marks” or “Repeat answer”. Right-click the waveform to type, copy the latest reply or show it again. Clicks pass through the overlay. Visual models can draw multiple shapes, paths and captions, edit individual lines, move or restyle marks and position replies near the subject.

The optional visual executor supports click, double-click, right-click, move, drag, scroll, hold and release, typing, shortcuts, app launch, window selection across displays, waiting for input or screen changes, follow-up questions, numbered choices, preferences, memory, replay, zoom and task notes. Completed API tool steps can run while the rest of the response streams. Manual input invalidates pending steps. Press ⌃⌥⇧F9 to pause or resume. Use ⌃⌥⇧Return for a pending confirmation.

See [connection options](online.md#english) for the available providers, input devices, latency settings and data flow. GPT Live supports audio over WebSocket and optional continuous screen and microphone streaming over WebRTC. Intent thresholds, early text plans, app prediction, pointer movement, screen timing, proxy and local retention are configurable. The Mac implementation uses native settings and selected shortcuts. It keeps operation metadata without raw speech, message text or reasoning logs. The subscription path uses complete plans from the official CLI. Loopback tests cannot establish account availability, real-world latency, cost or recognition quality.
