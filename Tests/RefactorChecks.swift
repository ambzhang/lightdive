import AppKit

func quickChecks() throws {
    let scene=Scene(frame:CGRect(x:-1000,y:24,width:1000,height:700),pid:20,name:"微信",bundle:DirectMessage.weChatID,id:7)
    var dialog=Dialogue()
    func lookup(_ name:String)->String? {name=="微信" ? DirectMessage.weChatID:nil}
    for question in ["给聊天框第一个人发消息","给聊天框第一个人消息","给聊天框的第一个人发条消息。","给聊天框里第一位联系人发消息说","给聊天框里第1个人发信息","给我聊天帮第一个人发消息","在微信里面，给聊天框第一个人发消息","发消息给聊天列表的第一个人"] {
        let launch=LaunchRequest.parse(question,lookup:lookup)
        guard case .answer(let answer)=dialog.prepare(question,explicit:launch,foreground:"微信",lookup:lookup) else {throw Problem("No followup: "+question)}
        try expect(dialog.awaitingBody && answer.contains("要发什么") && dialog.draft?.position?.index==1,question+" -> "+answer)
        guard case .command(let message)=dialog.prepare("你好",explicit:nil,foreground:nil,lookup:lookup) else {throw Problem("No command for "+question)}
        let target=LaunchRequest.parse(message,lookup:lookup)
        let note=DirectMessage.parse(target?.followUp ?? "")
        try expect(target?.bundle==DirectMessage.weChatID && note?.position?.index==1 && note?.body=="你好","bare follow-up "+question)
        dialog=Dialogue()
    }
    for phrase in ["给聊天框第一个人发消息说你好","给聊天框第一个人消息说你好","打开微信给聊天框的第一个人发一条消息，说你好","用微信给聊天框第一位发消息：你好","在微信里，给聊天列表第一条会话发消息说你好"] {
        guard case .command=dialog.prepare(phrase,explicit:LaunchRequest.parse(phrase,lookup:lookup),foreground:"微信",lookup:lookup) else {throw Problem("No route: "+phrase)}
        try expect(dialog.draft?.position?.index==1 && dialog.draft?.body=="你好",phrase)
        dialog=Dialogue()
    }
    for change in ["打开日历","向下滚动","算了","停止","不要发送","取消发送","点击保存","新建标签页"] {
        _=dialog.prepare("给聊天框第一个人发消息",explicit:nil,foreground:"微信",lookup:lookup)
        let next=dialog.prepare(change,explicit:nil,foreground:"微信",lookup:lookup)
        try expect(next==nil && dialog.draft==nil,"new task treated as payload "+change)
    }
    let last=QuickPlan.Scroll(Action(action:.scroll,x:500,y:500,dy:-100),scene,now:1)
    func plan(_ text:String)->[Action]? {QuickPlan.plan(text,scene:scene,last:last,now:2)}
    try expect(plan("再滚一点")?.first?.dy == -200,"repeat prior direction")
    var other=scene;other.id=8
    try expect(QuickPlan.plan("再滚一点",scene:other,last:last,now:2)==nil && QuickPlan.plan("再滚一点",scene:scene,last:last,now:18)==nil,"scope scroll by window/time")
    try expect(plan("向下滚动三百像素")?.first?.dy==300,"spoken scroll")
    try expect(plan("向上滑一点")?.first?.dy == -200,"short scroll")
    try expect(plan("查找，然后输入“项目周报”")?.compactMap{$0.value}==["cmd+f","项目周报"],"two step find")
    try expect(plan("圈出 500,500")?.first?.point(scene.frame)==CGPoint(x:-500,y:374),"normalised mark")
    try expect(plan("点击 250，400")?.first?.action == .click,"position")
    try expect(plan("输入「你好」")?.first?.value=="你好","quoted content")
    for invalid in ["点击 500,500 然后支付","查找“内容”后关闭","不要向下滚动","如果有窗口请全选","点击1001,0","怎么新建标签页"] {
        try expect(plan(invalid)==nil,"compound request not truncated "+invalid)
    }
    for command in ["全选","复制","放大","加粗","斜体","新建标签页","下一个标签页","上一个标签页","恢复标签页","滚到底部","回到顶部","重做"] {
        guard let a=plan(command)?.first else {throw Problem(command)}
        try a.validate();try expect(a.action == .key,command)
    }
    let dm=DirectMessage.parse("给聊天框第一个人发消息说你好")!
    var flow=Delivery(message:dm,bundle:scene.bundle)
    var surface=ChatSurface()
    surface.sidebar=CGRect(x:-940,y:80,width:220,height:590)
    surface.rows=[.init(name:"另一个人",rect:CGRect(x:-940,y:154,width:210,height:68)),.init(name:"置顶群",rect:CGRect(x:-940,y:82,width:210,height:68))]
    guard let probe=surface.observation(for:flow,in:scene),case .actions(let up,.list)=try flow.evaluate(probe,scene:scene) else {throw Problem("missing scroll to top")}
    try expect(up.first?.dy == -1250,"confirm unknown list offset")
    guard let selection=surface.observation(for:flow,in:scene),case .actions(let select,.editor)=try flow.evaluate(selection,scene:scene) else {throw Problem("missing first row")}
    let aimed=select.first?.point(scene.frame) ?? .zero
    try expect(abs(aimed.x+835)<0.001 && abs(aimed.y-116)<0.001 && flow.recipient=="置顶群","logical position on second screen \(aimed)")
    flow.stage = .editor
    var wrong=flow
    var mismatch=false
    do {_=try wrong.evaluate(#"{"state":"editor","header":"其他联系人","direct":true,"empty":true,"x":500,"y":880}"#,scene:scene)}catch{mismatch=true}
    try expect(mismatch,"selection changed before input")
    surface.header="置顶群 (24)";surface.editor=(CGRect(x:-690,y:530,width:650,height:170),"",false)
    guard let editor=surface.observation(for:flow,in:scene),case .actions(let write,.dispatch)=try flow.evaluate(editor,scene:scene) else {throw Problem("header match")}
    try expect(write.last?.value=="你好" && flow.isGroup,"group resolved from header")
    flow.stage = .dispatch
    try expect(surface.observation(for:flow,in:scene)==nil,"no guessing Return")
    flow.stage = .verify
    try expect(surface.observation(for:flow,in:scene)==nil,"empty draft alone is no receipt")
    print("OK  chat ordinals, two-turn speech, deterministic actions, scroll continuity, AX title verification")
}

@MainActor func chatReplay(_ origin:String,phrases:[String]=[]) async throws {
    let suite="app.lightcue.replay."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    #if TRANSPORT_FIXTURES
    prefs.set(16,forKey:"limit") // Legacy mock response budget; not used by the offline build.
    #endif
    defer {prefs.removePersistentDomain(forName:suite)}
    let dev=FakeDevice(),voice=FakeVoice()
    dev.names["微信"]=DirectMessage.weChatID
    let p=Pilot(device:dev,prefs:prefs,voice:voice)
    prefs.set(125,forKey:"delay")
    let body=phrases.isEmpty ? "好的" : "你好"
    #if TRANSPORT_FIXTURES
    var m=Profile(.chat);m.model="unit";m.base=origin+"chatflow-position/v1";m.approved=true
    if phrases.isEmpty {p.update(m)}
    #endif
    dev.reset(nil)
    dev.surface={flow,scene in
        var ui=ChatSurface()
        ui.sidebar=CGRect(x:55,y:66,width:245,height:620)
        ui.atTop=true
        ui.rows=[.init(name:"乙",rect:CGRect(x:56,y:150,width:240,height:70)),.init(name:"模拟置顶群",rect:CGRect(x:56,y:70,width:240,height:70))]
        ui.header="模拟置顶群（8）"
        ui.editor=(CGRect(x:310,y:550,width:660,height:120),flow.stage == .dispatch ? body : "",true)
        ui.send=CGRect(x:900,y:630,width:74,height:34)
        if !phrases.isEmpty && flow.stage == .verify {
            return .init(group:true,state:"verify",empty:true,header:"模拟置顶群",outgoing:dev.typed.last,sent:true)
        }
        return ui.observation(for:flow,in:scene)
    }
    func wait(_ what:String,_ condition:()->Bool) async throws {
        let before=tick()
        while !condition() && tick()-before<5 {try await Task.sleep(for:.milliseconds(10))}
        try expect(condition(),what+" "+p.reply+" "+p.status)
    }
    p.startListening()
    let script=phrases.isEmpty ? ["打开微信","给聊天框第一个人发消息","好的"] : phrases
    for (idx,phrase) in script.enumerated() {
        try await wait("input ready"){voice.starts==idx+1}
        voice.text?(phrase);voice.end?(nil)
        if idx==1 && script.count>2 {
            try await wait("question visible"){!p.busy && p.reply.contains("要发什么")}
            try expect(dev.typed.isEmpty && dev.shots==0 && dev.secretReads==0 && dev.events==[.open],"no actions before body")
        }
    }
    try await wait("finish"){!p.busy && p.listening && p.reply.contains("看到发给模拟置顶群")}
    try expect(dev.events==[.open,.click,.click,.type,.click] && dev.typed==[body] && dev.actions[1].y==150,"one dispatch; correct row; no search")
    try expect(p.pending==nil && dev.shots==(phrases.isEmpty ? 1:0) && dev.secretReads==dev.shots,"request model only when needed")
    p.dismiss()
    print("OK  simulated WeChat first pinned group · typed only "+body+" · 1 send · screenshots "+String(dev.shots))
}
