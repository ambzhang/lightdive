import AppKit

@MainActor func hitChecks() throws {
    try hudMotionChecks()
    let scene=Scene(frame:CGRect(x:-800,y:55,width:600,height:480),pid:100,name:"微信",bundle:DirectMessage.weChatID,id:70)
    func entry(_ id:Int,_ pid:Int,_ layer:Int)->[String:Any] {
        [kCGWindowNumber as String:id,kCGWindowOwnerPID as String:pid,kCGWindowLayer as String:layer,kCGWindowOwnerName as String:"测试遮挡层"]
    }
    let stack=[entry(88,200,3),entry(90,100,0),entry(91,100,3),entry(93,Int(Desktop.myPID),3),entry(70,100,0)]
    func result(_ id:Int)->Desktop.Hit {Desktop.classify(id,scene:scene,windows:stack)}
    try expect(result(70) == .target,"transparent overlay above actual receiver")
    try expect(result(88) == .otherApp("测试遮挡层"),"external blocker named")
    try expect(result(90) == .sibling,"same app, different document")
    try expect(result(91) == .target,"same app auxiliary window")
    try expect(result(93) == .ownPanel,"overlay transition")
    try expect(result(0) == .unknown && result(-1) == .unknown && result(92) == .unknown,"unconfirmed receiver")
    try expect(result(88).explanation(scene).contains("微信") && result(88).explanation(scene).contains("测试遮挡层"),"explain which app")
    for kind:Kind in [.click,.doubleClick,.rightClick,.scroll,.move] {
        let action=Action(action:kind,x:250,y:500)
        var points=[CGPoint]()
        let answer=Input.destination(action,scene){p,_ in points.append(p); return result(70)}
        try expect(answer == .target && points==[CGPoint(x:-650,y:295)],"logical coordinates "+kind.rawValue)
    }
    let drag=Action(action:.drag,x:0,y:0,x2:1000,y2:1000)
    let end=Input.destination(drag,scene){p,_ in result(p.x == -201 ? 88 : 70)}
    try expect(end == result(88),"drag destination checked separately")
    try expect(Input.destination(drag,scene){_,_ in .sibling} == .sibling,"drag origin")
    try expect(Input.destination(Action(action:.key,value:"return"),scene){_,_ in .unknown} == .target,"keys do not depend on cursor location")
    try expect(LaunchRequest.parse("点击进入微信。"){ $0=="微信" ? DirectMessage.weChatID : nil }?.followUp=="","spoken launch")
    try expect(LaunchRequest.parse("点击进入微信，给文件传输助手发消息说你好"){ $0=="微信" ? DirectMessage.weChatID : nil }?.followUp=="给文件传输助手发消息说你好","spoken launch and handoff")
    try expect(LaunchRequest.parse("点击进入会议"){_ in nil}==nil,"non-app remains a control")
    let dm=DirectMessage(recipient:DirectMessage.fileHelper,body:"你好")
    let delivery=Delivery(message:dm,bundle:scene.bundle)
    let another=Delivery(message:dm,bundle:"fixture.ding")
    try expect(!another.packet(image:Data(),scene:scene).instructions.contains("built-in self-chat"),"no WeChat exception in other apps")
    var editor=delivery;editor.stage = .editor
    for input in [#"{"state":"editor","header":"文件传输助手2","direct":true,"empty":true,"x":100,"y":300}"#,
                  #"{"state":"editor","header":"文件传输助手","direct":false,"empty":true,"x":100,"y":300}"#] {
        do {_ = try editor.evaluate(input,scene:scene)} catch {try expect(true,"wrong helper title or group");continue}
        throw Problem("unexpectedly accepted a different conversation")
    }
}

// Optional, interactive macOS test. It renders only its own panels and never posts input.
@MainActor func windowChecks() async throws {
    let app=NSApplication.shared
    app.setActivationPolicy(.accessory)
    guard let screen=NSScreen.screens.first else {throw Problem("missing screen")}
    let rect=CGRect(x:screen.visibleFrame.minX+56,y:screen.visibleFrame.minY+82,width:126,height:56)
    func makePanel(_ color:NSColor)->NSPanel {
        let w=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        w.level = .floating; w.hidesOnDeactivate=false;w.hasShadow=false
        w.backgroundColor=color;w.isReleasedWhenClosed=false
        return w
    }
    let base=makePanel(.systemTeal), top=makePanel(.systemGray)
    defer {top.orderOut(nil);base.orderOut(nil)}
    base.orderFrontRegardless()
    let p=Ink.appKit(CGPoint(x:rect.midX,y:rect.midY))
    let scene=Scene(frame:rect,pid:Desktop.myPID,name:"test",bundle:"fixture",id:CGWindowID(base.windowNumber))
    func verify(_ expected:Desktop.Hit,_ name:String) async throws {
        try await Task.sleep(for:.milliseconds(155))
        let result=Desktop.hit(p,belongsTo:scene)
        try expect(result==expected,name+" got "+String(describing:result))
        print("OK",name)
    }
    try await verify(.target,"visible target")
    top.ignoresMouseEvents=true;top.orderFrontRegardless()
    try await verify(.target,"click-through panel")
    top.ignoresMouseEvents=false
    try await verify(.ownPanel,"interactive panel")
    top.orderOut(nil)
    try await verify(.target,"target after dismissing panel")
}


private func hudMotionChecks() throws {
    let bounds=CGRect(x:-1400,y:30,width:1400,height:850)
    let wave=CGRect(x:-763,y:820,width:126,height:24)
    let down=CGPoint(x:-720,y:828)
    var press=HUDMotion(mouse:down,frame:wave,wave:true)
    try expect(press.update(down)==nil && press.shouldClick,"tap wave once")
    try expect(press.update(CGPoint(x:-722,y:830))==nil && press.shouldClick,"ignore tiny click jitter")
    try expect(press.update(CGPoint(x:-724,y:828))==CGPoint(x:-704,y:844),"off-center drag starts at four points")
    try expect(!press.shouldClick,"dragging must not stop listening or execution")
    try expect(press.update(CGPoint(x:-699,y:762))==CGPoint(x:-679,y:778),"screen deltas do not accumulate")
    try expect(press.update(down)==CGPoint(x:-700,y:844) && !press.shouldClick,"moving back to the start stays a drag")
    var card=HUDMotion(mouse:down,frame:wave,wave:false)
    try expect(!card.shouldClick,"a tap on the card does not press the wave")
    try expect(card.update(CGPoint(x:-706,y:787))==CGPoint(x:-686,y:803) && !card.shouldClick,"drag expanded surface")
    let anchor=CGPoint(x:-69,y:68)
    let expanded=HUDMotion.frame(anchor:anchor,size:CGSize(width:394,height:201),visible:bounds)
    try expect(expanded==CGRect(x:-394,y:30,width:394,height:201),"expand inward near display corner")
    let compact=HUDMotion.frame(anchor:anchor,size:wave.size,visible:bounds)
    try expect(compact.midX==anchor.x && compact.maxY==anchor.y,"collapse restores dragged anchor")
    let topLeft=HUDMotion.frame(anchor:CGPoint(x:-1622,y:960),size:wave.size,visible:bounds)
    try expect(topLeft.minX==bounds.minX && topLeft.maxY==bounds.maxY,"clamp top and left to visible display")
    let other=HUDMotion.frame(anchor:CGPoint(x:455,y:560),size:wave.size,visible:CGRect(x:0,y:0,width:1440,height:900))
    try expect(other.midX==455 && other.maxY==560,"drag to another display")
}
