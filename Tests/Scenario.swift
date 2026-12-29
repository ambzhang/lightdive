import Foundation
import CoreGraphics

@MainActor final class FakeVoice:SpeechInput {
    var suppliesEndpoint=false
    var starts=0
    var speaking=false
    var level:((Double)->Void)?
    var text:((String)->Void)?
    var end:((String?)->Void)?
    func listen(locale:String,onLevel:@escaping(Double)->Void,onText:@escaping(String)->Void,finish:@escaping(String?)->Void) async throws {
        starts+=1;level=onLevel;text=onText;end=finish
    }
    func stop(){level=nil;text=nil;end=nil}
    func say(_ text:String){}
}
@MainActor final class FakeDevice:Device {
    var feed:WindowFeed?
    var backgroundWindows=[Scene]()
    var deliveredTo=[CGWindowID?]()
    var keyTransitions=[Bool]()
    var postMethod="AXPress"
    func windows(_ bundle:String)->[Scene] {backgroundWindows.filter{$0.bundle==bundle}}
    func background(_ action:Action,in scene:Scene) async throws ->String {
        deliveredTo.append(scene.id);actions.append(action);onAction?(action);return postMethod
    }
    func key(_ key:KeyStroke,down:Bool,in scene:Scene)throws {keyTransitions.append(down)}
    var visibleChat=false
    func hasChat(in scene:Scene) async ->Bool {visibleChat}
    var screen=true,control=true
    var stable=true,shots=0,secretReads=0,launchDelay=0
    var activeBundle:String?="unit"
    var surface:((Delivery,Scene)->Delivery.Observation?)?
    func observe(_ flow:Delivery,in scene:Scene) async -> Delivery.Observation? {surface?(flow,scene)}
    var people=[ChatSurface.Row]()
    func visiblePeople(_ flow:Delivery,in scene:Scene) async ->[ChatSurface.Row] {people}
    var dialog=false
    func hasDialog(_ scene:Scene)->Bool {dialog}
    var options=[LocalOption]()
    func singleButton(_ name:String,in scene:Scene) async ->LocalOption? {
        let exact=options.filter{$0.label==name}
        return exact.count==1 ? exact[0]:nil
    }
    var fieldOptions=[LocalOption]()
    var searchIcons=[LocalOption]()
    func searchLabels(in scene:Scene) async ->[LocalOption] {searchIcons}
    var onSearch:(()->SearchPanel)?
    func searchPanel(in scene:Scene) async ->SearchPanel {
        onSearch?() ?? SearchPanel(fields:fieldOptions)
    }
    var folders=[FileManager.SearchPathDirectory]()
    var copyRevision:Int?=nil
    var onAction:((Action)->Void)?
    var onControls:((String)->[LocalOption])?
    func openFolder(_ directory:FileManager.SearchPathDirectory)throws {folders.append(directory)}
    func fields(_ name:String,in scene:Scene) async ->[LocalOption] {fieldOptions}

    func controls(_ name:String,in scene:Scene) async ->[LocalOption] {onControls?(name) ?? options}
    func performChat(_ action:Action,flow:Delivery,in scene:Scene) async throws {try await perform(action,in:scene)}
    var proof:((Action,Delivery)throws->Bool)?
    func prepareChat(_ action:Action,flow:Delivery,in scene:Scene) async throws ->Bool {try proof?(action,flow) ?? false}
    var editor:String?
    var wrongLaunch=false
    var searches=0
    var settings:[String]=[]
    func refreshApplications() async {searches+=1;names["天气"]="fixture.weather"}
    func showSettings(_ page:SystemPage) throws {settings.append(page.title);activeBundle=SystemPage.bundle}
    var captured:[String]=[],launches:[String]=[]
    var actions:[Action]=[]
    var events:[Kind]{actions.map(\.action)}
    var typed:[String]{actions.filter{$0.action == .type}.compactMap{$0.value}}
    var names=["系统设置":SystemPage.bundle,"系统偏好设置":SystemPage.bundle,"钉钉":"fixture.ding","dingtalk":"fixture.ding","my":"fixture.short","my app":"fixture.long","备忘录":"fixture.notes","日历":"fixture.calendar"]
    var webHandlers=[String]()
    func browserNames()->[String] {webHandlers}
    var indexedApps=[String:String]()
    func indexedNames()->[String] {searches>0 ? Array(indexedApps.keys):[]}
    func bundleID(for name:String)->String? {names[name.lowercased()] ?? (searches>0 ? indexedApps[name]:nil)}
    func appNames()->[String]{Array(names.keys)}
    func focusWindow(_ command:String,bundle:String,choose:([String]) async throws ->Int) async throws->Bool{false}
    func editorText(_ pid:pid_t)->String? {editor}
    func findReady(_ scene:Scene)->Bool {actions.last?.value=="cmd+f"}
    func secret(_ id:UUID)throws->String {secretReads+=1;return ""}
    func scene()throws->Scene {
        if launchDelay>0 {launchDelay-=1;throw Problem("Window not ready")}
        guard let app=activeBundle else {throw Problem("No window")}
        return Scene(frame:CGRect(x:0,y:0,width:1000,height:700),pid:1,name:app=="fixture.ding" ? "钉钉测试窗口" : (app==DirectMessage.weChatID ? "微信" : "Unit"),bundle:app,id:9)
    }
    func valid(_ s:Scene)->Bool{stable && (s.background ? windows(s.bundle).contains{$0.id==s.id && $0.pid==s.pid && $0.frame==s.frame}:s.bundle==activeBundle)}
    func name(_ p:CGPoint)->String {""}
    func warmup() async {}
    var controlImage:Data?
    func grab(_ s:Scene,maxEdge:Int) async throws->Data {
        shots+=1;captured.append(s.bundle)
        if let controlImage {return controlImage}
        return try ImageCodec.sample()
    }
    func perform(_ a:Action,in s:Scene) async throws {
        actions.append(a);onAction?(a)
        if a.action == .open {
            launches.append(a.value ?? "")
            activeBundle=wrongLaunch ? "other" : bundleID(for:a.value ?? "")
            launchDelay=1
        }
    }
    func draw(_ a:Action,frame:CGRect,hold:Bool){}
    func clear(){}
    func reset(_ active:String?="unit") {
        controlImage=nil;surface=nil;onSearch=nil;searchIcons=[];shots=0;actions=[];launches=[];captured=[];stable=true;editor=nil
        launchDelay=0;activeBundle=active;wrongLaunch=false
    }
}
#if TRANSPORT_FIXTURES
@MainActor func scenarios(_ origin:String) async throws {
    let suite="app.lightcue.test."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer {prefs.removePersistentDomain(forName:suite)}
    prefs.set(125,forKey:"delay")
    // Only the legacy loopback harness uses a fixed number of mock responses.
    prefs.set(16,forKey:"limit")
    let dev=FakeDevice()
    let voice=FakeVoice()
    let p=Pilot(device:dev,prefs:prefs,voice:voice)
    func plan(_ variant:String,_ command:String="这个窗口的任务",approved:Bool=true,active:String?="unit"){
        dev.reset(active)
        var m=Profile(.chat);m.model="unit";m.base=origin+variant+"/v1";m.approved=approved
        p.update(m);p.draft=command;p.submit()
    }
    func until(_ label:String,_ ready:()->Bool) async throws {
        let start=tick()
        while !ready() && tick()-start<6 {try await Task.sleep(for:.milliseconds(10))}
        try expect(ready(),label+" · "+p.status+" "+p.reply+" pending "+(p.pending?.title ?? "-"))
    }
    try expect(p.height==24 && p.panelWidth==126,"compact window")
    p.startListening()
    try await until("voice start"){voice.starts==1}
    voice.level?(0.65);voice.text?("打开备忘录")
    try expect(p.micLive && p.listening && p.subtitle=="打开备忘录" && p.height>24,"live transcript")
    let oldFinish=voice.end
    voice.end?(nil)
    try await until("one command and resume"){voice.starts==2 && !p.busy}
    try expect(dev.launches==["备忘录"] && p.listening && dev.shots==0,"voice action opens app once")
    oldFinish?(nil)
    try expect(dev.launches.count==1,"ignore old callback")
    p.toggleVoice()
    try expect(!p.listening && !p.micLive && p.height==24,"pause compact")
    p.typeInstead()
    try expect(p.typing && !p.listening,"keyboard")
    p.dismiss()
    try expect(!p.listening && !p.typing && voice.end==nil,"hide mic off")
    var boundary=SpeechBoundary()
    try expect(boundary.revise("打开钉钉",at:1) && abs(boundary.delay(at:1)-0.9)<0.001,"normal endpoint")
    try expect(!boundary.revise("打开 钉钉。",at:1.9),"identical callback with punctuation")
    for i in 0...20 {boundary.level(1,at:1+Double(i)/10)}
    try expect(boundary.delay(at:2.41)==0,"always loud still ends")
    try expect(boundary.revise("打开钉钉给测试联系人",at:3) && boundary.delay(at:3.4)>0.45,"new words extend the utterance")
    try expect(!SpeechBoundary.isStop("给小明发消息说停止") && SpeechBoundary.isStop("停止。"),"stop word is standalone")
    dev.reset(nil);dev.screen=false;dev.control=false
    p.startListening()
    try await until("restart"){voice.starts==3}
    let launchStart=tick()
    let staleText=voice.text,staleLevel=voice.level,staleEnd=voice.end
    for i in 0..<16 {
        staleLevel?(0.99);staleText?(i%2==0 ? "打开钉钉" : "打开钉钉。")
        try await Task.sleep(for:.milliseconds(100))
    }
    try expect(dev.launches==["钉钉"] && p.listening,"no system final callback under sustained sound")
    staleEnd?(nil)
    try await until("front verified"){!p.busy && voice.starts==4}
    try expect(dev.shots==0 && dev.secretReads==0 && p.reply=="已打开钉钉","no capture or model for opening")
    print("OK  repeated noisy transcript to simulated window verification, no final callback ·",millis(launchStart),"ms")
    dev.screen=true;dev.control=true;dev.reset(nil)
    voice.text?("打开钉钉");voice.end?(nil)
    try await until("parallel listening"){voice.starts==5 && p.busy && dev.launches==["钉钉"]}
    voice.level?(0.65);voice.text?("打开日历")
    try expect(p.micLive && p.listening && p.busy && p.subtitle=="打开日历","listen while acting")
    voice.end?(nil)
    try expect(p.waiting==["打开日历"] && dev.launches==["钉钉"],"sequential queue")
    try await until("queued launch"){!p.busy && dev.launches==["钉钉","日历"]}
    try expect(p.waiting.isEmpty && p.listening && !p.error && dev.shots==0,"queue drained")
    dev.reset(nil);dev.wrongLaunch=true
    voice.text?("打开钉钉");voice.end?(nil)
    try await until("background is not success"){p.status.contains("等待") && voice.starts==7}
    voice.text?("打开备忘录");voice.end?(nil)
    try await until("stop available"){voice.starts==8}
    voice.text?("停止。")
    try await until("spoken stop"){!p.busy && voice.starts==9}
    try expect(p.waiting.isEmpty && p.listening && dev.launches==["钉钉"] && p.reply=="已停止","stop cancels queue, keep listening")
    voice.text?("打开日历")
    p.dismiss()
    try await Task.sleep(for:.milliseconds(1050))
    try expect(p.idle && dev.launches==["钉钉"] && voice.end==nil,"hide cancels partial")
    dev.reset()
    plan("multi",approved:false)
    try await until("privacy"){p.pending != nil}
    try expect(dev.shots==0 && p.pending?.allowRemember==true,"no screen before consent")
    p.rememberSharing=true;p.decide(true)
    try await until("closed loop"){p.idle}
    try expect(dev.events==[.click] && dev.shots==2 && p.reply=="finished" && p.profile?.approved==true,"loopback second response: "+p.status+" "+p.reply)
    plan("typing")
    try await until("typing"){p.idle}
    try expect(dev.typed==["unit input"] && dev.shots==2,"direct typing without modal")
    plan("purchase")
    try await until("direct click in fixture"){p.idle}
    try expect(dev.events==[.click] && p.pending == nil,"no word-triggered prompt in fixture")
    plan("repeat")
    try await until("repeat"){p.idle}
    try expect(dev.events==[.click] && p.error,"duplicate suppressed")
    plan("multi",approved:false)
    try await until("stale"){p.pending != nil}
    dev.stable=false;p.decide(true)
    try await until("focus"){p.idle}
    try expect(dev.events.isEmpty && dev.shots==0 && p.error,"no access after focus change")
    plan("slow")
    try await until("network"){dev.shots==1}
    p.stop()
    plan("text","你好")
    try await until("no screen"){p.idle}
    try expect(dev.shots==0 && p.reply=="红色圆形","direct answer and canceled stale generation")
    plan("route","组织我的项目笔记",active:nil)
    try await until("routing"){p.idle}
    try expect(dev.launches==["My App"] && dev.captured==["fixture.long"] && p.reply=="finished","reason about target before capture")
    for (text,name,rest) in [("打开钉钉给测试联系人发消息说你好","钉钉","给测试联系人发消息说你好"),
                             ("打开钉钉，搜索文档","钉钉","搜索文档"),("启动「钉钉」然后查看日历","钉钉","然后查看日历"),
                             ("请帮我打开 DingTalk 给测试联系人发消息","DingTalk","给测试联系人发消息"),
                             ("用钉钉给甲发消息说你好！","钉钉","给甲发消息说你好！"),
                             ("切换到 My App 再搜索文字","My App","再搜索文字"),("打开钉钉。","钉钉","") ]{
        let req=LaunchRequest.parse(text,lookup:dev.bundleID(for:))
        try expect(req?.name==name && req?.followUp==rest,"parse "+text)
    }
    for text in ["怎么打开钉钉","打开钉钉助手","打开https://example.invalid","输入 打开钉钉"] {
        try expect(LaunchRequest.parse(text,lookup:dev.bundleID(for:))==nil,"no false launch")
    }
    for (text,name) in [("添加日程 明早开会","日历"),("新建备忘 会议要点","备忘录"),("在钉钉里搜索合同","钉钉")] {
        guard case .application(let app)=Route.decide(text,names:dev.appNames(),lookup:dev.bundleID(for:)) else {throw Problem("routing "+text)}
        try expect(app.name==name,"route "+name)
    }
    let instruction="打开钉钉给测试联系人发消息说你好"
    try expect(DirectMessage.parse("给甲发消息说你好！")?.body=="你好！","body punctuation")
    try expect(DirectMessage.parse("给甲发一条消息：明天见")?.body=="明天见","message format")
    try expect(DirectMessage.parse("然后给甲发消息，说：明天见。")?.body=="明天见。","dictation separator")
    for invalid in ["给甲发送消息","给甲发消息，说：","给甲发送一条消息。","给甲发消息","给甲、乙发消息说你好","给甲发消息说你好，但不要发送","不要给甲发消息说你好"]{
        try expect(DirectMessage.parse(invalid)==nil,"reject "+invalid)
    }
    plan("chatflow","给测试联系人发消息，说你好",active:"fixture.notes")
    try await until("only installed chat"){p.idle}
    try expect(!p.error && dev.launches==["钉钉"] && dev.captured.allSatisfy{$0=="fixture.ding"},"infer unique messenger")
    dev.names["微信"]=DirectMessage.weChatID
    plan("chatflow","给测试联系人发消息说你好",active:"fixture.notes")
    try await until("ambiguous channel"){p.choices.count==2}
    try expect(Set(p.choices)==Set(["钉钉","微信"]) && dev.shots==0 && dev.actions.isEmpty,"no sharing on ambiguous channel")
    p.chooseNumber(nil)
    try await until("channel selection cancelled"){p.idle}
    plan("chatflow",instruction,active:nil)
    try await until("single instruction"){p.idle}
    try expect(!p.error && dev.captured==Array(repeating:"fixture.ding",count:5),"only target captured "+p.reply)
    try expect(dev.events==[.open,.click,.type,.click,.click,.type,.click] && dev.typed==["测试联系人","你好"],"search, select, compose, send, observe")
    try expect(p.reply.contains("看到发给测试联系人"),"verified outcome")
    plan("chatflow-return","给测试联系人发消息说你好",active:"fixture.ding")
    try await until("already front"){p.idle}
    try expect(dev.launches.isEmpty && dev.events.last == .key && dev.actions.last?.value=="return" && !p.error,"verified return")
    for variant in ["duplicate","wrong","busy","draft","injected","uncertain"] {
        plan("chatflow-"+variant,instruction,active:"fixture.ding")
        try await until(variant){p.idle}
        let sends=dev.actions.filter{$0.text=="发送"}.count
        try expect(p.error && sends==(variant=="uncertain" ? 1 : 0),"no unintended delivery "+variant)
        if ["duplicate","wrong","busy"].contains(variant){try expect(dev.typed==["测试联系人"],"no premature message input")}
        if variant=="uncertain" {try expect(p.draft.isEmpty && p.reply.contains("不会重复发送"),"no resend")}
    }
    plan("chatflow",instruction)
    dev.wrongLaunch=true
    try await until("wait for app"){p.status.contains("等待")}
    try await Task.sleep(for:.milliseconds(350))
    try expect(dev.shots==0 && p.busy,"wrong window stays private")
    p.stop()
    try await Task.sleep(for:.milliseconds(150))
    try expect(dev.shots==0 && p.idle,"cancel wait")
    plan("chatflow","打开钉钉",active:nil)
    try await until("standalone launch"){p.idle}
    try expect(!p.error && dev.shots==0 && dev.events==[.open],"simple launch without image")
    let previousKeys=dev.secretReads
    dev.control=false;dev.screen=false
    plan("text","打开系统设置",active:nil)
    try await until("settings can launch"){p.idle}
    try expect(dev.launches==["系统设置"] && p.reply=="已打开系统设置" && !p.error && dev.shots==0 && dev.searches==0,"open Settings locally")
    let settings=try dev.scene()
    try expect(settings.systemSettings,"allow navigation without capturing the Settings window")
    plan("text","打开系统设置，然后点击显示器。",active:nil)
    try await until("settings pane deep link"){p.idle}
    try expect(dev.settings==["显示器"] && dev.shots==0 && !p.error,"local display pane")
    plan("text","点一下声音",active:SystemPage.bundle)
    try await until("existing pane"){p.idle}
    try expect(dev.settings==["显示器","声音"] && dev.shots==0 && !p.error,"switch page in Settings")
    try expect(SystemPage.parse("打开系统偏好设置里面的蓝牙",inside:false)?.title=="蓝牙","legacy name")
    try expect(SystemPage.parse("打开蓝牙设置",inside:false)?.title=="蓝牙","explicit pane")
    try expect(SystemPage.parse("打开蓝牙",inside:false)==nil && SystemPage.parse("打开系统设置然后关闭蓝牙",inside:false)==nil,"no toggle interpreted as navigation")
    plan("text","打开天气",active:nil)
    try await until("spotlight"){p.idle}
    try expect(dev.searches==1 && dev.launches==["天气"] && dev.activeBundle=="fixture.weather" && !p.error && dev.secretReads==previousKeys,"Spotlight only on miss")
    dev.control=true;dev.screen=true
    dev.names.removeValue(forKey:"天气")
    plan("text","打开天气，然后往下滑",active:nil)
    try await until("spotlight and scroll"){p.idle}
    try expect(dev.events==[.open,.scroll] && dev.searches==2 && dev.shots==0 && dev.secretReads==previousKeys,"local continuation on actual target")
    plan("text","打开备忘录，下一页",active:nil)
    try await until("launch and page down"){p.idle}
    try expect(dev.events==[.open,.key] && dev.actions.last?.value=="pagedown" && dev.shots==0,"local after direct launch")
    try expect(Local.namedControl("帮我点一下「保存」按钮。")?.1=="保存","natural click wording")
    try expect(Local.match("请往下滑一下",scene:nil)?.dy==550,"natural scroll wording")
    try expect(Local.match("向上滑动",scene:nil)?.dy == -550,"scroll up")
    try expect(Dialogue.corrected("康熙的熙",for:"陈鑫")=="陈熙","two-character correction")
    try expect(Dialogue.corrected("是康熙的西。",for:"陈西")=="陈熙","resolve second ASR homophone")
    try expect(Dialogue.corrected("张三的张",for:"章一平")=="张一平","correct surname by reading")
    try expect(Dialogue.corrected("不是陈鑫，是陈熙",for:"陈鑫")=="陈熙","replace the whole name")
    try expect(Dialogue.split("发消息给陈鑫，说你好",allowShort:true)?.1=="你好","verb before recipient")
    let oneTurn=Dialogue.split("发消息给陈鑫，康熙的熙",allowShort:true)
    try expect(oneTurn?.0=="陈熙" && oneTurn?.1==nil,"single-turn spelling clue is not a message body")
    try expect(Dialogue.split("给陈鑫发消息。",allowShort:true)?.0=="陈鑫","missing message body")
    p.reset()
    plan("chatflow-filehelper","点击进入微信",active:"fixture.notes")
    try await until("enter WeChat"){p.idle}
    try expect(!p.error && dev.events==[.open] && dev.launches==["微信"] && dev.shots==0,"no click or screenshot in Notes")
    p.draft="给文件传输助手发消息说你好";p.submit()
    try await until("message file helper"){p.idle}
    try expect(!p.error && dev.captured==Array(repeating:DirectMessage.weChatID,count:5) && dev.typed==["文件传输助手","你好"],"WeChat built-in helper")
    try expect(dev.actions.filter{$0.text=="发送"}.count==1 && p.reply.contains("看到发给文件传输助手"),"verified single delivery to helper")
    p.reset()
    plan("chatflow-filehelper","给文件传输助手发小信息说你好",active:"fixture.notes")
    try await until("infer helper"){p.idle}
    try expect(!p.error && dev.launches==["微信"] && dev.typed==["文件传输助手","你好"],"helper without prior app")
    try expect(p.pending==nil && dev.actions.filter{$0.text=="发送"}.count==1,"transcription variant without send confirmation")
    plan("chatflow-group","打开微信",active:"fixture.notes")
    try await until("activate for group"){p.idle}
    p.draft="给每天慢跑十公里的群聊里面发消息说我是小助手";p.submit()
    try await until("automatic group send"){p.idle}
    try expect(!p.error && p.pending==nil && dev.typed==["每天慢跑","我是小助手"],"group: fragment searched and body sent verbatim "+p.reply)
    try expect(dev.actions.first{$0.text=="选择群聊"}?.y==310 && dev.actions.filter{$0.text=="发送"}.count==1,"right group only and one dispatch")
    try expect(dev.captured==Array(repeating:DirectMessage.weChatID,count:5),"never target the previous app")
    p.reset()
    plan("chatflow-position","打开微信，给我聊天帮的第一个人发消息说好的",active:"fixture.notes")
    try await until("first chat"){p.idle}
    try expect(!p.error && dev.events==[.open,.click,.click,.type,.click] && dev.typed==["好的"] && dev.actions[1].y==105,"pinned group, no keyword "+p.reply)
    try expect(dev.shots==4 && p.reply.contains("模拟置顶群") && p.pending==nil,"verify actual group title")
    plan("chatflow-meaning","打开微信",active:nil)
    try await until("new chat context"){p.idle}
    let beforeIntent=dev.secretReads
    dev.activeBundle="fixture.notes"
    p.draft="刚说的那个软件，排在最上头的那位，替我回个好的";p.submit()
    try await until("semantic selection"){p.idle}
    try expect(!p.error && dev.typed==["好的"] && dev.captured==Array(repeating:DirectMessage.weChatID,count:4),"model selected list, not literal recipient "+p.reply)
    try expect(dev.secretReads==beforeIntent+1 && dev.actions.filter{$0.text=="发送"}.count==1,"one key lookup and one dispatch")
    plan("chatflow-active","帮我回个好的",active:DirectMessage.weChatID)
    try await until("active chat"){p.idle}
    try expect(!p.error && dev.typed==["好的"] && dev.events==[.click,.type,.click] && dev.shots==3,"reply in active chat")
    plan("chatflow-changed","打开微信，给我聊天框的第一个人发消息说好的",active:DirectMessage.weChatID)
    try await until("changed order"){p.idle}
    try expect(p.error && dev.events==[.click] && dev.typed.isEmpty,"changed order caught at editor before typing")
    plan("chatflow-question","打开微信，给小王发消息说你好是什么意思？",active:"fixture.notes")
    try await until("answer without action"){p.idle}
    try expect(!p.error && dev.events.isEmpty && dev.shots==0 && p.reply=="只是提问","intent analysis before opening")
    p.reset()
    plan("chatflow-context","打开微信",active:nil)
    try await until("remember launch"){p.idle}
    dev.activeBundle="fixture.notes"
    func turn(_ text:String) async throws {
        p.draft=text;p.submit()
        try await until("conversation "+text){p.idle}
    }
    try await turn("发消息给陈鑫")
    try expect(p.reply.contains("微信") && p.reply.contains("陈鑫") && dev.shots==0,"remember app after focus moved")
    try await turn("康熙的熙")
    try expect(p.reply.contains("陈熙") && !p.reply.contains("陈鑫") && dev.shots==0,"correction entirely local")
    try await turn("就说你好")
    try expect(!p.error && dev.captured==Array(repeating:DirectMessage.weChatID,count:5) && dev.typed==["陈熙","你好"],"corrected WeChat DM")
    let attempts=dev.actions.count
    try await turn("康熙的熙")
    try expect(p.reply.contains("没有重发") && dev.actions.count==attempts,"late corrections cannot resend")
    plan("chatflow-context","打开微信",active:nil)
    try await until("ready for short turns"){p.idle}
    try await turn("给陈鑫")
    try await turn("康熙的熙")
    try expect(p.reply.contains("陈熙") && p.reply.contains("微信") && dev.shots==0,"short form with remembered messenger")
    p.reset()
    plan("chatflow-context","打开微信",active:nil)
    try await until("interruption ready"){p.idle}
    let count=voice.starts
    p.startListening()
    try await until("listen again"){voice.starts>count}
    voice.text?("给陈鑫发消息说你好");voice.end?(nil)
    try await until("before dispatch"){dev.typed==["陈鑫"] && p.busy && voice.starts>=count+2}
    voice.text?("康熙的熙");voice.end?(nil)
    try await until("correct during search"){!p.busy && p.reply.contains("看到发给陈熙")}
    try expect(dev.typed==["陈鑫","陈熙","你好"] && dev.actions.filter{$0.text=="发送"}.count==1 && p.listening,"no old send, body preserved")
    p.dismiss()
    print("OK  context, reversed recipient, ASR correction, interrupt search, post-send correction")
    print("OK  local System Settings, native page routing, Spotlight fallback, follow-up keyboard and scrolling")
    print("OK  microphone lifecycle (synthetic), app routing, single-task execution, privacy, contact match, draft validation, no duplicate sends")
}

#endif
