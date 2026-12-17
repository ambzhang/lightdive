import AppKit

@MainActor final class Ink {
    private var panel:NSPanel?
    private var timer:Task<Void,Never>?
    func clear() {timer?.cancel();panel?.orderOut(nil);panel = nil}
    static func appKit(_ p:CGPoint)->CGPoint {CGPoint(x:p.x,y:CGDisplayBounds(CGMainDisplayID()).height-p.y)}
    func draw(_ item:Action,in frame:CGRect,hold:Bool=false) {
        let a = Self.appKit(item.point(frame)), b = Self.appKit(item.point(frame,end:true))
        guard let screen = NSScreen.screens.first(where:{$0.frame.contains(a)}) ?? NSScreen.main else {clear();return}
        let r = screen.frame
        if hold,item.action == .point,let panel,panel.frame==r,let view=panel.contentView as? Annotation,
           view.kind == .point {
            timer?.cancel();timer=nil
            view.a=CGPoint(x:a.x-r.minX,y:a.y-r.minY)
            view.message=(item.text ?? "").clipped(100)
            view.needsDisplay=true
            return
        }
        clear()
        let w = NSPanel(contentRect:r,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        w.backgroundColor = .clear; w.isOpaque = false; w.hasShadow = false
        w.level = .statusBar
        w.isFloatingPanel = true; w.hidesOnDeactivate = false; w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.stationary]
        w.setFrame(r,display:false)
        let view = Annotation(frame:CGRect(origin:.zero,size:r.size))
        view.a = CGPoint(x:a.x-r.minX,y:a.y-r.minY)
        view.b = CGPoint(x:b.x-r.minX,y:b.y-r.minY)
        view.kind = item.action
        view.message = (item.text?.trim ?? "").isEmpty ? item.action.label : item.text!.trim
        w.contentView = view; panel = w; w.orderFrontRegardless()
        if !hold {
            timer = Task { [weak self] in
                try? await Task.sleep(for:.seconds(8))
                if !Task.isCancelled {self?.clear()}
            }
        }
    }
}

final class Annotation:NSView {
    var a = CGPoint.zero, b = CGPoint.zero, kind:Kind = .point, message = ""
    override var isOpaque: Bool {false}
    override func draw(_ dirtyRect:NSRect) {
        let tint = NSColor(srgbRed:0.36,green:0.98,blue:0.85,alpha:1)
        let purple = NSColor(srgbRed:0.31,green:0.21,blue:0.89,alpha:1)
        let dark = NSColor(srgbRed:0.08,green:0.08,blue:0.15,alpha:0.97)
        func trace(_ path:NSBezierPath) {
            path.lineCapStyle = .round; path.lineJoinStyle = .round
            dark.setStroke();path.lineWidth = 6;path.stroke()
            tint.setStroke();path.lineWidth = 3;path.stroke()
        }
        var tip = a
        if kind == .box {
            let r = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
            let path = NSBezierPath(roundedRect:r,xRadius:7,yRadius:7)
            purple.withAlphaComponent(0.12).setFill();path.fill();trace(path)
            tip = CGPoint(x:r.midX,y:r.minY)
        } else if kind == .arrow || kind == .drag {
            let path = NSBezierPath();path.move(to:a);path.line(to:b)
            let angle = atan2(b.y-a.y,b.x-a.x)
            for d in [-0.55,0.55] {path.move(to:b);path.line(to:CGPoint(x:b.x-17*cos(angle+d),y:b.y-17*sin(angle+d)))}
            trace(path);tip = b
        } else {
            let path = NSBezierPath(ovalIn:CGRect(x:a.x-19,y:a.y-19,width:38,height:38))
            tint.withAlphaComponent(0.20).setFill();path.fill();trace(path)
            let cursor = NSBezierPath()
            for (i,d) in [(5.0,-5.0),(16,-36),(21,-24),(34,-20)].enumerated() {
                let v = CGPoint(x:a.x+d.0,y:a.y+d.1)
                if i == 0 {cursor.move(to:v)} else {cursor.line(to:v)}
            }
            cursor.close();purple.setFill();cursor.fill();NSColor.white.setStroke();cursor.lineWidth = 2;cursor.lineJoinStyle = .round;cursor.stroke()
        }
        let label = message.replacingOccurrences(of:"\n",with:" ").clipped(26) as NSString
        let attrs:[NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:14,weight:.semibold),.foregroundColor:NSColor.white]
        let width = label.size(withAttributes:attrs).width+28
        let pill = CGRect(x:min(bounds.maxX-width-12,max(12,tip.x-width/2)),y:tip.y<90 ? tip.y+35 : tip.y-79,width:width,height:34)
        let capsule = NSBezierPath(roundedRect:pill,xRadius:13,yRadius:13)
        dark.setFill();capsule.fill();tint.setStroke();capsule.lineWidth=1.2;capsule.stroke()
        label.draw(at:CGPoint(x:pill.minX+14,y:pill.midY-label.size(withAttributes:attrs).height/2),withAttributes:attrs)
    }
}
