import AVFoundation
import AppKit
import Foundation

private var checks = 0
func expect(_ truth:Bool,_ label:String) throws {
    if !truth {throw Problem("FAILED · "+label)}
    checks+=1
}

@main struct LocalChecks {
    @MainActor static func main() async {
        do {
            let args=Array(CommandLine.arguments.dropFirst())
            if args.first=="--background-receiver" {BackgroundPractice.receive()}
            if args.first=="--loopback",args.count==2,let port=Int(args[1]) {try await checkLoopback(port);return}
            if args.first=="--voice-speed",args.count==4 {
                try await Replay.speed(focus:args[1],file:args[2],marks:args[3]);return
            }
            if args.first=="--voice-focus",args.count==3 {
                try checkVoiceFocus(models:URL(fileURLWithPath:args[1]),samples:URL(fileURLWithPath:args[2]))
                return
            }
            if args.first=="--replay-focused",args.count>=3 {
                try replayFocused(models:URL(fileURLWithPath:args[1]),files:Array(args.dropFirst(2)))
                return
            }
            if args.first=="--session" {try await checkSessionCore();print("PASS",checks);return}
            if args.first=="--vocabulary" {try await vocabularyChecks();print("PASS",checks);return}
            if args.first=="--automation" {try await automationChecks();print("PASS",checks);return}
            if args.first=="--background-practice" {try await BackgroundPractice.run();return}
            if args.first=="--icons" {try await symbolChecks(args.dropFirst().first);return}
            if args.first=="--chat-practice" {try ConversationPractice.run();return}
            if args.first=="--installed-vocabulary" {
                let device=MacDevice()
                let names=device.appNames()
                let handlers=device.browserNames()
                print("Registered browsers",handlers.count)
                for term in args.dropFirst() {
                    let start=tick()
                    let rows=AppAlias.candidates(term,names:names,browsers:handlers,lookup:device.bundleID(for:))
                    print(term,rows.map{$0.name},millis(start),"ms")
                }
                return
            }
            if args.first=="--apps" {
                for name in ["终端","终端机","Terminal","Terminal.app","/System/Applications/Utilities/Terminal.app","file:///System/Applications/Utilities/Terminal.app"] {
                    guard let u=Desktop.appURL(name),let id=Bundle(url:u)?.bundleIdentifier,id=="com.apple.Terminal" else {throw Problem("未能定位 "+name)}
                    print("PASS",name,id,u.path)
                }
                return
            }
            if args.first=="--goals" {try await goalChecks();return}
            if args.first=="--global" {try await globalChecks();return}
            if args.first=="--ocr" {try OCRCheck.main();try await OCRCheck.learnTitles();try await liveOCRChecks();return}
            if args.first=="--duplex-replay" {try await replayDuplex(Array(args.dropFirst()));return}
            if args.first=="--live" {try await liveChecks();print("PASS",checks);return}
            if args.first=="--speed" {try await speedTrial();return}
            if args.first=="--replay" {try await Replay.run(Array(args.dropFirst()));return}
            try quickChecks()
            try messageChecks()
            try hitChecks()
            try await chatReplay("",phrases:["打开微信","给第一个对话发消息","你好"])
            try await checkSessionCore()
            try await localChecks()
            try await liveChecks()
            try await transitions()
            try await globalChecks()
            try await intentChecks()
            try await goalChecks()
            try await automationChecks()
            try await vocabularyChecks()
            try await symbolChecks(nil)
            print("OK  \(checks) offline checks")
        } catch {print("FAIL",error.localizedDescription);exit(1)}
    }
}
@MainActor func localChecks() async throws {
    for answer in ["第二个","选第二项","第二个吧","二","2","第 2 个。","选第两个"] {
        try expect(SpokenChoice.index(answer)==1,answer)
    }
    try expect(SpokenChoice.index("告诉第二个人你好")==nil,"no partial answers")
}

@MainActor func transitions(_ spoken:String="第二个") async throws {
    let suite="app.lightcue.localtests."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer {prefs.removePersistentDomain(forName:suite)}
    prefs.set(false,forKey:"local")
    prefs.set("stale",forKey:"speechProfile")
    let dev=FakeDevice(),voice=FakeVoice()
    let pilot=Pilot(device:dev,prefs:prefs,voice:voice)
    defer {pilot.dismiss()}
    func until(_ reason:String,_ test:()->Bool) async throws {
        let start=tick()
        while !test() && tick()-start<3 {try await Task.sleep(for:.milliseconds(8))}
        try expect(test(),reason+" "+pilot.status+" "+pilot.reply)
    }
    func say(_ text:String) async throws {
        try await until("listen"){voice.end != nil}
        let prior=voice.starts
        voice.text?(text)
        voice.end?(nil)
        try await until("re-armed"){voice.starts>prior}
    }
    func done() async throws {try await until("done"){!pilot.busy}}
    func choosing() async throws {try await until("options"){pilot.choices.count==2}}
    dev.options=[.init(label:"完成",x:130,y:200),.init(label:"完成",x:810,y:760)]
    pilot.startListening()
    try await say("点击完成")
    try await choosing()
    try expect(dev.actions.isEmpty && pilot.listening,"no default click")
    try await say("第九个")
    try expect(pilot.choices.count==2 && dev.actions.isEmpty && pilot.waiting.isEmpty,"out of range stays pending")
    try await say(spoken)
    try await done()
    try expect(dev.events==[.click] && dev.actions.first?.x==810 && pilot.choices.isEmpty,"second control only")
    dev.reset()
    try await say("显示选项")
    try await choosing()
    dev.options[1] = .init(label:"修改",x:470,y:830)
    try await say("第二个")
    try await until("reloaded choices"){pilot.choices.last?.contains("修改")==true}
    try expect(dev.events.isEmpty,"no stale click")
    try await say("停止")
    try await done()
    try expect(dev.events.isEmpty && pilot.choices.isEmpty,"stop cancels selection")
    dev.dialog=true
    try await say("全选")
    try await choosing()
    try await say("第一个")
    try await done()
    try expect(dev.events==[.key,.click] && dev.actions.last?.x==130,"automatic modal choice")
    dev.dialog=false
    dev.names["样例甲"]="a.bundle"
    dev.names["样例乙"]="b.bundle"
    dev.reset()
    try await say("打开样例")
    try await choosing()
    let selected=pilot.choices[1]
    try await say(spoken)
    try await done()
    try expect(dev.launches==[selected],"ambiguous app")
    dev.names["微信"]=DirectMessage.weChatID
    dev.reset(DirectMessage.weChatID)
    try expect(WeChatAX.Hit(ids:["session_item_群","session_list"]).confirms("群",search:false),"valid list")
    for ids in [["chat_message_list"],["video","session_item_群","session_list"],["session_item_群"],["session_item_其他","session_list"],["chat_message_list","session_item_群","session_list"]] {
        try expect(!WeChatAX.Hit(ids:ids).confirms("群",search:false),"not a chat hit")
    }
    func setup() {
        dev.reset(DirectMessage.weChatID)
        dev.surface={flow,s in
            var ui=ChatSurface()
            ui.sidebar=CGRect(x:50,y:45,width:220,height:600)
            ui.atTop=true
            ui.rows=[.init(name:"小明",rect:CGRect(x:55,y:60,width:210,height:70))]
            ui.header="小明"
            ui.editor=(CGRect(x:300,y:520,width:650,height:155),flow.stage == .dispatch ? "你好":"",true)
            ui.sentText=flow.stage == .verify ? "你好" : nil
            return ui.observation(for:flow,in:s)
        }
    }
    setup()
    var proofs=0
    dev.proof={a,flow in
        proofs+=1
        throw UnconfirmedTarget()
    }
    try await say("给第一个对话发消息说你好")
    try await done()
    try expect(proofs==2 && dev.events.isEmpty && pilot.error,"video / missing target retries once with zero input")
    setup()
    dev.proof={action,flow in
        if flow.stage == .list {proofs+=1;if proofs==3 {throw UnconfirmedTarget()}}
        return flow.stage == .editor && action.action == .click
    }
    try await say("给第一个对话发消息说你好")
    try await done()
    try expect(proofs==4 && dev.events==[.click,.type,.key] && dev.typed==["你好"] && dev.actions.last?.value=="return","reacquire, direct focus and send once "+pilot.reply)
    try expect(!pilot.error && dev.shots==0 && dev.secretReads==0 && pilot.pending==nil,"offline only")
    setup()
    dev.proof={action,flow in flow.stage == .editor && action.action == .click}
    let regular=dev.surface
    dev.surface={flow,s in
        if flow.stage == .verify {return nil}
        return regular?(flow,s)
    }
    try await say("打开第一个对话，发消息说你好")
    try await done()
    try expect(dev.events==[.click,.type,.key] && pilot.reply.contains("不会重复发送"),"no repeated send without receipt "+pilot.reply)
    setup()
    dev.proof={action,flow in (flow.stage == .editor || flow.stage == .search) && action.action == .click}
    dev.surface={flow,s in
        var ui=ChatSurface()
        ui.search=(CGRect(x:60,y:15,width:170,height:30),flow.stage == .contact ? "小明":"")
        ui.searchResults=flow.stage == .contact
        ui.contacts=[.init(name:"小明",x:150,y:300,direct:true),.init(name:"小明",x:150,y:450,direct:true)]
        ui.header="小明"
        ui.editor=(CGRect(x:300,y:520,width:650,height:155),flow.stage == .dispatch ? "你好":"",true)
        ui.sentText=flow.stage == .verify ? "你好" : nil
        return ui.observation(for:flow,in:s)
    }
    try await say("给小明发消息说你好")
    try await choosing()
    try expect(dev.typed==["小明"],"only search before choice")
    try await say(spoken)
    try await done()
    try expect(dev.events==[.type,.click,.type,.key] && dev.typed==["小明","你好"] && dev.actions[1].y==450,"second contact only "+pilot.reply)
    try expect(!pilot.error && dev.shots==0 && dev.secretReads==0 && pilot.pending==nil,"no cloud")
    print("OK  spoken choice, out-of-range, changed controls, modal, launch, duplicate contacts, history, re-focus, no duplicate send")
}
