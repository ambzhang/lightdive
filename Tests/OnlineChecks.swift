import AppKit
import Foundation

@MainActor func checkSessionCore() async throws {
    try await checkHybridVoice()
    let name="lightdive.online."+UUID().uuidString
    let prefs=UserDefaults(suiteName:name)!
    defer {prefs.removePersistentDomain(forName:name)}
    let d=FakeDevice()
    let pilot=Pilot(device:d,prefs:prefs,voice:FakeVoice())
    try expect(!pilot.online.enabled && d.secretReads==0,"clean install offline")
    var old=Profile(.responses);old.model="fixture";old.approved=true
    prefs.set(try JSONEncoder().encode([old]),forKey:"models")
    let imported=OnlineSettings.load(prefs)
    try expect(!imported.enabled && imported.connection?.id==old.id,"legacy config never activates sharing")
    var opts=imported
    opts.mode = .responses
    var refused=false
    do {try opts.configure("https://example.invalid","test",newKey:"",write:{_,_ in})} catch {refused=true}
    try expect(refused,"key cannot follow a change of service")
    opts.enabled=true
    try opts.configure("http://127.0.0.1:13452","test",newKey:"",write:{_,_ in})
    try expect(opts.connection?.id != old.id,"new profile identity")
    let turn=ScreenTurn(request:"q",history:[],trail:[],scene:"",image:nil,config:opts)
    let wire=try turn.wire(opts.connection!,key:"")
    let body=try JSONSerialization.jsonObject(with:wire.httpBody!) as! [String:Any]
    try expect(body["store"] as? Bool==false && body["tools"] != nil,"responses privacy and tools")
    var requested=turn
    requested.config.mode = .openAI
    requested.config.firstEffort = .high
    requested.config.nextEffort = PlanEffort.none
    let firstRequest=try requested.wire(opts.connection!,key:"")
    let planned=try JSONSerialization.jsonObject(with:firstRequest.httpBody!) as! [String:Any]
    try expect((planned["reasoning"] as? [String:String])?["effort"]=="high","first turn planning")
    requested.firstRound=false
    let nextRequest=try requested.wire(opts.connection!,key:"")
    let follow=try JSONSerialization.jsonObject(with:nextRequest.httpBody!) as! [String:Any]
    try expect((follow["reasoning"] as? [String:String])?["effort"] != "high","subsequent steps use their own setting")
    let sample=try LiveWire.continuousSetup()
    try expect(sample.contains("session.start") && sample.contains("gpt-live-1.2"),"Live session setup")
    try await checkVideoAndVoice(opts:opts,profile:old,prefs:prefs)
    var plan=ModelOutput()
    let deltas=[#"{"steps":[{"action":"done","#,#""text":"ok"}]}"#]
    var released=[DesktopStep]()
    for part in deltas {
        released+=try plan.receive(["type":"response.function_call_arguments.delta","delta":part],elapsed:4)
    }
    let call:[String:Any]=["type":"function_call","name":"act","call_id":"test-call","arguments":deltas.joined()]
    let event:[String:Any]=["type":"response.completed","response":["id":"test-id","output":[call],"usage":["input_tokens":20,"output_tokens":4]] as [String:Any]]
    released+=try plan.receive(event,elapsed:9)
    released+=try plan.end()
    try expect(released.count==1 && plan.usage.input==20 && plan.call=="test-call","Responses event and snapshot deduplication")
    var sub=OnlineSettings()
    sub.mode = .subscription
    try sub.configure("","demo",newKey:"",write:{_,_ in throw Problem("unexpected credential")})
    try expect(sub.connection?.base==ModelRoute.subscription.base,"ChatGPT mode does not use an API key")
    sub.select(sub.connection!)
    try expect(sub.mode == .subscription && sub.ear == .device,"subscription stays isolated")
    var decoded=StepDecoder()
    let a=try decoded.feed(#"{"steps":[{"action":"type","value":"left } [ \" "#)
    try expect(a.isEmpty,"no partial typing")
    let b=try decoded.feed(#"中文"},{"action":"click","x":123"#)
    try expect(b.count==1 && b.first?.value=="left } [ \" 中文","first action before envelope completes")
    let c=try decoded.feed(#","y":456}]}"#)
    try decoded.finish()
    try expect(c.count==1 && c[0].x==123,"fragmented argument single emission")
    var broken=StepDecoder()
    _=try broken.feed(#"{"steps":[{"action":"click","x":4"#)
    var truncated=false
    do {try broken.finish()} catch {truncated=true}
    try expect(truncated,"broken stream")
    let area=ScreenRegion.near(995,950)
    let mapped=area.map(DesktopStep(action:"click",x:500,y:500))
    try expect(mapped.x==875 && mapped.y==825,"normalized zoom")
    let picture=try ImageCodec.sample()
    let crop=try area.extract(picture)
    try expect(PixelFrame(crop,edge:256)?.width==64,"crop dimensions")
    let a1=PixelFrame(picture,edge:224)!,a2=PixelFrame(try ImageCodec.sample(),edge:224)!
    try expect(!a1.drifted(a2,x:500,y:500),"unchanged target")
    var delay=ViewChange()
    try expect(!delay.observe([],at:100) && !delay.observe([5],at:125) && delay.observe([],at:275),"settle after a change")
    var animate=ViewChange()
    for i in 0...5 {_=animate.observe([9],at:i*50)}
    try expect(animate.observe([9],at:300),"ignore persistent motion")
    let book=ScreenMemory()
    let scene=try d.scene(),now=tick()
    book.add(picture,in:scene,at:now,stable:true)
    var wrong=scene;wrong.id=12
    try expect(book.recent(wrong).isEmpty && book.recent(scene).count==1,"replay isolated to one window")
    book.expire(now+21)
    try expect(book.frames.isEmpty && book.pages.count==1,"recent frame expiry")
    book.expire(now+1801);try expect(book.pages.isEmpty,"page expiry")
    d.options=[.init(label:"保存",x:920,y:90)]
    let found=try await pilot.personalCommand("圈出保存按钮")
    try expect(found && pilot.floatingReply && !pilot.showingReply && d.actions.isEmpty,"annotation should never click")
    try expect(pilot.marks.book.visible.map(\.action)==["circle","reply"],"label beside local target")
    pilot.typeInstead()
    try expect(!pilot.marks.book.visible.isEmpty,"typing a follow-up preserves drawing")
    _=try await pilot.personalCommand("把刚才的圈改成箭头")
    try expect(pilot.marks.lastSubject?.action=="arrow" && d.actions.isEmpty,"offline correction")
    _=try await pilot.personalCommand("清除标注")
    try expect(pilot.marks.book.visible.isEmpty,"hide local drawing")
    _=try await pilot.personalCommand("恢复标注")
    try expect(pilot.marks.book.visible.count==2,"restore all")
    d.activeBundle="another"
    pilot.recallPlate()
    try expect(pilot.lastPlate?.value=="free" && pilot.screenSummary.text != nil,"do not carry target to another app")
    pilot.typing=false // End the keyboard follow-up before simulating voice.
    let long=String(repeating:"测试内容，覆盖多个段落和超长回复。\n",count:34)
    var tiny=scene
    tiny.frame=CGRect(x:0,y:0,width:165,height:80)
    pilot.presentReply(long,step:.init(action:"done"),scene:tiny)
    pilot.finish(long,"在线")
    try expect(!pilot.showingReply && pilot.screenSummary.text==long,"long answer goes to the display, not HUD")
    pilot.clearResult()
    try expect(pilot.screenSummary.text==long && !pilot.expanded,"summary survives HUD timeout")
    pilot.recallPlate()
    try expect(pilot.screenSummary.text==long && !pilot.showingReply,"recall long summary from another window")
    _=try await pilot.personalCommand("关闭摘要")
    try expect(pilot.screenSummary.text==nil && !pilot.showingReply,"voice closes the summary")
    for frame in [CGRect(x:0,y:20,width:340,height:190),CGRect(x:-1440,y:0,width:1440,height:850)] {
        let panel=ScreenSummary.frame(for:long,in:frame)
        try expect(frame.contains(panel) && panel.height<=frame.height,"stay in target display")
    }
    pilot.presentReply("简短回复",step:.init(action:"answer"),scene:nil)
    try expect(pilot.screenSummary.text=="简短回复","free answers use the screen summary")
    pilot.reset()
    try expect(pilot.screenSummary.text==nil,"reset clears independent summary")
    d.reset()
    pilot.reset()
    try expect(pilot.lastPlate==nil && !pilot.floatingReply,"forget replies on reset")
    pilot.busy=true;pilot.activeCloud=true
    let lease=pilot.takeover
    pilot.toggleTaskPause()
    try expect(pilot.taskPaused && lease != pilot.takeover,"pause revokes stale actions")
    pilot.toggleTaskPause()
    try expect(!pilot.taskPaused && pilot.lastTouch<0,"resume reobserves immediately")
    pilot.busy=false;pilot.activeCloud=false
    let testWindow=CGRect(x:0,y:0,width:680,height:340)
    for point in [CGPoint(x:12,y:12),CGPoint(x:665,y:325),CGPoint(x:320,y:175)] {
        let card=PlateLayout.place(CGSize(width:195,height:50),near:point,inside:testWindow,avoid:[])
        try expect(testWindow.contains(card) && !card.contains(point),"caption avoids target at edges")
    }
    var marks=MarkSet()
    try marks.apply(.init(action:"box",text:"first",id:"a",x:10,y:20,x2:20,y2:50))
    try marks.apply(.init(action:"moveMark",id:"a",x:40,y:50))
    try marks.apply(.init(action:"edit",text:"new",id:"a",index:1))
    try expect(marks.items["a"]?.x2==50 && marks.items["a"]?.text=="new","move and edit")
    try marks.apply(.init(action:"erase",id:"all"));try expect(marks.hidden.contains("a"),"erase")
    try marks.apply(.init(action:"restore",id:"a"));try expect(marks.hidden.isEmpty,"restore")
    try marks.apply(.init(action:"restyle",id:"a",color:"abcdef",stay:"keep",style:"dashed"))
    try marks.apply(.init(action:"reply",text:"One\nTwo",id:"r",x:90,y:70))
    try marks.apply(.init(action:"edit",text:"Three",id:"r",index:2))
    try expect(marks.items["r"]?.text=="One\nThree" && marks.summary.contains("abcdef")==false,"edit only requested line")
    try marks.apply(.init(action:"line",id:"path",points:[[14,45],[45,75],[160,210]]))
    try marks.apply(.init(action:"label",text:"caption",id:"linked",x:100,y:10,linkedTo:"a"))
    try marks.apply(.init(action:"moveMark",id:"a",x:60,y:70))
    try expect(marks.items["linked"]?.x==120 && marks.items["linked"]?.y==30,"attached caption tracks translation")
    marks.shift(-15)
    try expect(marks.items["path"]?.points?.last==[160,195] && marks.items["r"]?.y==55,"follow scroll")
    marks.expire(tick()+90)
    try expect(marks.visible.count==1 && marks.visible.first?.style=="dashed","keep only persistent annotation")
    try marks.apply(.init(action:"restore",id:"all"))
    try expect(marks.visible.count==4 && marks.summary.contains("r reply visible"),"restore expired plates")
    let wav=SpeechUpload.wav(Data(repeating:1,count:4800))
    try expect(wav.count==4844 && wav.prefix(4)==Data("RIFF".utf8),"PCM packet")
    let req=try SpeechUpload.request(wav,key:"test",openAI:false)
    try expect(req.url?.host=="api.deepseek.com","DeepSeek audio only to DeepSeek")
    var usage=UsageBook.load(prefs)
    opts.priceIn=1;opts.priceOut=2;opts.dayCap=0.01
    usage.add(.init(input:10000,output:1000),opts,prefs)
    var reached=false
    do {try UsageBook.load(prefs).check(opts)} catch {reached=true}
    try expect(reached,"user budget reached")
    let example=Turn(user:"fixture",assistant:"ok")
    SavedExchange.add(example,opts,prefs)
    try expect(SavedExchange.read(prefs).isEmpty,"no automatic transcript archive")
    opts.remember=true;SavedExchange.add(example,opts,prefs)
    try expect(SavedExchange.read(prefs).count==1,"user opted in")
    opts.enabled=false;opts.remember=false;pilot.configure(opts)
    try expect(!pilot.online.enabled && SavedExchange.read(prefs).isEmpty && d.secretReads==0,"switch offline")
    try expect(Pilot.revision("不对，改成第二个") && !Pilot.revision("给他发消息说不对"),"barge-in intent")
    print("PASS online settings, streaming, region mapping, adaptive waits, replay, marks, audio, budgets")
}
@MainActor func checkLoopback(_ port:Int) async throws {
    let name="lightdive.loop."+UUID().uuidString
    let prefs=UserDefaults(suiteName:name)!
    defer {prefs.removePersistentDomain(forName:name)}
    let d=FakeDevice(),v=FakeVoice()
    var config=OnlineSettings()
    config.enabled=true
    for mode in [ModelRoute.compatible,.responses] {
        config.mode=mode
        try config.configure("http://127.0.0.1:\(port)","fake",newKey:"",write:{_,_ in})
        config.save(prefs)
        let pilot=Pilot(device:d,prefs:prefs,voice:v)
        func until(_ ready:()->Bool) async throws {
            let start=tick()
            while !ready() && tick()-start<7 {try await Task.sleep(for:.milliseconds(10))}
            try expect(ready(),"mock timed out "+pilot.status+" "+pilot.reply)
        }
        pilot.online.behavior.intent=true
        pilot.online.behavior.ahead=true
        var delivered=[String]()
        func say(_ text:String) {
            pilot.intent.receive(text,native:nil,pilot:pilot,engaged:false){delivered.append($0)}
        }
        pilot.intent.warm("background",pilot:pilot)
        say("background")
        say("look")
        try await until{pilot.intent.isPending || !delivered.isEmpty}
        try expect(delivered.isEmpty && d.events.isEmpty,"ambient speech never performs an action")
        say("here")
        try await until{!delivered.isEmpty}
        try expect(delivered==["look here"] && pilot.intent.take("look here")?.plan=="test only","join through classifier")
        say("slow")
        pilot.intent.reset()
        try await Task.sleep(for:.milliseconds(180))
        try expect(delivered==["look here"],"stale classifier cannot dispatch")
        pilot.online=config
        d.reset()
        pilot.draft="当前页面演练";pilot.submit()
        try await until{d.events.contains(.click) || !pilot.busy}
        try expect(pilot.busy && d.events==[.click],"early click before last token "+pilot.reply)
        try await until{!pilot.busy}
        try expect(!pilot.error && d.events==[.click,.type] && d.typed==["test"] && pilot.reply=="verified","multi-turn "+pilot.reply)
        d.reset()
        pilot.draft="当前页面标注演练";pilot.submit()
        try await until{!pilot.busy}
        try expect(pilot.reply=="here" && pilot.floatingReply && !pilot.showingReply && d.actions.isEmpty,"overlay only "+pilot.reply)
        try expect(pilot.marks.book.visible.map(\.action)==["circle","reply"] && pilot.marks.book.items["r"]?.x==230,"attached reply")
        d.reset()
        pilot.online.backupMode = .parallel
        pilot.draft="当前页面演练";pilot.submit()
        try await until{!pilot.busy}
        try expect(d.events==[.click,.type] && pilot.reply=="verified","parallel streams commit one sequence")
        d.reset()
        pilot.online.backupMode = .single
        pilot.draft="当前页面候选";pilot.submit()
        try await until{pilot.choices.count==2 || !pilot.busy}
        try expect(pilot.choices==["alpha","beta"],"model choices")
        pilot.chooseNumber(1)
        try await until{!pilot.busy}
        try expect(pilot.reply=="beta","numbered follow-up")
        d.reset()
        pilot.draft="当前页面重新定位";pilot.submit()
        try await until{d.shots>0}
        d.controlImage=try ScreenRegion.near(960,970).extract(ImageCodec.sample())
        try await until{!pilot.busy}
        try expect(pilot.reply=="relocated" && d.actions.isEmpty,"stale target reacquired before physical input")
        d.reset()
        pilot.draft="当前页面放大";pilot.submit()
        try await until{!pilot.busy}
        try expect(d.events==[.click] && d.actions[0].x==875 && d.actions[0].y==825 && pilot.reply=="refined","zoom and click")
        d.reset()
        pilot.draft="当前页面断流";pilot.submit()
        try await until{!pilot.busy}
        try expect(pilot.error && d.actions.isEmpty,"truncated action not executed")
        d.reset()
        pilot.draft="当前页面取消";pilot.submit()
        try await until{d.shots>0}
        try await Task.sleep(for:.milliseconds(80))
        var offline=config;offline.enabled=false
        pilot.configure(offline)
        try await Task.sleep(for:.milliseconds(500))
        try expect(!pilot.busy && d.actions.isEmpty && !OnlineSettings.load(prefs).enabled,"cancellation on switching offline")
    }
    print("PASS loopback model > desktop > observation > receipt for Chat and Responses")
}

@MainActor private func checkVideoAndVoice(opts:OnlineSettings,profile:Profile,prefs:UserDefaults) async throws {
    typealias Obj=[String:Any]
    var v=opts
    v.enabled=false;v.ear = .live;v.behavior.video=true;v.behavior.optionalSpeech=profile.id
    try expect(!v.sendsVideo && !v.judge,"offline excludes prior sharing flags")
    v.enabled=true
    try expect(v.sendsVideo && v.judge && v.speechConnection?.id != v.connection?.id,"separate speech and vision profiles")
    v.push=true
    try expect(!v.judge,"hold-to-talk bypass")
    v.save(prefs)
    try expect(OnlineSettings.load(prefs)==v,"persist live settings")
    prefs.removeObject(forKey:OnlineSettings.storage)
    let request=try LiveSignal.request("sample",key:"local",options:v.behavior,apps:["sample-app"])
    let body=try JSONSerialization.jsonObject(with:request.httpBody!) as! Obj
    let session=body["session"] as! Obj
    let wire=String(decoding:request.httpBody!,as:UTF8.self)
    try expect(request.httpMethod=="POST" && request.url?.host=="api.openai.com" && (body["transport"] as? [String:String])?["type"]=="webrtc","webrtc setup")
    try expect(session["store"] as? Bool==false && session["audio"]==nil && !wire.contains("sample-app"),"no PCM or app list unless selected")
    try expect(wire.contains("addressed") && wire.contains("actionable") && wire.contains("how"),"decision predicates")
    v.behavior.openApps=true
    let configured=try LiveWire.json(LiveSignal.session(v.behavior,apps:["sample-app"]))
    try expect(configured.contains("open_app") && configured.contains("sample-app"),"optional app prediction")
    let answer="v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 102\r\na=recvonly\r\na=rtpmap:102 H264/90000\r\n"
    try expect(LiveMedia.acceptsVideo(answer) && !LiveMedia.acceptsVideo(answer.replacingOccurrences(of:"9 UDP",with:"0 UDP")),"rejected track")
    try expect(!LiveMedia.acceptsVideo(answer.replacingOccurrences(of:"recvonly",with:"sendonly")),"wrong direction")
    let rows:[Obj]=[["name":"addressed","probability":0.8],["name":"actionable","probability":0.9],
              ["name":"how","choice":"think"],["name":"open_app","choice":"Sample","probabilities":[["value":"Sample","probability":0.91] as Obj]]]
    let event:Obj=["type":"decision.event","event":["decision":["answers":rows]]]
    let ready=VoiceVerdict.decision(event)
    try expect(ready?.think==true && ready?.app=="Sample" && ready?.confidence==0.91,"live planner decision")
    let low=VoiceVerdict(addressed:0.05,actionable:1)
    let partial=VoiceVerdict(addressed:1,actionable:0.25)
    try expect(low.evaluate(v.behavior,engaged:false,held:false) == .ambient,"ambient")
    try expect(partial.evaluate(v.behavior,engaged:false,held:false) == .unfinished,"incomplete")
    try expect(low.evaluate(v.behavior,engaged:true,held:false) == .ready && low.evaluate(v.behavior,engaged:false,held:true) == .ready,"follow-up")
    try expect(SpokenIntent.join("帮我打开","备忘录")=="帮我打开备忘录" && SpokenIntent.join("open","notes")=="open notes","continuation")
    try expect(SpokenIntent.join("打开","打开应用")=="打开应用" && SpokenIntent.join("找日历","不对，改成第二个")=="不对，改成第二个","overlap and revision")
    try expect(SpokenIntent.parse(#"{"addressed":1.1,"actionable":1,"think":true}"#)==nil,"ignore invalid probabilities")
    let voice=LiveSpeech(key:"",terms:"")
    voice.liveEvent(["type":"session.input_transcript.delta","delta":"test","end_ms":200])
    voice.liveEvent(event)
    var stale=event;stale["end_ms"]=100
    voice.liveEvent(["type":"session.input_transcript.delta","delta":" more","end_ms":250])
    voice.liveEvent(stale)
    try expect(voice.verdict==nil,"older verdict does not affect new text")
    voice.stop()
    var book=UsageBook.load(prefs)
    book.addLive(60,video:true,config:v,prefs:prefs)
    try expect(abs(book.today-v.behavior.videoPerMinute)<0.0001 && UsageBook.load(prefs).videoSeconds==60,"live meter")
    prefs.removeObject(forKey:"online.meter")
    v.behavior.extraScreens=true
    for kind in [Provider.responses,.chat] {
        let turn=ScreenTurn(request:"test",history:[],trail:[],scene:"",image:try ImageCodec.sample(),config:v)
        var fixture=Profile(kind);fixture.model="fixture"
        let packet=try turn.wire(fixture,key:"sample")
        let obj=try JSONSerialization.jsonObject(with:packet.httpBody!) as! Obj
        let records=obj[kind == .responses ? "input":"messages"] as! [Obj]
        try expect((records.last?["content"] as? [Obj])?.count==4,"extra views for both protocols")
    }
    try expect(Transport.proxy("http://localhost:0800") != nil && Transport.proxy("http://user@localhost:8000")==nil,"app-only proxy")
    print("PASS live decision, pending speech, video settings, profile isolation, accounting and extra screenshots")
}
