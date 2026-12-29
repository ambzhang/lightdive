import AppKit

/// All names and windows are fictional. This drives the real routing, layout
/// inference, observation and delivery code with a fake input boundary.
@MainActor func globalChecks() async throws {
    let suite="app.lightcue.global."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer {prefs.removePersistentDomain(forName:suite)}
    let dev=FakeDevice(),voice=FakeVoice(),wx=DirectMessage.weChatID
    dev.names["微信"]=wx
    dev.names["飞书"]="fixture.lark"
    dev.names["星聊"]="fixture.custom"
    dev.names["样例笔记"]="fixture.notepad"
    let p=Pilot(device:dev,prefs:prefs,voice:voice)
    defer {p.dismiss()}
    func wait(_ label:String,_ check:()->Bool) async throws {
        let started=tick()
        while !check() && tick()-started<4 {try await Task.sleep(for:.milliseconds(10))}
        try expect(check(),label+" "+p.status+" "+p.reply+" "+String(describing:p.choices))
    }
    func say(_ t:String) async throws {
        try await wait(t){voice.end != nil}
        let starts=voice.starts
        voice.text?(t);voice.end?(nil)
        try await wait(t){voice.starts>starts}
    }
    func mock(_ scene:Scene,_ flow:Delivery?,body:String,title:String="测试甲",search:Bool=false)->ChatLayout {
        typealias Node=ChatLayout.Node
        var nodes=[Node]()
        func r(_ x:Double,_ y:Double,_ w:Double,_ h:Double)->CGRect {CGRect(x:x,y:y,width:w,height:h)}
        nodes.append(Node(role:"AXList",rect:r(55,85,240,600),hints:search ? "搜索结果":"最近会话"))
        nodes.append(Node(role:"AXRow",rect:r(55,90,240,68),parent:0,selected:true))
        nodes.append(Node(role:"AXStaticText",rect:r(120,103,90,21),value:"测试甲",parent:1))
        nodes.append(Node(role:"AXStaticText",rect:r(120,129,140,19),value:"预览里的名字",parent:1))
        nodes.append(Node(role:"AXRow",rect:r(55,160,240,68),title:"测试乙",hints:"group-chat",parent:0))
        nodes.append(Node(role:"AXScrollBar",rect:r(282,85,11,600),value:"0",parent:0))
        nodes.append(Node(role:"AXTextField",rect:r(55,36,240,34),title:"搜索",value:search ? flow?.query:"",hints:"AXSearchField"))
        nodes.append(Node(role:"AXHeading",rect:r(345,42,330,34),title:title))
        nodes.append(Node(role:"AXGroup",rect:r(330,90,650,406),hints:"chat-history"))
        nodes.append(Node(role:"AXButton",rect:r(398,240,180,117),title:"视频 发送",parent:8))
        nodes.append(Node(role:"AXTextArea",rect:r(320,524,600,150),value:flow?.stage == .dispatch ? body:"",hints:"输入消息",focused:true))
        nodes.append(Node(role:"AXButton",rect:r(930,604,52,35),title:"发送"))
        if flow?.stage == .verify {nodes.append(Node(role:"AXStaticText",rect:r(780,431,130,40),value:body,hints:"outgoing delivered",parent:8))}
        return ChatLayout(frame:scene.frame,nodes:nodes)
    }
    func reset(_ app:String,body:String="你好",header:String="测试甲",chat:Bool=false,search:Bool=false) {
        p.reset();dev.reset(app);dev.visibleChat=chat
        dev.people=[]
        dev.proof={a,flow in a.action == .click && (flow.stage == .editor || flow.stage == .search)}
        dev.surface={flow,scene in
            let parser=mock(scene,flow,body:body,title:header,search:search && flow.stage == .contact)
            return parser.analyse(flow).ui.observation(for:flow,in:scene)
        }
        p.startListening()
    }
    func sent(_ id:String,_ body:String="你好",_ row:Bool=true) async throws {
        try await wait(id){!p.busy}
        try expect(!p.error && dev.activeBundle==id && dev.typed.last==body && dev.actions.last?.text=="发送" && dev.events.filter{$0 == .type}.count==1,"send "+id+" "+p.reply+" "+String(describing:dev.events))
        try expect(dev.events.filter{$0 == .click}.count==(row ? 2:1),"expected row and send")
        try expect(dev.shots==0 && dev.secretReads==0 && !dev.launches.contains("微信"),"no WeChat, cloud or secrets")
    }
    reset("fixture.ding")
    let scene=try dev.scene()
    let layout=mock(scene,nil,body:"你好")
    let parsed=layout.analyse()
    let sample=Delivery(message:DirectMessage.parse("给第一个对话发消息说你好")!,bundle:wx)
    try expect(layout.conversationList(sample)?.ui.rows.first?.name=="测试甲","fallback via named AX conversation list")
    var history=layout
    history.nodes[0].hints="chat_message_list"
    try expect(history.conversationList(sample)==nil,"history never substitutes a list")
    try expect(parsed.chat && parsed.ui.rows.map{$0.name}==["测试甲","测试乙"] && parsed.ui.atTop==true,"row title, not preview")
    try expect(parsed.ui.header=="测试甲" && parsed.ui.editor?.value=="" && parsed.ui.send?.midX==956,"composer and send, not video")
    do {
        typealias N=ChatLayout.Node
        func box(_ x:Int,_ y:Int,_ w:Int,_ h:Int)->CGRect {CGRect(x:x,y:y,width:w,height:h)}
        let rows=[
            N(role:"AXOutline",rect:box(0,70,98,440)),
            N(role:"AXList",rect:box(102,80,240,600),title:"消息"),
            N(role:"AXButton",rect:box(102,85,240,20),title:"置顶",hints:"edge-group",parent:1),
            N(role:"AXRow",rect:box(102,110,240,54),title:"甲",value:"不能当成姓名",hints:"edge-conv",parent:1),
            N(role:"AXRow",rect:box(102,165,240,54),title:"乙",value:"你好",hints:"edge-conv",parent:1,selected:true),
            N(role:"AXButton",rect:box(102,220,240,20),title:"群聊",hints:"edge-group",parent:1),
            N(role:"AXRow",rect:box(102,245,240,54),title:"开发组",hints:"edge-conv",parent:1),
            N(role:"AXButton",rect:box(102,302,240,20),title:"单聊",hints:"edge-group",parent:1),
            N(role:"AXRow",rect:box(102,325,240,54),title:"丙",hints:"edge-conv",parent:1),
            N(role:"AXTable",rect:box(350,90,630,418),enabled:false),
            N(role:"AXTextArea",rect:box(782,420,145,34),value:"你好",parent:9),
            N(role:"AXTextArea",rect:box(352,516,630,100),value:"",focused:true),
            N(role:"AXButton",rect:box(907,626,60,30),title:"发送",enabled:false)]
        var view=ChatLayout(frame:scene.frame,nodes:rows)
        let list=view.analyse().ui
        try expect(list.rows.map{$0.name}==["甲","乙","开发组","丙"] && list.rows[2].group==true && list.rows[3].group==false,"native group labels excluded and direct section restored")
        try expect(list.header=="乙" && list.editor?.focused==true && list.send==nil,"disabled send helps locate focused empty field")
        var check=Delivery(message:.init(recipient:"乙",body:"你好"),bundle:scene.bundle)
        check.selectVisible(list.rows[1]);check.stage = .verify
        try expect(view.analyse(check).ui.sentText=="你好","selected conversation preview and outgoing bubble")
        view.nodes[10].rect=box(355,420,145,34)
        try expect(view.analyse(check).ui.sentText==nil,"incoming bubble cannot count as sent")
    }
    let empty=ChatLayout(frame:scene.frame,nodes:[layout.nodes[6]])
    try expect(!empty.analyse().chat,"standalone search box is not a chat")
    try await say("给第一个对话发消息说你好")
    try await sent("fixture.ding")
    if SpeechPack.location != nil {
        try expect(p.contactWords.names==["测试甲","测试乙"],"learn all visible titles, never the preview or outgoing text")
    }
    // A foreground conversation supersedes a previously used application.
    dev.activeBundle="fixture.lark";dev.actions=[]
    try await say("给当前会话发消息说你好")
    try await sent("fixture.lark","你好",false)
    reset(wx)
    try await say("在飞书里给第一个对话发消息说你好")
    try await sent("fixture.lark")
    reset(wx,body:"明天见")
    try await say("用星聊给第一个对话发消息")
    try await wait("body"){!p.busy && p.reply.contains("要发什么")}
    try await say("明天见")
    try await sent("fixture.custom","明天见")
    p.removeContactWord(nil)
    reset("fixture.notes",search:true)
    try await say("在星聊里找到测试甲然后发消息说你好")
    try await wait("search and send"){!p.busy}
    try expect(!p.error && dev.activeBundle=="fixture.custom" && dev.typed==["测试甲","你好"],"find with app "+p.reply+" "+String(describing:dev.typed))
    if SpeechPack.location != nil {
        try expect(p.contactWords.names==["测试乙"],"learn typed search results, ignore a guessed identity")
    }
    reset("fixture.custom",chat:true)
    try await say("给第一个对话发消息说你好")
    try await sent("fixture.custom")
    reset("fixture.custom",header:"测试乙",chat:true)
    try await say("给第一个群聊发消息说你好")
    try await sent("fixture.custom")
    reset("fixture.ding",search:true)
    try await say("给测试甲发消息说你好")
    try await wait("name"){!p.busy}
    try expect(!p.error && dev.typed==["测试甲","你好"] && dev.actions.last?.text=="发送","generic name search "+p.reply+" "+String(describing:dev.typed))
    do {
        let a=Delivery.Candidate(name:"测试甲",x:120,y:105,direct:true)
        let b=Delivery.Candidate(name:"测试假",x:120,y:205,direct:true)
        var moved=a;moved.y=305
        let binding=Delivery.SearchChoice(chosen:a,rows:[a,b])
        try expect(binding.rebind([b,moved])==moved,"track a selected contact after resort")
        try expect(binding.rebind([a,moved])==nil && binding.rebind([b])==nil,"never substitute duplicate or homophone")
        reset("fixture.ding",search:true)
        let original=dev.surface
        dev.surface={flow,s in
            guard flow.stage == .contact else {return original?(flow,s)}
            var o=Delivery.Observation(rows:flow.searchChoice==nil ? [a,b]:[b,moved],state:"contact")
            o.localRows=true
            return o
        }
        try await say("给测试甲发消息说你好")
        try await wait("before resort"){p.choices.count==2}
        let i=p.choices.firstIndex{$0.contains("测试甲")}!
        p.chooseNumber(i)
        try await wait("after resort"){!p.busy}
        try expect(!p.error && dev.actions.filter{$0.text=="选择联系人"}.map{$0.y}==[305] &&
                   dev.typed==["测试甲","你好"],"selected contact follows new coordinates "+p.reply)
    }
    do {
        reset("fixture.ding")
        var preflight=0
        dev.proof={action,flow in
            if flow.stage == .list {
                preflight+=1
                if preflight==1 {throw UnconfirmedTarget()}
            }
            return action.action == .click && flow.stage == .editor
        }
        let original=dev.surface
        dev.surface={flow,s in
            guard flow.stage == .list && preflight>0 else {return original?(flow,s)}
            var fresh=parsed.ui
            fresh.rows[0] = .init(name:"测试甲",rect:CGRect(x:55,y:237,width:240,height:68))
            fresh.rows[1] = .init(name:"测试乙",rect:CGRect(x:55,y:90,width:240,height:68),group:true)
            return fresh.observation(for:flow,in:s)
        }
        try await say("给第一个对话发消息说你好")
        try await sent("fixture.ding")
        try expect(preflight==2 && dev.actions.first?.point(scene.frame).y==271,"preflight retry keeps the initial first conversation")
    }
    do {
        reset("fixture.ding")
        var polls=0
        dev.surface={flow,s in
            var ui=mock(s,flow,body:"你好")
            if flow.stage == .verify {polls+=1}
            if flow.stage == .dispatch || (flow.stage == .verify && polls>=3) {
                ui.nodes.append(.init(role:"AXStaticText",rect:CGRect(x:780,y:325,width:130,height:40),
                                      value:"你好",hints:"outgoing delivered",parent:8))
            }
            return ui.analyse(flow).ui.observation(for:flow,in:s)
        }
        try await say("给第一个对话发消息说你好")
        try await sent("fixture.ding")
        try expect(polls==3 && dev.actions.filter{$0.text=="发送"}.count==1,"wait through two stale receipts, never resend")
        try await say("上次任务进度")
        try await wait("verified"){!p.busy}
        try expect(p.reply.contains("已核实发送"),"verified receipt remains queryable")
        let old=OutgoingEvidence(source:.native,copies:1,lastMatches:true)
        try expect(!old.hasNewCopy(after:old),"old bubble is not evidence")
        try expect(!OutgoingEvidence(source:.labelled,copies:2,lastMatches:true).hasNewCopy(after:old),"different reader")
        try expect(!OutgoingEvidence(source:.native,copies:2,lastMatches:false).hasNewCopy(after:old),"most recent must match")
    }
    let hidden=LocalOption(label:"搜索",x:100,y:35)
    for useButton in [true,false] {
        reset("fixture.ding",search:true)
        let original=dev.surface
        var ready=0
        dev.onSearch={SearchPanel(buttons:useButton ? [hidden]:[])}
        dev.surface={ [weak dev] flow,s in
            if flow.stage == .search {
                let opened=dev?.actions.contains(where:{useButton ? $0.x==hidden.x : $0.value=="cmd+f"}) ?? false
                guard opened else {return nil}
                ready+=1
                if ready<3 {return nil}
            }
            return original?(flow,s)
        }
        try await say("给测试甲发消息说你好")
        try await wait("recover contacts"){!p.busy}
        try expect(!p.error && dev.typed==["测试甲","你好"] && dev.actions.filter{$0.text=="发送"}.count==1,"recover hidden chat search "+p.reply)
        try expect(dev.actions.filter{useButton ? $0.x==hidden.x : $0.value=="cmd+f"}.count==1,"expand contact search once")
    }
    reset("fixture.ding",search:true)
    let firstProbe=dev.surface
    var probeCounter=0
    dev.surface={ flow,s in
        if flow.stage == .search {probeCounter+=1;if probeCounter<4 {return nil}}
        return firstProbe?(flow,s)
    }
    try await say("给测试甲发消息说你好")
    try await wait("deferred chat"){!p.busy}
    try expect(!p.error && dev.typed==["测试甲","你好"] && !dev.actions.contains{$0.value=="cmd+f"},"waiting for delayed search avoids shortcut")
    let unknown=ChatLayout.Node(role:"AXSearchField",rect:CGRect(x:50,y:50,width:220,height:30),value:nil)
    let bar=ChatLayout.Node(role:"AXTextField",rect:CGRect(x:10,y:10,width:820,height:24),title:"地址和搜索栏",value:"local")
    let lookup=Delivery(message:.init(recipient:"测试甲",body:"问好"),bundle:scene.bundle)
    let soft=ChatLayout(frame:scene.frame,nodes:[bar,unknown]).analyse(lookup)
    try expect(soft.search==1 && soft.ui.observation(for:lookup,in:scene)?.empty==false,"search field with no initial AX value replaces old query")
    reset("fixture.notes")
    try await say("给第一个对话发消息说你好")
    try await wait("choose app"){p.choices.contains("钉钉") && p.choices.contains("飞书") && p.choices.contains("微信")}
    try expect(dev.events.isEmpty,"no guessed default")
    let n=p.choices.firstIndex(of:"钉钉")!
    try await say("第\(n+1)个")
    try await sent("fixture.ding")
    // A successful app choice may precede the first populated AX frame.
    reset("fixture.notes")
    let fixture=dev.surface
    var probes=0
    dev.surface={flow,s in
        if flow.stage == .list {
            probes+=1
            if probes<4 {return nil}
        }
        return fixture?(flow,s)
    }
    try await say("给第一个对话发消息说你好")
    try await wait("delayed list app picker"){p.choices.contains("钉钉")}
    try await say("第\(p.choices.firstIndex(of:"钉钉")!+1)个")
    try await sent("fixture.ding")
    try expect(probes==4 && dev.launches==["钉钉"],"do not reopen the selected application")
    reset("fixture.ding")
    let moved=ChatSurface.Row(name:"测试甲",rect:CGRect(x:55,y:290,width:240,height:68))
    dev.people=[moved]
    try await say("给测试甲发消息说你好")
    try await sent("fixture.ding")
    try expect(dev.actions.first?.point(scene.frame).y==124,"follow the unique name after row moved")
    var named=Delivery(message:.init(recipient:"测试甲",body:"你好"),bundle:scene.bundle)
    named.selectVisible(moved)
    var dupe=parsed.ui
    dupe.rows.append(.init(name:"测试甲",rect:CGRect(x:55,y:210,width:240,height:68)))
    try expect(dupe.observation(for:named,in:scene)==nil,"moved row with duplicate name cannot be guessed")
    named.canRelocate=false
    try expect(parsed.ui.observation(for:named,in:scene)==nil,"disappearing duplicate does not become the remaining one")
    let vf=scene.frame
    func label(_ value:String,_ x:Int,_ y:Int,_ width:Int)->ChatVision.Line {
        .init(text:value,rect:CGRect(x:x,y:y,width:width,height:17))
    }
    let hints=[label("搜索或提问",90,31,92),label("测试甲",130,91,54),label("12:20",284,92,42),
               label("测试乙发来视频",130,115,145),label("模拟群（5）",130,163,105),label("昨天",290,163,36),
               label("预览",130,186,35),label("聊天记录",390,114,100),label("视频",544,220,60),label("12:23",823,194,50)]
    let grouped=[label("AI 搜索或提问(⌘F)",380,7,110),label("消息",26,88,21),label("置顶",95,84,23),
                 label("标题甲",126,108,75),label("08:20",301,110,21),label("预览一",127,125,155),
                 label("群聊",95,144,21),label("讨论室",127,169,132),label("预览二",124,187,183),
                 label("另一人",122,229,42),label("昨天",306,230,16),label("预览三",126,246,82),
                 label("会话中视频",410,108,122)]
    let wideChat=CGRect(x:0,y:0,width:1360,height:837)
    guard let sidebar=ChatVision.roster(grouped,frame:wideChat) else {throw Problem("no sectioned sidebar")}
    try expect(sidebar.rows.map{$0.name}==["标题甲","讨论室","另一人"] && sidebar.rows[1].group==true,
               "global search to right of pinned and grouped chat rows, one missing timestamp")
    try expect(ChatVision.roster(grouped+[label("搜索结果",120,51,60)],frame:wideChat)==nil,
               "ignore search overlay above sections")
    var active=Delivery(message:.init(recipient:DirectMessage.fileHelper,body:"练习"),bundle:wx)
    let full=hints+[label("文件传输助手",650,49,114),label("输入消息",653,590,68),label("发送",929,646,36),
                    label("文件传输助手",554,340,118)]
    let whole=ChatVision.windowPeople(full,frame:vf,known:nil,flow:active)
    try expect(whole.filter{$0.name==DirectMessage.fileHelper}.count==1 && whole.last?.currentThread==true,
               "right-side header outside old crop, never a message bubble")
    let preview=ChatVision.windowPeople(hints+[label("文件传输助手",130,186,127),label("文件传输助手",551,210,136)],frame:vf,known:nil,flow:active)
    try expect(!preview.contains{$0.name==DirectMessage.fileHelper},"matching text in history and preview is not a conversation")
    var partial=ChatSurface()
    partial.sidebar=CGRect(x:70,y:66,width:295,height:524)
    partial.rows=[.init(name:"测试甲",rect:CGRect(x:90,y:80,width:248,height:60))]
    partial.header="测试甲"
    let combined=ChatVision.windowPeople(hints,frame:vf,known:partial,flow:active)
    try expect(combined.map{$0.name}==["测试甲","模拟群"],"one row from AX, second from full-window OCR, no duplicate header")
    if let target=whole.last {
        active.selectVisible(target)
        try expect(active.stage == .editor && active.recipient==DirectMessage.fileHelper,"active title goes to editor")
    }
    guard let painted=ChatVision.roster(hints,frame:vf) else {throw Problem("missing drawn list")}
    try expect(painted.rows.map{$0.name}==["测试甲","模拟群"] && painted.rows.last?.group==true,"title rows only")
    try expect(ChatVision.roster(Array(hints.dropFirst()),frame:vf)==nil,"no list without search heading")
    try expect(ChatVision.roster(hints+[label("搜索结果",115,60,64)],frame:vf)==nil,"search results are not recent chats")
    try expect(ChatVision.roster(hints.filter{$0.text != "测试甲"},frame:vf)==nil,"do not renumber missing title")
    var position=Delivery(message:sample.message,bundle:scene.bundle)
    guard let up=painted.observation(for:position,in:scene),case .actions(let scroll,.list)=try position.evaluate(up,scene:scene),
          let ready=painted.observation(for:position,in:scene),case .actions(let go,.editor)=try position.evaluate(ready,scene:scene)
    else {throw Problem("failed list scroll")}
    try expect(ChatVision.confirms(scroll[0],flow:position,scene:scene,fresh:painted),"scroll inside roster only")
    try expect(ChatVision.confirms(go[0],flow:position,scene:scene,fresh:painted),"valid fresh title")
    var stale=painted
    stale.rows[0]=ChatSurface.Row(name:"另一个人",rect:stale.rows[0].rect)
    try expect(!ChatVision.confirms(go[0],flow:position,scene:scene,fresh:stale),"recycled row")
    try expect(!ChatVision.confirms(Action(action:.click,x:540,y:330),flow:position,scene:scene,fresh:painted),"not a video")
    position.stage = .editor
    let thread=[label("测试甲",370,40,66),label("发送",898,644,38)]
    try expect(ChatVision.composer(thread,frame:vf,flow:position)==nil,"blank rectangle is not an editor")
    let hint=label("输入消息",379,579,73)
    guard let emptyEditor=ChatVision.composer(thread+[hint],frame:vf,flow:position),
          let editor=emptyEditor.observation(for:position,in:scene),case .actions(let writes,.dispatch)=try position.evaluate(editor,scene:scene)
    else {throw Problem("visual composer")}
    try expect(ChatVision.confirms(writes[0],flow:position,scene:scene,fresh:emptyEditor),"click placeholder")
    try expect(ChatVision.confirms(writes[1],flow:position,scene:scene,fresh:emptyEditor),"same empty composer")
    try expect(ChatVision.composer([label("别人",370,40,64),hint,thread[1]],frame:vf,flow:position)==nil,"wrong header")
    position.stage = .dispatch
    try expect(ChatVision.composer(thread+[label("已有内容",400,584,73)],frame:vf,flow:position)==nil,"unrelated draft")
    guard let full=ChatVision.composer(thread+[label(position.message.body,380,581,60)],frame:vf,flow:position),
          let dispatch=full.observation(for:position,in:scene),case .actions(let send,.verify)=try position.evaluate(dispatch,scene:scene)
    else {throw Problem("visual draft")}
    try expect(ChatVision.confirms(send[0],flow:position,scene:scene,fresh:full),"send button from fresh window")
    position.stage = .verify
    try expect(ChatVision.composer(thread+[hint],frame:vf,flow:position)==nil,"no fabricated receipt")
    print("PASS delayed DingTalk selection, shifted row, duplicate names, drawn list, composer and stale proof")
    reset("fixture.ding",header:"另一个会话")
    try await say("给第一个对话发消息说你好")
    try await wait("changed title"){!p.busy}
    try expect(p.error && dev.events==[.click] && dev.typed.isEmpty,"title mismatch")
    reset("fixture.notes")
    try await say("在样例笔记里输入早上好")
    try await wait("non chat"){!p.busy}
    try expect(dev.activeBundle=="fixture.notepad" && dev.typed==["早上好"],"non chat routing "+p.reply)
    // Real world side effects never leave FakeDevice.
    for (name,id) in [("终端","com.apple.Terminal"),("iTerm","com.googlecode.iterm2"),("快捷指令","com.apple.shortcuts"),("自动操作","com.apple.Automator"),("脚本编辑器","com.apple.ScriptEditor2"),("钱包","com.apple.Wallet"),("密码","com.apple.Passwords"),("密码笔记","fixture.password-notes")] {
        dev.names[name.lowercased()]=id
        reset("fixture.notes")
        try await say("打开"+name)
        try await wait("launch "+name){!p.busy}
        try expect(!p.error && dev.activeBundle==id && dev.launches==[name] && p.pending==nil,"open "+name+" "+p.reply)
    }
    reset("com.apple.Terminal")
    try await say("按下cmd+shift+4")
    try await wait("key combination"){!p.busy}
    try expect(!p.error && dev.actions.last?.value=="cmd+shift+4","shortcut")
    try await say("向下滚动5000像素")
    try await wait("scroll"){!p.busy}
    try expect(dev.actions.last?.dy==5000,"scroll without artificial cap")
    for name in ["删除","发送","支付","确认","允许","安装","执行脚本","退出","分享","授权","清空","登录","delete","send","upload","purchase"] {
        reset("fixture.password")
        dev.options=[LocalOption(label:name,x:120,y:320)]
        try await say("点击"+name)
        try await wait("label "+name){!p.busy}
        try expect(!p.error && dev.events==[.click] && p.pending==nil,name+" "+p.reply)
    }
    reset("fixture.ding",body:"合同明天再确认")
    prefs.set(1,forKey:"limit")
    try await say("给第一个对话发消息说合同明天再确认")
    try await sent("fixture.ding","合同明天再确认")
    try expect(p.pending==nil,"no confirmation keyword gate")
    let large=String(repeating:"轻指🌊",count:1600)+"\n下一行"
    for action in [Action(action:.type,value:large),Action(action:.open,value:"/System/Applications/Utilities/Terminal.app"),Action(action:.open,value:String(repeating:"a",count:128)),Action(action:.scroll,x:1,y:2,dy:6000)] {try action.validate()}
    try expect(DirectMessage.parse("给甲发消息说"+large)?.body==large,"multi-line payload")
    try expect(Intent.common("输入第一行\n第二行")=="输入：第一行\n第二行","multi-line intent")
    for name in ["李和平","A/B：小组","与夏","「研发、产品」"] {
        try expect(DirectMessage.parse("给"+name+"发消息说你好")?.recipient==DirectMessage.unquote(name),"literal recipient "+name)
    }
    try expect(DirectMessage.parse("给小明发消息说「！」")?.body=="！","quoted punctuation payload")
    for (key,code) in [("cmd+q",12),("command+option+esc",53),("⌘⇧4",21),("ctrl+v",9),("cmd+shift+return",36),("alt+f12",111),("space",49),("回车",36),("tab",48),("delete",51),("right",124)] {
        try expect(KeyStroke.parse(key)?.code==CGKeyCode(code),"keycode "+key)
    }
    try expect(KeyStroke.parse("⌘⌥⇧A")?.flags==[.maskCommand,.maskAlternate,.maskShift],"modifier composition")
    let path="/System/Applications/Utilities/Terminal.app"
    try expect(LaunchRequest.parse("打开"+path,lookup:{$0==path ? "com.apple.Terminal":nil})?.bundle=="com.apple.Terminal","absolute application path")
    print("PASS simulated app activation including Terminal, arbitrary modifiers, multi-line input, large scroll, direct effect labels and delivery")
    print("PASS generic app routing, labels, current chat and app switch, voice choices, groups, contact search, title mismatch, no implicit WeChat, non-chat typing")
}
