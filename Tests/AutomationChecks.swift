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
    let beforeRetry=d.events.count
    d.onControls={name in name=="收藏" ? []:[.init(label:name,x:100,y:200)]}
    try await say("后台在备忘录里双击下一页然后点击收藏然后点击保存",fail:true)
    try expect(p.reply.contains("继续上次任务") && !p.draft.contains("下一页"),"offer only unfinished steps")
    try await say("last task status")
    try expect(p.reply.contains("2/3") && d.events.count==beforeRetry+1,"status does not consume or repeat a step")
    d.onControls={name in [.init(label:name,x:125,y:225)]}
    var different=target
    different.id=90
    d.backgroundWindows=[different]
    try await say("继续上次任务")
    try expect(d.events.count==beforeRetry+1 && p.reply.contains("后台窗口"),"same app, different window")
    d.backgroundWindows.append(target)
    try await say("resume last task")
    try expect(d.events.count==beforeRetry+3 && d.events.suffix(3)==[.doubleClick,.click,.click] &&
               d.deliveredTo.suffix(3).allSatisfy{$0==31},"retry tail follows original background window")
    try await say("上次任务进度")
    try expect(p.reply.contains("3 步") && p.reply.contains("未核实"),"progress preserves original step count")
    try await say("继续上次任务")
    try expect(d.events.count==beforeRetry+3,"completed task is not replayed")
    d.backgroundWindows=[target]
    let item=LocalOption(label:"收藏",x:100,y:200)
    let shifted=LocalOption(label:"收藏",x:200,y:330)
    let other=LocalOption(label:"保存",x:100,y:200)
    try expect(ChoiceBinding.control(item,[item,other],[other,shifted])==shifted,"track label past reorder")
    try expect(ChoiceBinding.control(item,[item,other],[item,shifted])==nil,"new ambiguity")
    try expect(ChoiceBinding.control(item,[item,shifted],[shifted])==nil,"original ambiguity")
    do {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:dir)}
        let book=OperationLog(directory:dir,limit:1)
        let state=TaskProgress(2,3,.attemptingSend)
        book.write(UUID(),.checkpoint,state.fields)
        book.write(UUID(),.launch)
        try expect(book.lastProgress()==state && state.fields.count==3,"read previous log after rotation")
        try expect(TaskProgress(["phase":"working","index":"4","count":"2"])==nil,"corrupt checkpoint")
        let restarted=Pilot(device:d,prefs:prefs,voice:FakeVoice(),journal:book)
        restarted.draft="上次任务进度";restarted.submit()
        try await wait{!restarted.busy}
        try expect(restarted.reply.contains("未核实") && d.events.count==beforeRetry+3,"no replay after interrupted send")
        restarted.dismiss()
        book.flush()
    }
    let prior=d.events.count
    d.onControls={name in name=="收藏" ? []:[.init(label:name,x:100,y:200)]}
    try await say("点击下一页然后点击收藏",fail:true)
    try expect(p.reply.contains("继续上次任务") && d.events.count==prior+1,"foreground checkpoint")
    p.typeInstead()
    d.activeBundle="another.window"
    try await say("继续上次任务")
    try expect(d.events.count==prior+1 && p.reply.contains("原来的窗口"),"don't switch the retry target")
    d.activeBundle="unit"
    d.onControls={name in [.init(label:name,x:125,y:225)]}
    try await say("继续上次任务")
    try expect(d.events.count==prior+2 && d.actions.last?.text=="收藏","resume just the foreground tail")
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
    let initialCount=d.events.count
    d.backgroundWindows=[target]
    var scans=0
    d.onControls={ name in
        scans+=1
        if scans==1 {
            d.backgroundWindows[0].frame=CGRect(x:-1050,y:80,width:800,height:600)
        }
        return [.init(label:name,x:scans==1 ? 111:777,y:200)]
    }
    try await say("后台点击备忘录的保存")
    try expect(scans==2 && d.events.count==initialCount+1 && d.actions.last?.x==777,"re-resolve after resize before dispatch")
    d.onControls={ name in
        d.backgroundWindows[0].frame.origin.x+=10
        return [.init(label:name,x:222,y:200)]
    }
    try await say("后台点击备忘录的保存",fail:true)
    try expect(d.events.count==initialCount+1,"moving target never receives a stale click")
    d.onControls={ name in [.init(label:name,x:345,y:250)] }
    try await checkMousePairs(target)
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

@MainActor private func checkMousePairs(_ target:Scene) async throws {
    for (kind,count) in [(Kind.click,2),(.doubleClick,4),(.rightClick,2),(.scroll,1)] {
        let events=try WindowMouse.events(.init(action:kind,x:250,y:350,dy:150),in:target)
        try expect(events.count==count,"event count")
        for e in events {
            try expect(abs(e.location.x+310)<1 && abs(e.location.y-184)<1,"negative display origin")
            if kind == .scroll {
                try expect(e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -150,"scroll distance")
            } else {
                try expect(e.getIntegerValueField(.mouseEventWindowUnderMousePointer)==Int64(target.id!),"window id")
            }
        }
    }
    let pair=try WindowMouse.events(.init(action:.doubleClick,x:250,y:350),in:target)
    let numbers=pair.map{$0.getIntegerValueField(.mouseEventNumber)}
    try expect(numbers[0]==numbers[1] && numbers[2]==numbers[3] && numbers[0] != numbers[2],"unique pair ids")
    var sent=[CGEventType]()
    let task=Task { @MainActor in
        try await WindowMouse.dispatch(pair,valid:{true}) { e in
            sent.append(e.type)
            if sent.count==1 {withUnsafeCurrentTask { $0?.cancel() }}
        }
    }
    do {try await task.value;throw Problem("expected cancellation")} catch is CancellationError {}
    try expect(sent==[.leftMouseDown,.leftMouseUp],"cancel releases once")
    sent=[]
    do {
        try await WindowMouse.dispatch(pair,valid:{sent.isEmpty},post:{sent.append($0.type)})
        throw Problem("expected interrupted double click")
    } catch is WindowMouse.MovedBeforeInput {throw Problem("partial click must never retry")}
      catch {try expect(sent==[.leftMouseDown,.leftMouseUp],"moved mid-double click")}
    sent=[]
    do {
        try await WindowMouse.dispatch(pair,valid:{false},post:{sent.append($0.type)})
        throw Problem("expected stale frame")
    } catch is WindowMouse.MovedBeforeInput {try expect(sent.isEmpty,"safe to rebind before first input")}
}
