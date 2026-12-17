import Foundation

@MainActor func vocabularyChecks() async throws {
    var pace=EndpointPacing()
    try expect(EndpointPacing.extraFrames("打开",seconds:1.5)==7,"default pause")
    for _ in 0..<7 {try expect(!pace.finish("打开",endpoint:true,seconds:1.5),"hold short pause")}
    try expect(!pace.finish("打开微信",endpoint:false,seconds:1.5),"resume speaking")
    for _ in 0..<7 {try expect(!pace.finish("打开微信",endpoint:true,seconds:1.5),"restart after continuation")}
    try expect(pace.finish("打开微信",endpoint:true,seconds:1.5),"one final")
    try expect(pace.finish("停止",endpoint:true,seconds:3),"stop uses earliest endpoint")
    try expect(EndpointPacing.extraFrames("打开",seconds:0.6)==1 && EndpointPacing.extraFrames("打开",seconds:3)==16,"pause range")
    try expect(EndpointPacing.extraFrames("打开",seconds:.nan)==7,"invalid pause")
    try expect(!pace.finish("打",endpoint:true,seconds:0.6) && !pace.finish("打",endpoint:true,seconds:0.6),"first syllable")
    try expect(!pace.finish("打开",endpoint:true,seconds:0.6) && pace.finish("打开",endpoint:true,seconds:0.6),"new text restarts even while endpoint is true")
    let table=HotwordTable(text:"▁微 0\n▁信 1\n▁E 2\nd 3\nge 4\n▁Edg 5\n")
    try expect(table.tokens("微信 Edge")=="▁微 ▁信 ▁E d ge","mixed tokens, including dead-end prefix")
    for invalid in ["微信/Edge","微信：20","微!","$","不存在"," ",String(repeating:"微",count:49)] {
        try expect(table.tokens(invalid)==nil,"invalid hotword")
    }
    let row=AppAlias(heard:"爱吉",name:"Edge",bundle:"fixture.edge")
    let vocab=SpeechWords.make(personal:["微信"],aliases:[row],installed:["Microsoft Edge","微信","Cedar Nimbus"])
    try expect(!vocab.personal.contains("爱吉") && vocab.automatic.contains("微信"),"only target reinforced")
    try expect(table.graph(vocab)=="▁微 ▁信 :2.0/▁E d ge :2.0","priorities and duplicate tokens")
    try expect(AppAlias.application("爱吉",aliases:[row],lookup:{$0=="Edge" ? "other":nil})==nil,"stale bundle")
    try expect(vocab.automatic.contains("Nimbus") && !vocab.personal.contains("Nimbus"),"derive product words")
    let neutral=SpeechWords.make(personal:[],aliases:[],installed:["Microsoft Edge","Cedar Nimbus"])
    try expect(neutral.personal.isEmpty && neutral.automatic.contains("Edge") && neutral.automatic.contains("Nimbus"),"same treatment for every app")
    try expect(SpeechWords.make(personal:[],aliases:[],installed:[]).automatic.isEmpty,"no preloaded vocabulary")
    let grammar=HotwordTable(text:"▁打 1\n▁开 2\n▁A 3\n▁B 4\nb 5")
    let same=SpeechWords.make(personal:[],aliases:[],installed:["Studio Ab","Studio Bb","Ab","Bb"])
    let graph=grammar.graph(same)
    try expect(graph.contains("▁打 ▁开 ▁A b :1.9") && graph.contains("▁打 ▁开 ▁B b :1.9"),"uniform launch grammar")
    let a=LocalOption(label:"研发工单",x:26,y:96)
    let b=LocalOption(label:"采购工单",x:126,y:96)
    let moved=LocalOption(label:b.label,x:280,y:140)
    let labels=ScreenGoal.matches("工单",in:[a,b])
    try expect(labels.count==2,"dynamic page candidates")
    var selectedPages=DestinationChoices()
    selectedPages.remember("工单",bundle:"one",choices:labels,label:b.label)
    try expect(selectedPages.preferred("工单",bundle:"one",in:[moved,a])==[moved],"reuse live label at new position")
    try expect(selectedPages.preferred("工单",bundle:"two",in:labels)==labels,"page choice scoped to app")
    try expect(selectedPages.preferred("工单",bundle:"one",in:[b,moved]).count==2,"duplicate titles never map to a location")
    let generated="Demo"+UUID().uuidString.prefix(6)
    let apps=["Studio "+generated,"Studio Blue"]
    let unknown=AppAlias.candidates(String(generated),names:apps,lookup:{$0})
    try expect(unknown.map{$0.name}==[apps[0]],"unseen app name")
    for (heard,actual) in [("fone","Phone"),("rite","Rite"),("cile","Sile"),("青舟","轻舟")] {
        let matches=AppAlias.candidates(heard,names:["Studio "+actual,"Paper Sail"],lookup:{$0})
        try expect(matches.first?.name=="Studio "+actual,"generic matching "+heard)
    }
    let similar=AppAlias.candidates("fone",names:["Headfone","Wave Phone","Fonebook"],lookup:{$0})
    try expect(similar.map{$0.name}==["Wave Phone"],"whole-word sound outranks a substring")
    try expect(AppAlias.candidates("Age 浏览器",names:["Studio Age","Microsoft Edge"],lookup:{$0}).map{$0.name}==["Studio Age"],"literal product beats phonetic collision")
    try expect(AppAlias.candidates("H 浏览器",names:["Microsoft Edge"],lookup:{$0}).isEmpty,"no fixed single-letter alias")
    try expect(AppAlias.candidates("Tool 42",names:["Tool 43"],lookup:{$0}).isEmpty,"version identity")
    let suite="app.lightcue.vocabulary."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer {prefs.removePersistentDomain(forName:suite)}
    let d=FakeDevice()
    d.names["microsoft edge"]="fixture.edge"
    d.names["firefox"]="fixture.firefox"
    let p=Pilot(device:d,prefs:prefs,voice:FakeVoice())
    defer {p.dismiss()}
    func run(_ text:String,_ pilot:Pilot,choose:Int?=nil) async throws {
        d.reset()
        pilot.draft=text
        pilot.submit()
        let begin=tick()
        while pilot.busy && tick()-begin<4 {
            if let choose,!pilot.choices.isEmpty {pilot.chooseNumber(choose)}
            try await Task.sleep(for:.milliseconds(10))
        }
        try expect(!pilot.busy,"completed "+text+" "+pilot.status)
    }
    try expect(p.pauseSeconds==1.5,"default preference")
    p.pauseSeconds=2.2
    d.webHandlers=["microsoft edge","firefox"]
    for text in ["打开 Age 浏览器","打开 Edge 浏览器","帮我打开 Edge"] {
        try await run(text,p)
        try expect(d.launches==["microsoft edge"] && d.searches==0,"local browser "+text+" "+p.reply)
    }
    try await run("打开 H 浏览器",p,choose:0)
    try expect(d.activeBundle=="fixture.firefox" && p.appAliases.count==1,"unknown hearing uses registered handlers")
    try await run("打开 H 浏览器",p)
    try expect(d.activeBundle=="fixture.firefox","recalled user choice for short name")
    if let alias=p.appAliases.first {p.removeAlias(alias)}
    d.names["orbit phonex"]="fixture.generic"
    try await run("打开 fonex 应用",p)
    try expect(d.activeBundle=="fixture.generic" && p.appAliases.isEmpty,"novel spelling without guessing a preference")
    try await run("用 fonex 输入「Age 浏览器」",p)
    try expect(d.activeBundle=="fixture.generic" && d.typed==["Age 浏览器"],"fuzzy app only, literal payload")
    let product="Studio "+UUID().uuidString.prefix(6).lowercased()
    d.names[product.lowercased()]="fixture.dynamic"
    try await run("打开云笺",p)
    try await run("不对，我说的是 "+product,p)
    try expect(d.activeBundle=="fixture.dynamic","unknown target learned by correction")
    let restoredName=Pilot(device:d,prefs:prefs,voice:FakeVoice())
    try await run("启动云间应用",restoredName)
    try expect(d.activeBundle=="fixture.dynamic","new phonetic form after restart")
    restoredName.dismiss()
    if let learned=p.appAliases.first {p.removeAlias(learned)}
    let initialLookups=d.searches
    try await run("打开， 备忘录",p)
    try expect(d.launches==["备忘录"],"pause after verb "+p.reply)
    try await run("打开日历， 向下滚动",p)
    try expect(d.events==[.open,.scroll],"follow-up after pause "+p.reply)
    try expect(Local.namedControl("点击， 加号")?.1=="加号","pause before button")
    let message=DirectMessage.parse("给小明发消息， 说你好")
    try expect(message?.recipient=="小明" && message?.body=="你好","punctuation before body")
    try await run("输入「Age 浏览器」",p)
    try expect(d.typed==["Age 浏览器"],"literal dictation")
    try await run("打开纸鸢",p)
    try expect(d.searches==initialLookups+1 && d.launches.isEmpty,"try Spotlight on miss")
    try await run("我说的是 Edge 浏览器",p)
    try expect(d.launches==["microsoft edge"] && p.appAliases.first?.heard=="纸鸢","correct previous app "+p.reply)
    if SpeechPack.location != nil {
        try expect(p.addHotword("微信") && p.addHotword(" 微信 ") && !p.addHotword("微信/Edge"),"personal word validation")
        try expect(p.personalWords==["微信"],"single saved entry")
    }
    let restored=Pilot(device:d,prefs:prefs,voice:FakeVoice())
    defer {restored.dismiss()}
    try expect(restored.pauseSeconds==2.2 && restored.personalWords==p.personalWords,"preferences restored")
    try await run("打开纸鸢",restored)
    try expect(d.activeBundle=="fixture.edge" && d.searches==initialLookups+1,"saved correction")
    d.reset()
    let changed=await restored.setAlias("纸鸢",to:"Firefox")
    try expect(changed && d.launches.isEmpty,"edit without launch")
    try await run("打开纸鸢",restored)
    try expect(d.activeBundle=="fixture.firefox","edited target")
    if let alias=restored.appAliases.first {restored.removeAlias(alias)}
    restored.removeHotword("微信")
    try expect(AppAlias.read(prefs).isEmpty && prefs.stringArray(forKey:SpeechWords.storage)==[],"forget preferences")
    d.indexedApps=["样例甲":"fixture.a","样例乙":"fixture.b"]
    try await run("打开样例",restored,choose:1)
    try expect(d.launches.count==1 && restored.appAliases.first?.name==d.launches.first,"learn a selected Spotlight candidate")
    let selected=d.activeBundle,lookups=d.searches
    try await run("打开样例",restored)
    try expect(d.activeBundle==selected && d.searches==lookups,"reuse numbered selection")
    try await run("打开样例应用",restored)
    try expect(d.activeBundle==selected && d.searches==lookups,"transfer across category suffix")
    let learned=await restored.setAlias("青舟",to:"Firefox")
    try expect(learned,"user mapping")
    try await run("打开轻舟",restored)
    try expect(d.activeBundle=="fixture.firefox","use a learned sound in a new spelling")
    d.options=[a,b]
    try await run("带我去工单页面",restored,choose:1)
    try expect(d.actions.first?.x==b.x,"select current screen label")
    d.options=[moved,a]
    try await run("带我去工单页面",restored)
    try expect(d.actions.first?.x==moved.x,"learn choice and use fresh coordinates")
}
