import SwiftUI
import AppKit

struct VoiceOptions:View {
    @Binding var settings:OnlineSettings
    var body:some View {
        let candidates=settings.profiles.filter {($0.openAITranscription || $0.base==ModelRoute.deepSeek.base) && $0.id != settings.selected}
        if !candidates.isEmpty {
            Picker("语音连接",selection:Binding<UUID?>(get:{settings.tuning?.optionalSpeech},set:{id in
                settings.behavior.optionalSpeech=id
                settings.ear = .device;settings.behavior.video=false
            })) {
                Text(settings.mode == .subscription ? "本机语音":"使用当前服务").tag(nil as UUID?)
                ForEach(candidates){p in Text(verbatim:p.host+" · "+p.model).tag(Optional(p.id))}
            }
        }
    }
}

struct LiveControls:View {
    @Binding var settings:OnlineSettings
    @State private var displays:[NSScreen]=[]
    private var options:Binding<LiveOptions> {$settings.behavior}
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            if settings.ear == .live {
                Toggle("持续共享屏幕",isOn:options.video)
                if settings.behavior.video {
                    Picker("共享范围",selection:options.display) {
                        Text("主显示器").tag("")
                        ForEach(displays,id:\.self){screen in
                            Text(verbatim:screen.localizedName).tag(LiveOptions.screenID(screen))
                        }
                    }
                    Stepper("每秒最多 \(settings.behavior.fps) 帧",value:options.fps,in:1...15)
                    Text("聆听期间，所选整块屏幕和麦克风将持续发送给 OpenAI，可能包含通知和其他应用内容。声波上的红色摄像机表示正在共享。右键可停止。").font(.caption).foregroundStyle(Palette.stop)
                } else {
                    Text("GPT Live 在聆听期间持续上传麦克风音频。").font(.caption).foregroundStyle(Palette.stop)
                }
                DisclosureGroup("实时会话与费用") {
                    VStack(alignment:.leading,spacing:7) {
                        if settings.behavior.video {Toggle("显示实时语音模型的回答",isOn:options.showSpeech)}
                        Toggle("将任务结果发回实时语音模型",isOn:options.shareResult)
                        Toggle("辅助识别应用名（会发送已安装的应用名称）",isOn:options.openApps)
                        if settings.behavior.openApps {ValueBar("应用置信度",options.openThreshold)}
                        if settings.behavior.video {TextField("意图模型",text:options.decideModel)}
                        Stepper("空闲 \(settings.behavior.onSilence) 秒断开，0 不限",value:options.onSilence,in:0...7200,step:60)
                        Text("GPT Live 单价估算，美元 / 分钟").font(.caption)
                        HStack {
                            Text("语音");TextField("语音",value:options.ratePerMinute,format:.number)
                            Text("含视频");TextField("含视频",value:options.videoPerMinute,format:.number)
                        }
                    }
                }
            } else if settings.ear == .realtime {
                Picker("听写延迟",selection:options.inputDelay) {
                    ForEach(["minimal","low","medium","high","xhigh"],id:\.self){s in Text(verbatim:s).tag(s)}
                }
            }
            if !settings.push {
                Toggle("云端语音意图判断",isOn:options.intent)
                if settings.behavior.intent {
                    Text("判断是否在对轻指说话、是否说完和是否需要规划。会发送语音转写文字。").font(.caption).foregroundStyle(Palette.low)
                    DisclosureGroup("意图判断与预判") {
                        VStack(alignment:.leading,spacing:6) {
                            ValueBar("在对我说",options.addressed)
                            ValueBar("已说完整",options.actionable)
                            Stepper("连续对话 \(settings.behavior.taskTalk) 秒内免判，0 不限",value:options.taskTalk,in:0...600,step:30)
                            Stepper("停顿后再等 \(settings.behavior.pendingSeconds) 秒",value:options.pendingSeconds,in:1...12)
                            Toggle("说话时提前请求文字规划",isOn:options.ahead)
                            if settings.behavior.ahead {
                                Stepper("最多 \(settings.behavior.maxParallel) 个预判请求",value:options.maxParallel,in:1...4)
                                Stepper("间隔 \(settings.behavior.interval) 毫秒",value:options.interval,in:200...4000,step:100)
                                Text("中间转写也会发给任务模型，可能额外计费。仅最终指令可执行。").font(.caption)
                            }
                        }
                    }
                }
            }
        }
        .onAppear {displays=NSScreen.screens}
        .onChange(of:settings.ear){old,new in
            if new != .live {settings.behavior.video=false}
            if new == .live || old == .live {settings.behavior.intent=new == .live}
        }
    }
}

struct ValueBar:View {
    let label:LocalizedStringKey
    @Binding var value:Double
    init(_ name:LocalizedStringKey,_ binding:Binding<Double>){label=name;_value=binding}
    var body:some View {
        HStack {Text(label);Slider(value:$value,in:0...1,step:0.05);Text(verbatim:String(format:"%.0f%%",value*100)).monospacedDigit()}
    }
}

struct VisualControls:View {
    @Binding var options:LiveOptions
    var body:some View {
        DisclosureGroup("指针、画面与等待") {
            VStack(alignment:.leading,spacing:7) {
                Toggle("平滑移动指针",isOn:$options.mouseSlow)
                Stepper("指针大小 \(options.size)",value:$options.size,in:12...64,step:2)
                Stepper("停留 \(options.keepPointer) 秒",value:$options.keepPointer,in:1...15)
                Stepper("鼠标静止 \(options.mouseStill) 毫秒后操作",value:$options.mouseStill,in:0...500,step:25)
                Stepper("等待鼠标最多 \(options.patience) 毫秒",value:$options.patience,in:500...5000,step:250)
                Stepper("接手后 \(options.takeoverDelay) 秒继续",value:$options.takeoverDelay,in:1...20)
                Stepper("线条动画 \(options.stroke) 毫秒",value:$options.stroke,in:20...120,step:10)
                Stepper("画面质量 \(options.jpegQuality)%",value:$options.jpegQuality,in:35...95,step:5)
                Stepper("窗口采集上限 \(options.captureFPS) 帧",value:$options.captureFPS,in:1...60)
                Toggle("额外发送左右半屏放大图",isOn:$options.extraScreens)
                Stepper("首个变化 \(options.first) 毫秒",value:$options.first,in:50...1500,step:50)
                Stepper("画面稳定 \(options.quiet) 毫秒",value:$options.quiet,in:50...1000,step:50)
                Stepper("最长等待 \(options.limit) 毫秒",value:$options.limit,in:200...5000,step:100)
                Stepper("等待画面变化 \(options.screenWait) 秒",value:$options.screenWait,in:10...600,step:10)
                Stepper("保留上下文 \(options.keepTokens) 个 token",value:$options.keepTokens,in:4000...128000,step:4000)
                Stepper("等待 \(options.reportDelay) 毫秒后显示进度",value:$options.reportDelay,in:500...15000,step:500)
                Toggle("保持连续任务",isOn:$options.wantTasks)
                Stepper("连续任务空闲 \(options.taskSeconds) 秒结束，0 不限",value:$options.taskSeconds,in:0...3600,step:60)
                Stepper("每 \(options.sessionTurns) 轮重建连接",value:$options.sessionTurns,in:1...50)
            }.padding(.top,5)
        }
    }
}
