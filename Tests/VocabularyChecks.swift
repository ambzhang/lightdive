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
    let vocab=SpeechWords.make(personal:["微信"],aliases:[row],installed:["Microsoft Edge","WeChat"])
    try expect(!vocab.personal.contains("爱吉") && vocab.automatic.contains("微信"),"only target reinforced")
    try expect(table.graph(vocab)=="▁微 ▁信 :2.0/▁E d ge :2.0","priorities and duplicate tokens")
    try expect(AppAlias.application("爱吉",aliases:[row],lookup:{$0=="Edge" ? "other":nil})==nil,"stale bundle")
    let label=LocalOption(label:"历史记录",x:26,y:96)
    try expect(ScreenGoal.matches("之前打开过的网页",in:[label]).first?.label=="历史记录","known screen alias")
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
    for text in ["打开 Age 浏览器","打开 Edge 浏览器","打开 H 浏览器","帮我打开 Edge"] {
        try await run(text,p)
        try expect(d.launches==["Microsoft Edge"] && d.searches==0,"local browser "+text+" "+p.reply)
    }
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
    try expect(d.searches==1 && d.launches.isEmpty,"try Spotlight on miss")
    try await run("我说的是 Edge 浏览器",p)
    try expect(d.launches==["Microsoft Edge"] && p.appAliases.first?.heard=="纸鸢","correct previous app "+p.reply)
    if SpeechPack.location != nil {
        try expect(p.addHotword("微信") && p.addHotword(" 微信 ") && !p.addHotword("微信/Edge"),"personal word validation")
        try expect(p.personalWords==["微信"],"single saved entry")
    }
    let restored=Pilot(device:d,prefs:prefs,voice:FakeVoice())
    defer {restored.dismiss()}
    try expect(restored.pauseSeconds==2.2 && restored.personalWords==p.personalWords,"preferences restored")
    try await run("打开纸鸢",restored)
    try expect(d.activeBundle=="fixture.edge" && d.searches==1,"saved correction")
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
}
