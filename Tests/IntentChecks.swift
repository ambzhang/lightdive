import AppKit

@MainActor func intentChecks(_ recordings:[String]=[]) async throws {
    var key=EscapePair()
    try expect(!key.press(escape:true,at:1),"single escape")
    try expect(!key.press(escape:true,repeating:true,at:1.1),"held escape")
    try expect(!key.press(escape:true,at:2),"slow escape")
    try expect(key.press(escape:true,at:2.29),"double escape")
    _=key.press(escape:true,at:3)
    _=key.press(escape:false,at:3.1)
    try expect(!key.press(escape:true,at:3.2),"unrelated key breaks pair")
    try expect(SpokenMatch("产品研发群").score("【产品】研发群🚀")==1,"punctuation and emoji")
    try expect(SpokenMatch("研发产品部").score("研发产品组")==0.8,"threshold inclusive")
    try expect(SpokenMatch("研发产品部").score("研发技术组")<0.8,"below threshold")
    try expect(SpokenMatch("跑十公里").score("🏃跑10公里🏃")==1,"numerals")
    try expect(SpokenMatch("第一研发团队").score("第二研发团队")==0,"numeric identity")
    try expect(SpokenMatch("陈鑫").score("陈熙",phonetic:true)>=0.8,"similar pronunciation")
    try expect(SpokenMatch("陈鑫").score("王五",phonetic:true)<0.8,"different pronunciation")
    try expect(Intent.tasks("先打开文本编辑然后全选然后复制")==["打开文本编辑","全选","复制"],"local plan")
    try expect(Intent.tasks("给第一个对话发消息说你好然后打开微信").count==1,"payload not interpreted")
    try expect(LocalPlanner.ground("发|张三|明天见",in:"给王五捎句话明天见")==nil,"no invented name")
    try expect(LocalPlanner.ground("发|小王|这句话",in:"这句话要怎么发给小王")==nil,"no sending a question")
    let suite="app.lightcue.intent."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer {prefs.removePersistentDomain(forName:suite)}
    let dev=FakeDevice(),voice=FakeVoice(),wx=DirectMessage.weChatID
    dev.names["微信"]=wx
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    let journal=OperationLog(directory:temp)
    defer {journal.flush();try? FileManager.default.removeItem(at:temp)}
    let p=Pilot(device:dev,prefs:prefs,voice:voice,journal:journal)
    defer {p.dismiss()}
    func wait(_ label:String,_ check:()->Bool) async throws {
        let start=tick()
        while !check() && tick()-start<4 {try await Task.sleep(for:.milliseconds(10))}
        try expect(check(),label+" "+p.status+" "+p.reply+" "+String(describing:p.choices))
    }
    func say(_ text:String) async throws {
        try await wait("armed"){voice.end != nil}
        let before=voice.starts
        voice.text?(text);voice.end?(nil)
        try await wait("heard"){voice.starts>before}
    }
    func reset(_ body:String,people:[String]=["置顶会话","乙"],active:String?=nil) {
        p.reset();dev.reset(active ?? wx)
        dev.people=people.enumerated().map{index,name in .init(name:name,rect:CGRect(x:60,y:70+index*80,width:220,height:70))}
        dev.proof={a,flow in a.action == .click && flow.stage == .editor}
        dev.surface={flow,scene in
            var ui=ChatSurface()
            ui.sidebar=CGRect(x:55,y:50,width:245,height:640)
            ui.atTop=true;ui.rows=dev.people
            ui.header=flow.selected?.name ?? people[0]
            ui.editor=(CGRect(x:310,y:550,width:660,height:120),flow.stage == .dispatch ? body:"",true)
            ui.sentText=flow.stage == .verify ? dev.typed.last:nil
            return ui.observation(for:flow,in:scene)
        }
        p.startListening()
    }
    func completed(_ body:String,row:Int=0) async throws {
        try await wait("complete"){!p.busy}
        try expect(!p.error && p.pending==nil && dev.typed==[body] && dev.events==[.click,.type,.key] && dev.actions.last?.value=="return","one simulated send "+p.reply+" "+String(describing:dev.typed))
        let target=dev.actions[0].point(try dev.scene().frame)
        try expect(abs(target.y-dev.people[row].rect.midY)<1,"correct row")
    }
    reset("我是ai")
    try await say("给第一个对话发消息说我是ai")
    try await completed("我是ai")
    print("PASS exact utterance → first conversation → 我是ai → one simulated send, zero searches")
    let inputs=recordings.isEmpty ? ["给第一个对话发消息说我是阿姨","给第一个对话发消息说我是爱","帮我给第一个对话发个消息， 说我是爱","打开微信给第一个对话发消息说我是阿姨","给第一个对话发消息说我是 I"] : recordings
    for sample in inputs {
        reset("我是 AI")
        try await say(sample)
        try await wait("AI or homophone: "+sample){p.choices.count==2}
        try expect(p.choices.first=="我是 AI" && dev.events.isEmpty,"choose body before any operation")
        try await say("第一个")
        try await completed("我是 AI")
    }
    reset("我是阿姨")
    try await say("给第一个对话发消息说我是阿姨")
    try await wait("alternate"){p.choices.count==2}
    try await say("第二个")
    try await completed("我是阿姨")
    reset("我是 AI")
    try await say("给第一个对话")
    try await wait("recipient"){!p.busy}
    try await say("发消息")
    try await wait("ask"){!p.busy && p.reply.contains("要发什么")}
    try await say("我是 AI")
    try await completed("我是 AI")
    reset("你好！😊",people:["陈鑫","陈熙","张三"])
    try await say("给陈鑫发消息说你好！😊")
    try await wait("existing names"){p.choices.count==2}
    if SpeechPack.location != nil {
        try expect(p.contactWords.names.prefix(3).elementsEqual(dev.people.map(\.name)),"learn all visible contacts before a selection")
    }
    try expect(p.choices[0].contains("陈鑫") && p.choices[1].contains("陈熙") && dev.events.isEmpty,"existing candidates")
    try await say("第二个")
    try await completed("你好！😊",row:1)
    // The file helper used to skip the window scan altogether.
    reset("窗口测试",people:["其他会话",DirectMessage.fileHelper])
    try await say("打开微信，给文件传输助手发消息说「窗口测试」")
    try await completed("窗口测试",row:1)
    reset("本机练习",people:["研发产品组"])
    try await say("给研发产品部发消息说本机练习")
    try await completed("本机练习")
    reset("窗口测试",people:["当前会话"])
    dev.people=[.init(name:DirectMessage.fileHelper,rect:.zero,currentThread:true)]
    try await say("给文件传输助手发消息说窗口测试")
    try await wait("already in target"){!p.busy}
    try expect(!p.error && dev.typed==["窗口测试"] && dev.events==[.type,.key],"current thread needs neither search nor sidebar click")
    reset("候选测试",people:["研发产品组","研发产品室"])
    try await say("给研发产品部发消息说候选测试")
    try await wait("two threshold candidates"){p.choices.count==2}
    try expect(dev.events.isEmpty,"no search for multiple matching rows")
    try await say("第二个")
    try await completed("候选测试",row:1)
    for candidates in [["研发技术部"],[String]()] {
        reset("本机练习",people:candidates)
        let base=dev.surface
        dev.surface={flow,s in
            if flow.stage == .search {return .init(state:"search",x:132,y:48,empty:true)}
            if flow.stage == .contact {
                var obs=Delivery.Observation(rows:[.init(name:"研发产品部",x:123,y:208,direct:true,group:false)],state:"contact")
                obs.localRows=true
                return obs
            }
            return base?(flow,s)
        }
        try await say("给研发产品部发消息说本机练习")
        try await wait("search after low confidence"){!p.busy}
        try expect(!p.error && dev.typed==["研发产品部","本机练习"] && dev.actions.last?.value=="return","below threshold or absent starts search")
    }
    print("PASS file helper, existing thread, 80 percent, multiple options, below threshold and empty window")
    // A candidate number after an ASR homophone is not a list position.
    // The test uses generated rows in an isolated window.
    for path in ["moved","vision","gone","proof","ocr","wrong","noReceipt"] {
        reset("本机测试",people:["其他人","林熙","林希"],active:"fixture.ding")
        let initial=dev.surface
        var proofs=0
        dev.proof={a,flow in
            if flow.stage == .list {
                proofs+=1
                if path=="proof" || (path=="vision" && !flow.preferVisual) {throw UnconfirmedTarget()}
            }
            return a.action == .click && [.editor,.search].contains(flow.stage)
        }
        dev.surface={flow,s in
            if flow.stage == .search {
                return .init(state:"search",x:130,y:45,empty:true)
            }
            if flow.stage == .contact {
                var items=[Delivery.Candidate(name:"林曦",x:138,y:127,direct:true,group:false)]
                if path != "wrong" {items.append(.init(name:"林熙",x:136,y:302,direct:true,group:false))}
                var result=Delivery.Observation(rows:items,state:"contact")
                result.localRows=true
                return result
            }
            if flow.stage == .verify && path=="noReceipt" {return nil}
            var obs=initial?(flow,s)
            if path=="ocr" {obs?.visual=true}
            return obs
        }
        try await say("给林曦发消息说本机测试")
        try await wait("DingTalk homophones "+path){p.choices.count==2}
        try expect(p.choices[0].contains("林熙") && p.choices[0].contains("第2行") && dev.typed.isEmpty,"candidate index and list index are independent")
        if path=="gone" || path=="wrong" {dev.people.remove(at:1)}
        if path=="moved" {dev.people[1] = .init(name:"林熙",rect:CGRect(x:60,y:420,width:220,height:70))}
        try await say("第一个")
        try await wait("selected recipient "+path){!p.busy}
        let sends=dev.actions.filter{$0.value=="return"}.count
        if path=="wrong" {
            try expect(p.error && dev.typed==["林熙"] && sends==0 && dev.events==[.type],"cannot revert to original homophone")
        } else if path=="noReceipt" {
            try expect(p.error && dev.typed==["本机测试"] && sends==1 && p.reply.contains("不会重复发送"),"no recovery after dispatch")
        } else if ["gone","proof"].contains(path) {
            try expect(!p.error && dev.typed==["林熙","本机测试"] && sends==1 && dev.actions.first(where:{$0.action == .click})?.y==302,"reacquire the chosen spelling once "+path+" "+p.reply)
        } else {
            try await completed("本机测试",row:1)
            try expect(proofs==(path=="vision" ? 2:1),"native then visual reacquisition")
        }
        try expect(p.history.first?.route.contains("候选第1项")==true && p.history.first?.route.contains("林")==false,"choice history does not contain names")
    }
    print("PASS DingTalk picker · first candidate on another row, homophones, move, recheck, exact search and no re-send")
    journal.flush()
    let log=temp.appendingPathComponent("operations.jsonl")
    let raw=try String(contentsOf:log,encoding:.utf8)
    let decoder=JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let entries=try raw.split(separator:"\n").map{try decoder.decode(OperationLog.Entry.self,from:Data($0.utf8))}
    let scans=entries.filter{$0.event == .lookup && $0.fields["method"]=="window"}
    try expect(scans.contains{$0.fields["next"]=="visible" && $0.fields["bestPercent"]=="80"} &&
               scans.contains{$0.fields["next"]=="search" && $0.fields["bestPercent"]=="60"},"threshold and search decision logged")
    guard let failure=entries.last(where:{$0.event == .failed}) else {throw Problem("missing failure")}
    let attempt=entries.filter{$0.task==failure.task}
    try expect(attempt.contains{$0.event == .start && $0.fields["source"]=="voice"} &&
               attempt.contains{$0.event == .selected && $0.fields["number"]=="1" && $0.fields["row"]=="2" && $0.fields["match"]=="phonetic"},
               "choice and list position recorded on same command")
    try expect(failure.fields["dispatched"]=="true" && failure.fields["site"]?.contains(".swift#")==true &&
               attempt.contains{$0.event == .miss && $0.fields["stage"]=="verify"} &&
               attempt.filter{$0.event == .applied && $0.fields["stage"]=="dispatch"}.count==1,"unconfirmed receipt has location and no replay")
    try expect(entries.contains{$0.event == .lookup && $0.fields["method"]=="exactSelected"} &&
               entries.contains{$0.event == .receipt},"fallback and receipt logged")
    try expect(!["林曦","林熙","本机测试","我是阿姨","给第一个对话","你好","陈鑫","陈熙"].contains(where:{raw.contains($0)}),"no raw messages, names, candidate labels or dictation")
    let mode=try FileManager.default.attributesOfItem(atPath:log.path)[.posixPermissions] as? NSNumber
    try expect(mode?.intValue==0o600,"private log")
    let prior=OperationLog(directory:temp).recent()
    try expect(prior.map{$0.route}==p.history.map{$0.route} && prior.map{$0.total}==p.history.map{$0.total},"reload after restart")
    let tiny=temp.appendingPathComponent("rotation")
    let small=OperationLog(directory:tiny,limit:900)
    for i in 0..<75 {small.write(UUID(),.summary,["route":"本机","ms":String(i)])}
    small.flush()
    let last=OperationLog(directory:tiny).recent()
    let count=try FileManager.default.contentsOfDirectory(atPath:tiny.path).count
    try expect(count==2 && last.count>1 && last.first?.total==74 && last.last!.total>0,"bounded rotation retains new entries")
    let file=tiny.appendingPathComponent("operations.jsonl")
    let tail=try FileHandle(forWritingTo:file)
    try tail.seekToEnd();try tail.write(contentsOf:Data("{".utf8));try tail.close()
    try expect(small.recent().first?.total==74,"incomplete last line does not hide prior events")
    print("PASS private operation journal, failure, retry, receipt, restart, rotation and partial line")

    reset("你好",people:["【陈】鑫🚀"])
    try await say("给陈鑫发消息说你好")
    try await completed("你好")
    reset("确认！",people:["【研发】产品组⚡️"])
    try await say("给研发产品部发消息说确认！")
    try await completed("确认！")
    reset("好的",people:["研发产品组","研发产品局","别的团队"])
    try await say("给研发产品部发消息说好的")
    try await wait("80% candidates"){p.choices.count==2}
    try await say("第二个")
    try await completed("好的",row:1)
    reset("我是ai",active:"fixture.notes")
    try await say("用微信给第一个对话发消息说我是ai")
    try await wait("automatic switch"){!p.busy}
    try expect(dev.launches==["微信"] && dev.events==[.open,.click,.type,.key] && dev.typed==["我是ai"],"first conversation from another app "+p.reply)
    reset("unused",active:"fixture.notes")
    try await say("先全选然后复制")
    try await wait("multi step"){!p.busy}
    try expect(dev.actions.compactMap{$0.value}==["cmd+a","cmd+c"],"two step command")
    p.pauseDictation()
    try expect(!p.micLive && !p.listening && voice.end==nil,"mic stopped")
    p.startListening()
    try await wait("restart"){p.listening && voice.end != nil}
    print("PASS multi-turn, AI options, homophones, punctuation, 80% matching, double Esc, restart")
    if LocalPlanner.file != nil {
        let request="替我跟左侧第一位捎句话明天见"
        let result=try await LocalPlanner.shared.interpret(request)
        try expect(result=="给左侧第一位发消息说明天见","Qwen real output "+(result ?? "nil"))
        print("PASS Qwen local interpretation",result ?? "")
    }
}
