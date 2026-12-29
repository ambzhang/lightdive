import SwiftUI
import AVFoundation
import Foundation

enum ModelRoute:String,Codable,CaseIterable {
    case openAI="OpenAI",subscription="ChatGPT · Codex CLI",deepSeek="DeepSeek",compatible="Chat Completions",responses="Responses"
    var provider:Provider {self == .openAI || self == .subscription || self == .responses ? .responses:.chat}
    var base:String {self == .subscription ? "https://chatgpt.com":self == .deepSeek ? "https://api.deepseek.com":provider.base}
    var model:String {self == .deepSeek ? "deepseek-flash":"gpt-6.3-astra"}
    var custom:Bool {self == .responses || self == .compatible}
}
enum PlanEffort:String,Codable,CaseIterable {case none,low,medium,high}
extension PlanEffort {
    static func resolved(_ setting:Self?,for model:String,route:ModelRoute)->Self {
        let requested=setting ?? Self.none
        if route == .openAI,model.hasPrefix("gpt-6.3-astra"),requested == .none {return .low}
        return requested
    }
}
enum BackupMode:String,Codable,CaseIterable {
    case single="单次请求",delayed="慢时补发",parallel="双路竞速"
}
enum SpeakKey:String,Codable,CaseIterable {
    case f8="F8",right="右 Control",pair="Control + Option",back="鼠标侧键 1",forward="鼠标侧键 2"
}
enum Ear:String,Codable,CaseIterable {
    case device="本机语音",realtime="OpenAI 实时转写",live="GPT Live",batch="OpenAI 分段转写",deep="DeepSeek 语音"
}
struct OnlineSettings:Codable,Equatable {
    var enabled=false
    var tuning:LiveOptions?
    var mode=ModelRoute.openAI
    var ear=Ear.device
    var push=false
    var speakKey:SpeakKey?
    var quick=false
    var firstEffort:PlanEffort?
    var nextEffort:PlanEffort?
    var backupMode:BackupMode?
    var film:Bool?
    var showPress:Bool?
    var reconnect:Bool?
    var clearPicture:Bool?
    var detail=true
    var ask=false
    var remember=false
    var preference=""
    var profiles:[Profile]=[]
    var selected:UUID?
    var priceIn=0.0,priceOut=0.0,dayCap=0.0,totalCap=0.0
    var connection:Profile? {profiles.first{$0.id==selected}}
    static let storage="lightdive.connections.v1"
    static func load(_ prefs:UserDefaults)->Self {
        if let data=prefs.data(forKey:storage),let options=try? JSONDecoder().decode(Self.self,from:data) {return options}
        var v=Self()
        // Import only the old connection references. Never restore an old sharing decision.
        if let old=prefs.data(forKey:"models"),let saved=try? JSONDecoder().decode([Profile].self,from:old) {
            v.profiles=saved.filter{($0.provider == .chat || $0.provider == .responses) && (try? $0.endpoint()) != nil}
            let active=prefs.string(forKey:"active")
            if let p=v.profiles.first(where:{$0.id.uuidString==active}) ?? v.profiles.first(where:{$0.openAITranscription}) {
                v.select(p)
            }
        }
        return v
    }
    mutating func select(_ p:Profile) {
        selected=p.id
        if p.base==ModelRoute.subscription.base && p.title==ModelRoute.subscription.rawValue {mode = .subscription}
        else if p.openAITranscription && p.provider == .responses && [ModelRoute.openAI.base,ModelRoute.openAI.base+"/responses"].contains(p.base.trim.trimmingCharacters(in:CharacterSet(charactersIn:"/"))) {mode = .openAI}
        else if p.base.trim==ModelRoute.deepSeek.base && p.provider == .chat {mode = .deepSeek}
        else {mode=p.provider == .chat ? .compatible:.responses}
        ear = .device;tuning?.video=false;tuning?.optionalSpeech=nil
    }
    // A saved key never follows a change of protocol, host, port or URL path.
    mutating func configure(_ base:String,_ model:String,newKey:String,write:(String,UUID)throws->Void)throws {
        var p=Profile(mode.provider)
        p.base=mode.custom ? base.trim:mode.base
        p.model=model.trim
        let url=try p.endpoint()
        let saved=profiles.first{$0.provider==p.provider && (try? $0.endpoint())==url && $0.id==selected}
        if let saved {p.id=saved.id}
        p.title=mode.rawValue;p.approved=false
        let speech=tuning?.optionalSpeech==nil ? p:speechConnection
        if ear != .live {tuning?.video=false}
        guard ear == .device || ([Ear.realtime,.live,.batch].contains(ear) && speech?.openAITranscription==true) ||
            (ear == .deep && speech?.base==ModelRoute.deepSeek.base) else {throw Problem("请选择与连接对应的语音服务。")}
        if !behavior.proxy.trim.isEmpty && Transport.proxy(behavior.proxy)==nil {throw Problem("代理格式应为 http://主机:端口，不含账号或密码。")}
        guard !newKey.trim.contains(where:{$0.isNewline}) else {throw Problem("密钥包含换行。")}
        guard mode == .subscription || !newKey.trim.isEmpty || p.local || saved != nil else {throw Problem("请填写新连接的 API Key。")}
        if mode != .subscription && !newKey.trim.isEmpty {try write(newKey.trim,p.id)}
        profiles.removeAll{$0.id==p.id};profiles.insert(p,at:0);selected=p.id
    }
    func save(_ prefs:UserDefaults) {prefs.set(try? JSONEncoder().encode(self),forKey:Self.storage)}
}

struct UsageBook:Codable {
    var audioSeconds:Double?
    var videoSeconds:Double?
    mutating func addLive(_ seconds:Double,video:Bool,config:OnlineSettings,prefs:UserDefaults) {
        let elapsed=max(0,seconds)
        if video {videoSeconds=(videoSeconds ?? 0)+elapsed}
        else {audioSeconds=(audioSeconds ?? 0)+elapsed}
        let price=video ? config.behavior.videoPerMinute:config.behavior.ratePerMinute
        let amount=max(0,price)*elapsed/60
        today+=amount;total+=amount
        prefs.set(try? JSONEncoder().encode(self),forKey:"online.meter")
    }
    var day="",today=0.0,total=0.0,input=0,output=0,calls=0
    static func load(_ prefs:UserDefaults)->Self {
        var b=prefs.data(forKey:"online.meter").flatMap{try? JSONDecoder().decode(Self.self,from:$0)} ?? Self()
        let date=Calendar.current.startOfDay(for:Date()).timeIntervalSince1970.description
        if b.day != date {b.today=0;b.day=date}
        return b
    }
    func check(_ config:OnlineSettings)throws {
        if config.dayCap>0 && today>=config.dayCap || config.totalCap>0 && total>=config.totalCap {
            throw Problem("已达到你设定的模型预算。")
        }
    }
    mutating func add(_ usage:TokenCost,_ config:OnlineSettings,_ prefs:UserDefaults) {
        calls+=1;input+=usage.input;output+=usage.output
        let amount=(Double(usage.input)*config.priceIn+Double(usage.output)*config.priceOut)/1_000_000
        total+=amount;today+=amount
        prefs.set(try? JSONEncoder().encode(self),forKey:"online.meter")
    }
}
struct TokenCost {
    var input=0,output=0
    mutating func read(_ json:[String:Any]) {
        let root=(json["response"] as? [String:Any]) ?? json
        guard let u=root["usage"] as? [String:Any] else {return}
        input=max(0,(u["input_tokens"] ?? u["prompt_tokens"]) as? Int ?? input)
        output=max(0,(u["output_tokens"] ?? u["completion_tokens"]) as? Int ?? output)
    }
}

struct ConnectionPane:View {
    @ObservedObject var pilot:Pilot
    @AppStorage(AudioInput.selection) private var microphone=""
    @AppStorage(VoiceFocus.setting) private var focusSpeaker=true
    @State private var inputs:[AVCaptureDevice]=[]
    @State private var draft:OnlineSettings
    @State private var base:String
    @State private var model:String
    @State private var key=""
    @State private var result=""
    @State private var testing=false
    @State private var test:Task<Void,Never>?
    init(_ pilot:Pilot) {
        self.pilot=pilot
        let c=pilot.online
        _draft=State(initialValue:c)
        _base=State(initialValue:c.connection?.base ?? c.mode.base)
        _model=State(initialValue:c.connection?.model ?? c.mode.model)
    }
    private func load(_ p:Profile) {
        draft.select(p);model=p.model;base=p.base;key="";result=""
    }
    private func signIn() {
        testing=true
        test=Task { @MainActor in
            defer {testing=false}
            do {result=try await ChatGPTConnection().start(login:true)}
            catch {result=error.localizedDescription}
        }
    }
    private func save() {
        do {
            if draft.enabled {
                if (draft.dayCap>0 || draft.totalCap>0) && (draft.priceIn<=0 || draft.priceOut<=0) {
                    throw Problem("设置预算时请填写模型输入和输出单价。")
                }
                try draft.configure(base,model,newKey:key,write:{try Vault.write($0,id:$1)})
            }
            pilot.configure(draft)
            key="";result=NSLocalizedString("已保存",comment:"")
        } catch {result=error.localizedDescription}
    }
    private func redCircle() {
        save()
        guard key.isEmpty,result==NSLocalizedString("已保存",comment:""),let p=draft.connection else {return}
        testing=true;result="…"
        test=Task { @MainActor in
            defer {testing=false}
            do {
                let value=try await pilot.testConnection(p)
                try Task.checkCancellation()
                result=value
            } catch {result=error.localizedDescription}
        }
    }
    @ViewBuilder private func effort(_ label:LocalizedStringKey,_ value:Binding<PlanEffort?>)->some View {
        let choices=PlanEffort.allCases.filter{PlanEffort.resolved($0,for:model,route:draft.mode)==$0}
        Picker(label,selection:Binding<PlanEffort>(get:{PlanEffort.resolved(value.wrappedValue,for:model,route:draft.mode)},set:{value.wrappedValue=$0})) {
            ForEach(choices,id:\.self) {level in Text(verbatim:level.rawValue).tag(level)}
        }
    }
    @ViewBuilder private var controls:some View {
        if draft.mode != .subscription {
            if draft.mode == .openAI || draft.mode == .deepSeek {
                effort("首轮思考",$draft.firstEffort)
                effort("后续思考",$draft.nextEffort)
            }
            if draft.mode == .openAI {
                Toggle("任务内复用连接",isOn:Binding(get:{draft.reconnect ?? true},set:{draft.reconnect=$0}))
            }
            Picker("响应策略",selection:Binding(get:{draft.backupMode ?? .single},set:{draft.backupMode=$0})) {
                ForEach(BackupMode.allCases,id:\.self) {v in Text(LocalizedStringKey(v.rawValue)).tag(v)}
            }
            if draft.backupMode == .delayed {
                Stepper("补发延迟 \(draft.behavior.hedge) 毫秒",value:$draft.behavior.hedge,in:500...10000,step:250)
            }
            if (draft.backupMode ?? .single) != .single {
                Text("可能发送两份相同任务和画面，按最先返回的完整动作执行。两份请求都可能计费。").font(.caption).foregroundStyle(Palette.stop)
            }
        }
        Toggle("高清任务截图",isOn:Binding(get:{draft.clearPicture ?? false},set:{draft.clearPicture=$0}))
        Toggle("点击无变化时复查局部",isOn:Binding(get:{draft.showPress ?? false},set:{draft.showPress=$0}))
        Toggle("允许回看任务画面",isOn:Binding(get:{draft.film ?? true},set:{draft.film=$0}))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Picker("运行方式",selection:Binding(get:{draft.enabled},set:{on in
                draft.enabled=on;result=""
                if !on {test?.cancel();key="";draft=pilot.online;draft.enabled=false;draft.tuning?.video=false;save()}
            })) {
                Text("离线").tag(false)
                Text("在线").tag(true)
            }.pickerStyle(.segmented)
            if draft.enabled {
                if !draft.profiles.isEmpty {
                    Picker("已保存",selection:Binding(get:{draft.selected},set:{id in
                        if let p=draft.profiles.first(where:{$0.id==id}) {load(p)}
                    })) {
                        ForEach(draft.profiles){p in Text(verbatim:p.host+" · "+p.model).tag(Optional(p.id))}
                    }
                }
                Picker("模型服务",selection:Binding(get:{draft.mode},set:{mode in
                    draft.mode=mode;draft.ear = .device;draft.tuning?.optionalSpeech=nil;draft.tuning?.video=false;key="";result=""
                    if let p=draft.profiles.first(where:{$0.provider==mode.provider && $0.base==mode.base && !mode.custom}) {load(p)}
                    else {base=mode.base;model=mode.model;draft.selected=nil}
                })) {ForEach(ModelRoute.allCases,id:\.self){Text(verbatim:$0.rawValue).tag($0)}}
                if draft.mode.custom {TextField("HTTPS 接口根地址",text:$base)}
                TextField("视觉模型 ID",text:$model)
                if draft.mode == .subscription {
                    HStack {
                        Button("选择 Codex CLI"){if ChatGPTConnection.choose() {result=NSLocalizedString("已选择",comment:"")}}
                        Button("登录 ChatGPT",action:signIn)
                    }
                    Text("需要官方 Codex CLI，语音可使用本机或另选已保存的 API 连接。").font(.caption)
                } else {SecureField("API Key · 留空沿用当前连接的钥匙串",text:$key)}
                VoiceOptions(settings:$draft)
                Picker("听写",selection:$draft.ear) {
                    Text("本机语音").tag(Ear.device)
                    if draft.tuning?.optionalSpeech==nil ? (draft.mode == .openAI || URL(string:base)?.host=="api.openai.com"):draft.speechConnection?.openAITranscription==true {
                        Text("OpenAI 实时转写").tag(Ear.realtime)
                        Text("OpenAI 分段转写").tag(Ear.batch)
                        Text("GPT Live").tag(Ear.live)
                    }
                    if draft.tuning?.optionalSpeech==nil ? draft.mode == .deepSeek:draft.speechConnection?.base==ModelRoute.deepSeek.base {Text("DeepSeek 语音").tag(Ear.deep)}
                }
                LiveControls(settings:$draft)
                Text("在线任务会把指令、对话上下文、偏好和任务窗口截图发给所选服务。云端听写还会上传语音。OpenAI 实时转写使用手动热词，可能产生费用。").font(.caption).foregroundStyle(Palette.low)
                DisclosureGroup("执行与费用") {
                    VStack(alignment:.leading,spacing:8) {
                        if draft.mode == .openAI {Toggle("优先处理（可能额外收费）",isOn:$draft.quick)}
                        controls
                        TextField("HTTP 代理地址（留空跟随系统）",text:$draft.behavior.proxy)
                        if !draft.behavior.proxy.trim.isEmpty {Text("代理用于 API 请求。实时媒体使用 WebRTC 直连，Codex CLI 使用自身设置。").font(.caption)}
                        VisualControls(options:$draft.behavior)
                        Toggle("精细目标放大复核",isOn:$draft.detail)
                        Toggle("请模型在发送、删除或付款前询问",isOn:$draft.ask)
                        Toggle("在本机保存问答以供回顾",isOn:$draft.remember)
                        if draft.remember {Stepper("保留 \(draft.behavior.historyDays) 天",value:$draft.behavior.historyDays,in:1...90)}
                        Button("清除问答和画面记录"){pilot.forgetOnline()}
                        TextField("长期偏好",text:$draft.preference,axis:.vertical).lineLimit(1...4)
                        let b=UsageBook.load(.standard)
                        Text(verbatim:"\(b.calls) · ↑ \(b.input) / ↓ \(b.output) tokens · "+String(format:"$%.4f / $%.4f",b.today,b.total)).font(.caption)
                        HStack {TextField("输入单价",value:$draft.priceIn,format:.number);TextField("输出单价",value:$draft.priceOut,format:.number)}
                        HStack {TextField("每日预算",value:$draft.dayCap,format:.number);TextField("累计预算",value:$draft.totalCap,format:.number)}
                        Text(verbatim:String(format:"GPT Live · %.1f min / %.1f min 🎥",(b.audioSeconds ?? 0)/60,(b.videoSeconds ?? 0)/60)).font(.caption)
                        Text("美元 / 百万 token，预算填 0 不限。含 GPT Live 估算，不含其他听写。").font(.caption)
                    }.padding(.top,8)
                }
                HStack {
                    Button("保存并启用",action:save).buttonStyle(Chip())
                    Button("保存并测试红圆图",action:redCircle).buttonStyle(Chip())
                }
            }
            HStack {
                Toggle("按住说话",isOn:Binding(get:{draft.push},set:{v in
                    draft.push=v;pilot.setPush(v)
                })).toggleStyle(.switch)
                Picker("说话快捷键",selection:Binding(get:{draft.speakKey ?? .f8},set:{key in
                    draft.speakKey=key;pilot.online.speakKey=key;pilot.online.save(pilot.prefs)
                })) {
                    ForEach(SpeakKey.allCases,id:\.self){key in Text(LocalizedStringKey(key.rawValue)).tag(key)}
                }.labelsHidden().frame(width:145)
            }
            DisclosureGroup("麦克风与快捷键") {
                VStack(alignment:.leading,spacing:8) {
                    Picker("麦克风",selection:$microphone) {
                        Text("跟随系统").tag("")
                        ForEach(inputs,id:\.uniqueID){mic in Text(verbatim:mic.localizedName).tag(mic.uniqueID)}
                        if !microphone.isEmpty && !inputs.contains(where:{$0.uniqueID==microphone}) {Text("设备未连接").tag(microphone)}
                    }
                    Button("重新检测麦克风"){inputs=AudioInput.microphones}
                    if VoiceFocus.location != nil, !draft.enabled || draft.ear == .device {
                        Toggle("自动减弱旁人说话声",isOn:$focusSpeaker)
                        Text("本机听写会从开头约 3 秒的清晰语音学习主讲人。暂停再聆听可重新学习，声音样本不保存。")
                            .font(.caption).foregroundStyle(Palette.low)
                    }
                    if draft.enabled {
                        Picker("暂停或继续任务",selection:$draft.behavior.pauseKey) {
                            Text(verbatim:"⌃⌥⇧ F9").tag(101)
                            Text(verbatim:"⌃⌥⇧ F10").tag(109)
                            Text(verbatim:"⌃⌥⇧ P").tag(35)
                        }
                        Picker("确认当前步骤",selection:$draft.behavior.acceptKey) {
                            Text(verbatim:"⌃⌥⇧ ↩").tag(36)
                            Text(verbatim:"⌃⌥⇧ Y").tag(16)
                            Text(verbatim:"⌃⌥⇧ F11").tag(103)
                        }
                    }
                }.onAppear{inputs=AudioInput.microphones}
            }
            if !result.isEmpty {Text(verbatim:result).font(.caption).textSelection(.enabled)}
        }.controlSize(.small).textFieldStyle(.roundedBorder).disabled(testing)
        .onDisappear{test?.cancel()}
    }
}
