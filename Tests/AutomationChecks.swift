import AppKit

private func dotFixture(x:Int) throws ->Data {
    let ctx=CGContext(data:nil,width:320,height:180,bitsPerComponent:8,bytesPerRow:0,
                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(gray:0.15,alpha:1)
    ctx.fill(CGRect(x:0,y:0,width:320,height:180))
    ctx.setFillColor(red:0.98,green:0.1,blue:0.05,alpha:1)
    ctx.fillEllipse(in:CGRect(x:x-10,y:115,width:20,height:20))
    ctx.fill(CGRect(x:200,y:60,width:68,height:6))
    return try ImageCodec.jpeg(ctx.makeImage()!,quality:0.9)
}

@MainActor func automationChecks() async throws {
    try expect(CommandsEN.normalize("click Save in Notes in the background")=="后台在Notes里点击Save","English background")
    try expect(CommandsEN.normalize("open TextEdit")=="打开TextEdit","English launch")
    try expect(CommandsEN.normalize("Type Click Save.")=="输入：Click Save.","English literal")
    try expect(CommandsEN.normalize("hold left arrow for 2 seconds")=="按住left2秒","English hold")
    try expect(SpokenChoice.index("option two")==1 && SpokenChoice.index("second")==1,"English choice")
    let suite="app.lightcue.automation."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    let d=FakeDevice(),voice=FakeVoice()
    let p=Pilot(device:d,prefs:prefs,voice:voice)
    defer {p.dismiss();prefs.removePersistentDomain(forName:suite)}
    func wait(_ test:()->Bool) async throws {
        let end=tick()+4
        while !test(),tick()<end {try await Task.sleep(for:.milliseconds(10))}
        try expect(test(),"timeout "+p.reply+" "+p.status)
    }
    func say(_ command:String,choices:Int=0,fail:Bool=false) async throws {
        p.draft=command;p.submit()
        if choices>0 {try await wait{p.choices.count==choices};return}
        try await wait{!p.busy}
        try expect(p.error==fail,command+" "+p.reply)
    }
    var target=Scene(frame:CGRect(x:-400,y:100,width:360,height:240),pid:22,name:"示例窗口",
                     bundle:"fixture.notes",id:31,background:true)
    d.backgroundWindows=[target]
    d.screen=false
    d.onControls={name in [.init(label:name,x:100,y:200)]}
    for input in ["在后台点击备忘录的保存","后台在备忘录里点击保存","在备忘录里后台点击保存","在备忘录中点击保存",
                  "点击备忘录的保存","后台让备忘录向下滚动"] {
        let r=WindowRequest.parse(input,lookup:d.bundleID(for:))
        try expect(r?.bundle==target.bundle && (r?.phrase=="点击保存" || r?.phrase=="向下滚动"),"parse "+input)
        try await say(input)
        try expect(d.activeBundle=="unit" && d.launches.isEmpty && d.deliveredTo.last==31,"focus "+input)
    }
    try expect(d.events==[.click,.click,.click,.click,.click,.scroll],"pointer route")
    for line in ["输入「后台点击备忘录的保存」","打开备忘录然后点击保存","给陈明发消息说后台点击备忘录的保存","在备忘录里输入你好"] {
        try expect(WindowRequest.parse(line,lookup:d.bundleID(for:))==nil,"preserve payload "+line)
    }
    d.postMethod="pid"
    try await say("后台在备忘录里双击下一页然后点击收藏")
    try expect(d.events.suffix(2)==[.doubleClick,.click] && p.reply.contains("未核实"),"scoped chain, uncertain result not replayed")
    d.names["notes"]="fixture.notes"
    try await say("click Save in Notes in the background")
    try expect(d.actions.last?.text=="Save" && d.deliveredTo.last==31,"English command routing")
    let count=d.events.count
    target.id=32
    d.backgroundWindows.append(target)
    try await say("后台右击备忘录的更多",choices:2)
    d.backgroundWindows.reverse()
    p.chooseNumber(1)
    try await wait{!p.busy}
    try expect(d.deliveredTo.last==32 && d.events.last == .rightClick,"reordering never retargets")
    try await say("后台点击备忘录的更多",choices:2)
    d.backgroundWindows.removeFirst();p.chooseNumber(0)
    try await wait{!p.busy}
    try expect(p.error && d.events.count==count+1,"closed target not substituted")
    d.backgroundWindows=[]
    try await say("后台点击备忘录的更多",fail:true)
    try expect(d.launches.isEmpty && d.events.count==count+1,"no foreground on missing explicit background")
    let data=try dotFixture(x:80),next=try dotFixture(x:108)
    let first=PixelFrame(data,edge:320)!,second=PixelFrame(next,edge:320)!
    try expect(!first.changed(from:first) && second.changed(from:first),"frame feedback")
    let hits=first.circles(.red)
    try expect(hits.count==1 && abs(hits[0].x-250)<10 && abs(hits[0].y-306)<12 && first.circles(.blue).isEmpty,"colour and geometry")
    var track=TrackPoint(last:hits[0])
    let nextHit=track.advance(second.circles(.red))
    try expect(nextHit != nil && track.dx>70,"movement")
    let ahead=LocalOption(label:"红球",x:425,y:310)
    try expect(track.advance([hits[0],ahead])==ahead,"follow velocity")
    d.screen=true;d.controlImage=data;d.backgroundWindows=[target]
    d.onAction={_ in d.controlImage=next}
    try await say("在后台点击备忘录的加号")
    try expect(p.reply.contains("界面已变化"),"verify feedback "+p.reply)
    d.onControls=nil;d.onAction=nil
    try await say("跟踪红色小球0.15秒")
    try expect(p.reply.contains("帧"),"track on current scene")
    try await say("点击红球")
    try expect(abs((d.actions.last?.x ?? 0)-337)<10,"click coloured control")
    d.screen=false
    var probes=0
    d.onControls={name in
        if name=="就绪" {probes+=1;if probes<3 {return []}}
        return [.init(label:name,x:name=="继续" ? 321:455,y:280)]
    }
    try await say("如果出现就绪就点击继续，否则点击刷新")
    try expect(d.actions.last?.x==455,"false branch")
    try await say("等到出现就绪后点击继续")
    try expect(probes==3 && d.actions.last?.x==321,"poll until visible then click")
    try await say("按住左方向键0.05秒")
    try expect(d.keyTransitions==[true,false],"timed release")
    try await say("按住右键")
    try await say("松开右键")
    try expect(d.keyTransitions==[true,false,true,false],"verbal release")
    try await say("按住空格")
    d.stable=false
    try await wait{d.keyTransitions.last==false}
    d.stable=true
    try await say("按住左方向键")
    p.stop(silent:true)
    try expect(d.keyTransitions.count==8 && d.keyTransitions.last==false,"stop clears held keys")
    print("PASS background targeting, window choice and recheck, condition, tracking and key cleanup")
}

// This fixture sends events only to its own process and never activates another application.
@MainActor final class BackgroundPractice:NSView {
    var points=[CGPoint]()
    override var isFlipped:Bool {true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func mouseDown(with event:NSEvent) {points.append(convert(event.locationInWindow,from:nil))}
    static func child(_ args:[String]) throws {
        let parent=getppid()
        guard args.count==4,let id=CGWindowID(args[1]),let x=Double(args[2]),let y=Double(args[3]),
              let window=Desktop.info().first(where:{($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value==id}),
              (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==parent,
              let frame=Desktop.rect(window),frame==CGRect(x:x,y:y,width:300,height:180)
        else {throw Problem("missing parent fixture")}
        let scene=Scene(frame:frame,pid:parent,name:"Fixture",bundle:"fixture",id:id,background:true)
        for event in try WindowMouse.events(.init(action:.click,x:250,y:350),in:scene) {
            event.postToPid(parent)
        }
    }
    static func run() throws {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let rect=CGRect(x:0,y:0,width:300,height:180)
        let target=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        let cover=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        let under=BackgroundPractice(frame:rect),over=BackgroundPractice(frame:rect)
        target.becomesKeyOnlyIfNeeded=true;cover.becomesKeyOnlyIfNeeded=true
        target.contentView=under;cover.contentView=over
        target.center();cover.setFrame(target.frame,display:true)
        target.orderFrontRegardless();cover.orderFrontRegardless()
        defer {target.orderOut(nil);cover.orderOut(nil)}
        let frame=CGRect(x:target.frame.minX,y:CGDisplayBounds(CGMainDisplayID()).height-target.frame.maxY,width:300,height:180)
        let scene=Scene(frame:frame,pid:ProcessInfo.processInfo.processIdentifier,name:"Fixture",bundle:"fixture",
                        id:CGWindowID(target.windowNumber),background:true)
        let ready=Date().addingTimeInterval(0.25)
        while Date()<ready {
            if let e=app.nextEvent(matching:.any,until:ready,inMode:.default,dequeue:true) {app.sendEvent(e)}
        }
        let pid=NSWorkspace.shared.frontmostApplication?.processIdentifier,mouse=Desktop.mouse
        for (kind,count) in [(Kind.click,2),(.doubleClick,4),(.rightClick,2),(.scroll,1)] {
            let events=try WindowMouse.events(.init(action:kind,x:250,y:350,dy:150),in:scene)
            try expect(events.count==count,"event count")
            for event in events {
                if kind == .scroll {
                    try expect(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -150,"scroll distance")
                } else {
                    try expect(event.getIntegerValueField(.mouseEventWindowUnderMousePointer)==Int64(target.windowNumber),"native window field")
                }
                try expect(abs(event.location.x-frame.minX-75)<1 && abs(event.location.y-frame.minY-63)<1,"global position")
            }
        }
        let child=Process()
        child.executableURL=URL(fileURLWithPath:CommandLine.arguments[0])
        child.arguments=["--fixture-mouse",String(target.windowNumber),String(Double(frame.minX)),String(Double(frame.minY))]
        try child.run()
        let deadline=Date().addingTimeInterval(2)
        while Date()<deadline,under.points.isEmpty,over.points.isEmpty {
            if let e=app.nextEvent(matching:.any,until:deadline,inMode:.default,dequeue:true) {app.sendEvent(e)}
        }
        child.waitUntilExit()
        try expect(child.terminationStatus==0,"fixture child")
        let same=pid==NSWorkspace.shared.frontmostApplication?.processIdentifier
        print("Background receiver",under.points,"cover",over.points,"pointer delta",hypot(mouse.x-Desktop.mouse.x,mouse.y-Desktop.mouse.y),"focus unchanged",same)
        try expect(under.points.count==1 && over.points.isEmpty && abs(under.points[0].x-75)<2 && abs(under.points[0].y-63)<2,"covered native target")
        try expect(same && hypot(mouse.x-Desktop.mouse.x,mouse.y-Desktop.mouse.y)<2,"mouse and focus")
        print("PASS covered panel, native PID click, no foreground switch or pointer warp")
    }
}
