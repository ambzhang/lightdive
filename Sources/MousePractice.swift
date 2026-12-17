import AppKit

/// End-to-end self-check. No target supplied on the command line: input can
/// only be sent to the two inert panels created by our own child process.
@MainActor final class BackgroundPractice:NSView {
    private static let boundsRect=CGRect(x:0,y:0,width:300,height:180)
    private static var steps:[Action] {
        var actions=[Action]()
        for i in 0..<24 {
            let x=150+100*Double(i%8),y=200+250*Double(i/8)
            actions.append(.init(action:.click,x:x,y:y))
        }
        actions.append(.init(action:.doubleClick,x:400,y:350))
        actions.append(.init(action:.rightClick,x:600,y:450))
        actions.append(.init(action:.scroll,x:700,y:600,dy:150))
        actions.append(.init(action:.scroll,x:300,y:400,dy:-80))
        return actions
    }
    private struct Hit {
        let kind:NSEvent.EventType
        let point:CGPoint
        let count:Int
    }
    private static var expected:[Hit] {
        var hits=[Hit]()
        for a in steps {
            let point=a.point(boundsRect)
            if a.action == .scroll {
                hits.append(Hit(kind:.scrollWheel,point:point,count:-(a.dy ?? 0)))
                continue
            }
            let right=a.action == .rightClick
            for n in 1...(a.action == .doubleClick ? 2:1) {
                hits.append(Hit(kind:right ? .rightMouseDown:.leftMouseDown,point:point,count:n))
                hits.append(Hit(kind:right ? .rightMouseUp:.leftMouseUp,point:point,count:n))
            }
        }
        return hits
    }
    private var hits=[Hit]()
    private func record(_ event:NSEvent) {
        hits.append(Hit(kind:event.type,point:convert(event.locationInWindow,from:nil),
                        count:event.type == .scrollWheel ? Int(event.scrollingDeltaY):event.clickCount))
    }
    override var isFlipped:Bool {true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func mouseDown(with event:NSEvent) {record(event)}
    override func mouseUp(with event:NSEvent) {record(event)}
    override func rightMouseDown(with event:NSEvent) {record(event)}
    override func rightMouseUp(with event:NSEvent) {record(event)}
    override func scrollWheel(with event:NSEvent) {record(event)}

    static func receive() ->Never {
        let app=NSApplication.shared
        // finishLaunching() may activate an accessory before the first event.
        // This receiver needs only its two nonactivating panels and event loop.
        app.setActivationPolicy(.prohibited)
        let target=NSPanel(contentRect:boundsRect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        let cover=NSPanel(contentRect:boundsRect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        let under=BackgroundPractice(frame:boundsRect),over=BackgroundPractice(frame:boundsRect)
        target.becomesKeyOnlyIfNeeded=true;cover.becomesKeyOnlyIfNeeded=true
        target.contentView=under;cover.contentView=over
        target.center();cover.setFrame(target.frame,display:true)
        target.orderFrontRegardless();cover.orderFrontRegardless()
        let plan=expected
        let deadline=Date().addingTimeInterval(5)
        var done:Date?
        while Date()<(done ?? deadline) {
            if let e=app.nextEvent(matching:.any,until:Date().addingTimeInterval(0.02),inMode:.default,dequeue:true) {
                app.sendEvent(e)
            }
            if done==nil,under.hits.count+over.hits.count>=plan.count {done=Date().addingTimeInterval(0.15)}
        }
        var mismatch=0
        for (a,b) in zip(plan,under.hits) {
            let dx:CGFloat=a.point.x-b.point.x,dy:CGFloat=a.point.y-b.point.y
            if a.kind != b.kind || a.count != b.count || hypot(dx,dy)>1.5 {mismatch+=1}
        }
        let down=under.hits.filter{$0.kind == .leftMouseDown || $0.kind == .rightMouseDown}.count
        let up=under.hits.filter{$0.kind == .leftMouseUp || $0.kind == .rightMouseUp}.count
        let scroll=under.hits.filter{$0.kind == .scrollWheel}.map{$0.count}
        print("Receiver down=\(down) up=\(up) scroll=\(scroll) cover=\(over.hits.count) mismatch=\(mismatch)")
        target.orderOut(nil);cover.orderOut(nil)
        exit(under.hits.count==plan.count && over.hits.isEmpty && mismatch==0 ? 0:1)
    }

    static func run() async throws {
        let pid=NSWorkspace.shared.frontmostApplication?.processIdentifier
        let child=Process()
        child.executableURL=URL(fileURLWithPath:CommandLine.arguments[0])
        child.arguments=["--background-receiver"]
        try child.run()
        defer {if child.isRunning {child.terminate()}}
        let until=Date().addingTimeInterval(3)
        var target:Scene?
        while child.isRunning,Date()<until {
            try await Task.sleep(for:.milliseconds(40))
            let windows=Desktop.info().filter { item in
                (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==child.processIdentifier &&
                Desktop.rect(item)?.size==boundsRect.size
            }
            guard windows.count==2,let frame=Desktop.rect(windows[1]),frame==Desktop.rect(windows[0]),
                  let id=(windows[1][kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let owner=NSRunningApplication(processIdentifier:child.processIdentifier) else {continue}
            target=Scene(frame:frame,pid:child.processIdentifier,name:"Fixture",
                         bundle:owner.bundleIdentifier ?? "",id:id,background:true)
            break
        }
        guard let target else {throw Problem("Missing covered practice panel")}
        try await Task.sleep(for:.milliseconds(120))
        var drift:CGFloat=0,focusChanged=false
        let mouse=Desktop.mouse
        func sample() {
            let point=Desktop.mouse
            drift=max(drift,hypot(point.x-mouse.x,point.y-mouse.y))
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {focusChanged=true}
        }
        for a in steps {
            guard child.isRunning else {throw Problem("Fixture exited early")}
            _=try await WindowMouse.send(a,in:target)
            sample()
            try await Task.sleep(for:.milliseconds(24))
        }
        // Keep the sender alive until the receiver verifies both edges.
        let deadline=Date().addingTimeInterval(6)
        while child.isRunning {
            guard Date()<deadline else {throw Problem("Practice receiver timed out")}
            try await Task.sleep(for:.milliseconds(30))
            sample()
        }
        print("Foreground unchanged=\(!focusChanged) pointer max delta=\(drift)")
        guard child.terminationStatus==0 else {throw Problem("Receiver check failed")}
        guard !focusChanged,drift<2 else {throw Problem("Focus or pointer changed during check")}
        print("PASS covered native window, single, double, right and wheel")
    }
}
