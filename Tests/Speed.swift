import Foundation
import AppKit

@MainActor func speedTrial() async throws {
    let suite="app.lightcue.timing."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    #if TRANSPORT_FIXTURES
    prefs.set(16,forKey:"limit") // Legacy mock response budget; not used by the offline build.
    #endif
    defer {prefs.removePersistentDomain(forName:suite)}
    let dev=FakeDevice()
    dev.names["微信"]=DirectMessage.weChatID
    let pilot=Pilot(device:dev,prefs:prefs,voice:FakeVoice())
    func run(_ command:String,_ active:String?,_ expected:[Kind]) async throws {
        var durations=[Int]()
        for _ in 0..<5 {
            pilot.reset();dev.reset(active)
            dev.surface={flow,scene in
                var ui=ChatSurface()
                ui.sidebar=CGRect(x:55,y:66,width:245,height:620)
                ui.atTop=true
                ui.rows=[.init(name:"模拟置顶群",rect:CGRect(x:56,y:70,width:240,height:70))]
                ui.header="模拟置顶群（8）"
                ui.editor=(CGRect(x:310,y:550,width:660,height:120),flow.stage == .dispatch ? "你好" : "",true)
                ui.send=CGRect(x:900,y:630,width:74,height:34)
                if flow.stage == .verify {
                    return .init(group:true,state:"verify",empty:true,header:"模拟置顶群",outgoing:dev.typed.last,sent:true)
                }
                return ui.observation(for:flow,in:scene)
            }
            let start=tick()
            pilot.draft=command;pilot.submit()
            while pilot.busy && tick()-start<8 {try await Task.sleep(for:.milliseconds(1))}
            durations.append(millis(start))
            try expect(!pilot.error && pilot.pending==nil && dev.events==expected && dev.shots==0 && dev.secretReads==0,command+" "+pilot.reply)
            if expected.isEmpty {try expect(pilot.reply.contains("要发什么"),"missing prompt")}
        }
        print(command,"median",durations.sorted()[2],"ms",durations)
    }
    #if TRANSPORT_FIXTURES
    var gate=SpeechGate()
    let part=Data(count:960)
    for i in 0..<30 {_=gate.consume(part,power:0.8,now:1+Double(i)*0.02)}
    for i in 1...100 {
        if gate.consume(part,power:0.0,now:1.6+Double(i)*0.02).contains(LiveWire.commit) {
            print("GPT local gate · unclassified utterance, ms",i*20);break
        }
    }
    #endif
    try await run("给第一个对话发消息",DirectMessage.weChatID,[])
    try await run("向下滚动","unit",[.scroll])
    try await run("打开微信",nil,[.open])
    try await run("查找“本机测试”","unit",[.key,.type])
    try await run("给第一个对话发消息说你好",DirectMessage.weChatID,[.click,.click,.type,.click])
}
