import AppKit
import QuartzCore

/// Exercise the actual window stream against a panel owned by this process.
/// No front-window lookup, microphone, keypresses or external input.
@MainActor enum StreamPractice {
    static func run() async throws {
        guard Access.screen else {throw Problem("录屏未授权，未启动窗口流测试。")}
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        if !app.isRunning {app.finishLaunching()}
        let panel=NSPanel(contentRect:CGRect(x:0,y:0,width:420,height:240),
                          styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.becomesKeyOnlyIfNeeded=true
        panel.backgroundColor = .white
        let label=NSTextField(labelWithString:"Lightdive")
        label.frame=CGRect(x:54,y:70,width:340,height:88)
        label.font = .systemFont(ofSize:50)
        label.textColor = .black
        panel.contentView?.addSubview(label)
        panel.center();panel.orderFrontRegardless();panel.display()
        CATransaction.flush()
        let feed=WindowFeed(Capture())
        defer {feed.stop();panel.orderOut(nil)}
        let pid=ProcessInfo.processInfo.processIdentifier
        // WindowServer publishes the first panel asynchronously on cold launch.
        // Never substitute a different window if this one hasn't appeared yet.
        let until=tick()+3
        var ready:(CGWindowID,CGRect)?
        while ready==nil,tick()<until {
            if let id=CGWindowID(exactly:panel.windowNumber),id != kCGNullWindowID,
               let owned=Desktop.info().first(where:{ item in
                    (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==pid &&
                    (item[kCGWindowNumber as String] as? NSNumber)?.uint32Value==id
               }),let frame=Desktop.rect(owned),!frame.isEmpty {
                ready=(id,frame)
            } else {try await Task.sleep(for:.milliseconds(16))}
        }
        guard let (id,frame)=ready else {throw Problem("Missing practice window")}
        let scene=Scene(frame:frame,pid:pid,name:"Practice",bundle:Bundle.main.bundleIdentifier ?? "",id:id,background:true)
        feed.start(scene,.tracking,valid:{panel.isVisible && panel.windowNumber==Int(id)})
        let start=tick()
        while feed.revision==0 && tick()-start<3 {try await Task.sleep(for:.milliseconds(15))}
        guard feed.revision>0 else {throw Problem("No frame from the practice panel")}
        let first=millis(start)
        let animation=tick()
        var rendered=0
        for i in 1...32 {
            label.frame.origin.x=24+CGFloat(i*2)
            panel.displayIfNeeded()
            CATransaction.flush()
            try await Task.sleep(for:.milliseconds(40))
            if let sample=feed.takeFrame(in:scene),sample.image() != nil {rendered+=1}
        }
        let elapsed=millis(animation)
        print("Live window · first \(first) ms · \(rendered) changed frames decoded in \(elapsed) ms")
        guard rendered>1 else {throw Problem("The stream did not follow label motion")}
        print("PASS local window stream")
    }
}
