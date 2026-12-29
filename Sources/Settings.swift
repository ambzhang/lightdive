import SwiftUI
import AppKit

extension ImageCodec {
    static func sample(edge:Int=256) throws -> Data {
        guard let g = CGContext(data:nil,width:edge,height:edge,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else {throw Problem("测试画布不可用")}
        g.setFillColor(red:0.96,green:0.96,blue:0.96,alpha:1)
        g.fill(CGRect(x:0,y:0,width:edge,height:edge))
        g.setFillColor(red:1,green:0,blue:0,alpha:1)
        g.fillEllipse(in:CGRect(x:edge/4,y:edge/4,width:edge/2,height:edge/2))
        guard let img = g.makeImage() else {throw Problem("测试图生成失败")}
        return try jpeg(img,quality:0.76)
    }
}
struct SettingsPane:View {
    @ObservedObject var session:Pilot
    let close:()->Void
    @AppStorage("displayLanguage") private var language=""
    @AppStorage("readAloud") private var read=false
    @AppStorage("logRetentionDays") private var logDays=0
    @AppStorage("logBudgetMB") private var logMB=2
    @State private var screen=Access.screen
    @State private var ax=Access.control
    @State private var voice=Voice.mic
    @State private var shortcuts=false
    @State private var history=false
    @State private var vocabulary=false
    @State private var term=""
    @State private var heard=""
    @State private var target=""
    @State private var issue=""
    @State private var saving=false
    private var ready:Bool {screen && ax && voice}
    private func refresh(){
        screen=Access.screen;ax=Access.control;voice=Voice.mic
        session.reportPermissions(ax:ax,screen:screen,mic:voice)
    }
    private func permission(_ icon:String,_ name:String,_ detail:String,_ enabled:Bool,_ open:@escaping ()->Void)->some View {
        HStack(spacing:12) {
            Image(systemName:icon).font(.system(size:15)).foregroundStyle(Palette.lilac).frame(width:22)
            Text(NSLocalizedString(name,comment:"")).fontWeight(.medium)
            Text(NSLocalizedString(detail,comment:"")).font(.system(size:12)).foregroundStyle(Palette.low)
            Spacer()
            if enabled {
                Label("已允许",systemImage:"checkmark.circle.fill").font(.system(size:12)).foregroundStyle(Palette.mint)
            } else {
                Button("前往授权",action:open).buttonStyle(Chip(fill:Palette.lilac.opacity(0.17),ink:Palette.lilac))
            }
        }.frame(height:34)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12){
                Logo(size:37)
                VStack(alignment:.leading,spacing:3){
                    Text("轻指").font(.system(size:18,weight:.semibold))
                    Text(NSLocalizedString(session.online.enabled ? "在线 · " + session.online.mode.rawValue:"本机离线运行",comment:"")).font(.system(size:12)).foregroundStyle(Palette.low)
                }
                Spacer()
                Button("返回悬浮窗",action:close).buttonStyle(Chip())
            }.padding(.horizontal,24).padding(.vertical,18)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:15){
                    ConnectionPane(session)
                    Divider()
                    HStack{
                        Text("系统权限").font(.headline)
                        Spacer()
                        Text(NSLocalizedString(ready ? "权限已就绪":"授权后自动更新",comment:"")).font(.system(size:12))
                            .foregroundStyle(ready ? Palette.mint:Palette.low)
                    }
                    VStack(spacing:7) {
                        permission("mic","麦克风","听取语音指令",voice){Access.pane("Microphone")}
                        Divider()
                        permission("cursorarrow.click","辅助功能","操作窗口和控件",ax){Access.requestAX()}
                        Divider()
                        permission("macwindow","屏幕录制","识别窗口内容",screen){Access.requestScreen()}
                    }.padding(.horizontal,14).padding(.vertical,10).background(Palette.layer,in:RoundedRectangle(cornerRadius:13))
                    if SpeechPack.location==nil {Label("离线语音包缺失",systemImage:"waveform").foregroundStyle(Palette.stop)}
                    Picker("界面语言（重启生效）",selection:$language) {
                        Text("跟随系统").tag("")
                        Text(verbatim:"简体中文").tag("zh-Hans")
                        Text(verbatim:"English").tag("en")
                    }.onChange(of:language) {_,language in
                        if language.isEmpty {UserDefaults.standard.removeObject(forKey:"AppleLanguages")}
                        else {UserDefaults.standard.set([language],forKey:"AppleLanguages")}
                    }
                    Toggle("朗读操作结果",isOn:$read).toggleStyle(.switch).controlSize(.small).tint(Palette.mint)
                    Divider()
                    HStack(spacing:10) {
                        Text("停顿多久算说完").fixedSize()
                        Slider(value:$session.pauseSeconds,in:EndpointPacing.range,step:0.1)
                            .tint(Palette.mint).accessibilityLabel("停顿多久算说完")
                        Text(verbatim:String(format:NSLocalizedString("%.1f 秒",comment:""),session.pauseSeconds))
                            .monospacedDigit().frame(minWidth:48,alignment:.trailing)
                    }
                    DisclosureGroup("离线热词与应用纠错",isExpanded:$vocabulary) {wordEditor}
                    DisclosureGroup("快捷键",isExpanded:$shortcuts) {
                        VStack(alignment:.leading,spacing:12){
                            Picker("唤起或收起",selection:Binding(get:{session.summon},set:{n in
                                UserDefaults.standard.set(n,forKey:"summon")
                                session.summon=n;session.refreshKeys()
                            })) {
                                ForEach(Hotkeys.options.indices,id:\.self){n in Text(Hotkeys.options[n]).tag(n)}
                            }.fixedSize()
                            Text("⌃⌥ M   聆听或暂停       ⌃⌥ .   停止任务").foregroundStyle(Palette.low)
                            if !session.shortcutOK {Text("快捷键被占用，可从菜单栏操作。").foregroundStyle(Palette.stop)}
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,12)
                    }
                    DisclosureGroup("本机日志（重启生效）") {
                        VStack(alignment:.leading,spacing:7) {
                            Stepper("最多保留 \(logDays) 天，0 不限",value:$logDays,in:0...365)
                            Stepper("日志总量约 \(logMB) MB",value:$logMB,in:2...200,step:2)
                            Text("只记录执行阶段和结果，不写入语音、消息或画面。").font(.caption)
                        }
                    }
                    if history {recent}
                    else {
                        Button("最近操作",systemImage:"clock"){history=true}.buttonStyle(.plain).foregroundStyle(Palette.low)
                    }
                }.padding(.horizontal,24).padding(.vertical,18)
            }
            Divider()
            HStack {
                Text("连按两次 Esc 暂停聆听")
                Spacer()
                Text("说「停止」中断任务")
            }.font(.system(size:12)).foregroundStyle(Palette.low).padding(.horizontal,24).padding(.vertical,13)
        }
        .frame(width:484,height:478).foregroundStyle(.white).background(Palette.ink).preferredColorScheme(.dark)
        .onAppear {history=session.settingsTab==3;refresh()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){ _ in refresh() }
        .task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for:.milliseconds(900))
            }
        }
    }
    private var chatWordEditor:some View {
        VStack(alignment:.leading,spacing:6) {
            Toggle("自动学习联系人和群聊名称",isOn:Binding(
                get:{session.contactWords.enabled},set:{session.setContactLearning($0)}))
            Text("仅在本机保留最近识别的 128 个名称。关闭后暂停收录和使用。")
                .font(.caption).foregroundStyle(Palette.low)
            if !session.contactWords.names.isEmpty {
                DisclosureGroup {
                    HStack {
                        Text("开启时，再次识别到的名称会重新收录。")
                            .font(.caption).foregroundStyle(Palette.low)
                        Spacer()
                        Button("清空已学名称"){session.removeContactWord(nil)}
                    }
                    ForEach(session.contactWords.names,id:\.self) { word in
                        HStack {
                            Text(verbatim:word).lineLimit(1)
                            Spacer()
                            Button("移除"){session.removeContactWord(word)}.foregroundStyle(Palette.low)
                        }
                    }
                } label:{
                    HStack {
                        Text("已学名称")
                        Text(verbatim:String(session.contactWords.names.count)).foregroundStyle(Palette.low)
                    }
                }
            }
        }
    }
    private var wordEditor:some View {
        VStack(alignment:.leading,spacing:10) {
            chatWordEditor
            Divider()
            Text("自动增强本机应用名。可添加常用人名和术语，词表仅保存在本机。")
                .font(.caption).foregroundStyle(Palette.low)
            HStack {
                TextField("添加一个热词",text:$term).onSubmit(addTerm)
                Button("添加",action:addTerm).disabled(term.trim.isEmpty)
            }
            ForEach(session.personalWords,id:\.self) { word in
                HStack {
                    Text(verbatim:word);Spacer()
                    Button("移除"){session.removeHotword(word)}.foregroundStyle(Palette.low)
                }
            }
            Divider()
            Text("只在打开应用时纠正叫法，保留输入和消息原文。")
                .font(.caption).foregroundStyle(Palette.low)
            HStack {
                TextField("听成的名称",text:$heard)
                Image(systemName:"arrow.right").foregroundStyle(Palette.low)
                TextField("实际应用名",text:$target)
                Button("记住") {
                    let from=heard,to=target
                    saving=true
                    Task { @MainActor in
                        let ok=await session.setAlias(from,to:to)
                        saving=false
                        issue=ok ? "":"没找到这个应用，请检查名称。"
                        if ok && heard==from && target==to {heard="";target=""}
                    }
                }.disabled(heard.trim.isEmpty || target.trim.isEmpty || saving)
            }
            ForEach(session.appAliases) { row in
                HStack {
                    Text(verbatim:row.heard+" → "+row.name).lineLimit(2)
                    Spacer()
                    Button("修改"){heard=row.heard;target=row.name;issue=""}
                    Button("移除"){session.removeAlias(row)}.foregroundStyle(Palette.low)
                }
            }
            if !issue.isEmpty {Text(NSLocalizedString(issue,comment:"")).foregroundStyle(Palette.stop).font(.caption)}
        }.buttonStyle(.borderless).textFieldStyle(.roundedBorder).padding(.top,10)
    }
    private func addTerm() {
        if session.addHotword(term) {term="";issue=""}
        else {issue="当前语音包无法识别该热词，请换个写法。"}
    }
    private var recent:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack{
                Text("最近操作").font(.headline)
                Spacer()
                Button("收起"){history=false}.buttonStyle(.plain).foregroundStyle(Palette.lilac)
            }
            if session.history.isEmpty {Text("暂无操作记录").foregroundStyle(Palette.low)}
            ForEach(session.history){item in
                HStack(alignment:.firstTextBaseline) {
                    Text(item.date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute().second())).foregroundStyle(Palette.low)
                    Text(item.route).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:6)
                    Text("\(item.total) ms").monospacedDigit().foregroundStyle(Palette.low)
                }
            }
            Divider()
        }
    }
}
