import AppKit

struct MarkSet {
    var items=[String:DesktopStep]()
    var hidden=Set<String>()
    var born=[String:Double]()
    var ordered=[String]()
    mutating func expire(_ now:Double) {
        for (id,entry) in items {
            if let ttl=entry.duration,let stamp=born[id],now-stamp>=ttl {hidden.insert(id)}
        }
    }
    var visible:[DesktopStep] {ordered.compactMap{hidden.contains($0) ? nil:items[$0]}}
    var summary:String {ordered.suffix(20).compactMap{id in
        guard let item=items[id],item.action != "pointer" else {return nil}
        return id+" "+item.action+(hidden.contains(id) ? " hidden":" visible")+" "+(item.text ?? "").clipped(70)
    }.joined(separator:"\n")}
    mutating func apply(_ s:DesktopStep)throws {
        let id=s.id ?? "mark"
        let previous=items[id]
        if let path=s.points,!path.allSatisfy({$0.count==2 && $0.allSatisfy{(0...1000).contains($0)}}) {throw Problem("线条坐标无效。")}
        if s.action=="restore",id=="all" {
            for key in hidden {born[key]=tick()}
            hidden.removeAll();if items["_pointer"] != nil {hidden.insert("_pointer")};return
        }
        if s.action=="erase" {
            if id=="all" {hidden.formUnion(items.keys)} else {hidden.insert(id);for (k,m) in items where m.linkedTo==id {hidden.insert(k)}}
            return
        }
        if ["moveMark","edit","restore","restyle"].contains(s.action) {
            guard var old=items[id] else {return}
            if s.action=="moveMark",let x=s.x,let y=s.y {
                if let x2=old.x2 {old.x2=x2+x-(old.x ?? 0)}
                if let y2=old.y2 {old.y2=y2+y-(old.y ?? 0)}
                let dx=x-(old.x ?? 0),dy=y-(old.y ?? 0)
                old.points=old.points?.map{[$0[0]+dx,$0[1]+dy]}
                old.x=x;old.y=y
            }
            if s.action=="restore" {
                for (k,m) in items where m.linkedTo==id {hidden.remove(k);born[k]=tick()}
            }
            if s.action=="edit" {
                var lines=(old.text ?? "").components(separatedBy:"\n")
                let i=max(1,s.index ?? 1)-1
                if lines.indices.contains(i) {lines[i]=s.text ?? ""}
                old.text=lines.joined(separator:"\n")
            }
            if s.action=="restyle" {
                old.color=s.color ?? old.color;old.style=s.style ?? old.style
                old.lineWidth=s.lineWidth ?? old.lineWidth
                if let shape=s.value,["box","circle","line","arrow","point"].contains(shape) {old.action=shape}
            }
            old.stay=s.stay ?? old.stay
            items[id]=old
        } else {
            var s=s
            if s.action=="line",let first=s.points?.first {s.x=first[0];s.y=first[1]}
            guard let x=s.x,let y=s.y,(0...1000).contains(x),(0...1000).contains(y) else {throw Problem("标注位置无效。")}
            items[id]=s
        }
        if s.action=="moveMark",let current=items[id],let x=s.x,let y=s.y {
            for (key,var child) in items where child.linkedTo==id && key != id {
                child.x=(child.x ?? 0)+x-(previous?.x ?? current.x ?? 0)
                child.y=(child.y ?? 0)+y-(previous?.y ?? current.y ?? 0)
                items[key]=child
            }
        }
        hidden.remove(id);born[id]=tick()
        ordered.removeAll{$0==id};ordered.append(id)
    }
    mutating func shift(_ delta:Double) {
        for (id,var m) in items where m.value != "free" {
            if let y=m.y {m.y=y+delta}
            if let y=m.y2 {m.y2=y+delta}
            m.points=m.points?.map{[$0[0],$0[1]+delta]}
            items[id]=m
        }
    }
    // Several separated, textured horizontal samples must agree on a scroll offset.
    static func displacement(_ old:PixelFrame,_ now:PixelFrame)->Double? {
        let w=old.width,h=old.height
        guard w==now.width,h==now.height,min(w,h)>32 else {return nil}
        var scores=[(Int,Double)]()
        for dy in (-h/2)...(h/2) {
            var d=0,n=0
            for y in stride(from:max(1,-dy),to:min(h-1,h-dy),by:3) {
                for x in stride(from:2,to:w-2,by:6) {
                    let i=4*(y*w+x)
                    let v=Int(old.pixels[i])
                    if abs(v-Int(old.pixels[i-4]))<15 {continue}
                    d+=abs(v-Int(now.pixels[i+dy*w*4]));n+=1
                }
            }
            if n>14 {scores.append((dy,Double(d)/Double(n)))}
        }
        guard let best=scores.min(by:{$0.1<$1.1}),best.0 != 0,best.1<32,
              let zero=scores.first(where:{$0.0==0}),zero.1>best.1*1.4+6 else {return nil}
        return 1000*Double(best.0)/Double(h)
    }
}

@MainActor final class SessionMarks {
    private(set) var book=MarkSet()
    var strokeMS=60
    var lastID:String? {book.ordered.last{$0 != "_pointer"}}
    var lastSubject:DesktopStep? {book.visible.last(where:{$0.action != "reply" && $0.action != "pointer"})}
    func erase(_ id:String) {try? book.apply(.init(action:"erase",id:id));draw()}
    func summary(in s:Scene)->String {scope==WindowScope(s) ? book.summary:""}
    private var scope:WindowScope?
    private var window:NSPanel?
    private var last:PixelFrame?
    private var watcher:Task<Void,Never>?
    func clear() {watcher?.cancel();watcher=nil;window?.orderOut(nil);window=nil;book=MarkSet();scope=nil;last=nil}
    func set(_ s:DesktopStep,in scene:Scene,device:any Device) throws {
        if scope != WindowScope(scene) {clear();scope=WindowScope(scene)}
        var mark=s
        if mark.action=="reply",mark.id==nil {mark.id="reply"}
        if mark.id==nil {
            switch mark.action {
            case "erase":mark.id="all"
            case "edit","restyle","restore","moveMark":mark.id=lastID
            default:mark.id="mark"+String(book.items.count+1)
            }
        }
        try book.apply(mark)
        guard device is MacDevice else {return}
        if window==nil {
            let anchor=Ink.appKit(CGPoint(x:scene.frame.minX,y:scene.frame.maxY))
            let panel=NSPanel(contentRect:CGRect(origin:anchor,size:scene.frame.size),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            panel.level = .floating;panel.ignoresMouseEvents=true;panel.hasShadow=false
            panel.hidesOnDeactivate=false;panel.isOpaque=false;panel.backgroundColor = .clear
            panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            panel.contentView=MarksView(frame:CGRect(origin:.zero,size:scene.frame.size))
            window=panel;panel.orderFrontRegardless()
            watcher=Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for:.milliseconds(300))
                    guard let self,!Task.isCancelled else {return}
                    guard device.valid(scene) else {self.clear();return}
                    let prior=self.book.hidden
                    self.book.expire(tick())
                    if self.book.hidden != prior {self.draw()}
                    guard !self.book.visible.isEmpty else {
                        self.window?.orderOut(nil);self.window=nil;self.watcher=nil;self.last=nil;return
                    }
                    guard self.book.visible.contains(where:{$0.action != "pointer" && ($0.action != "reply" || $0.value != "free")}) else {continue}
                    if let d=try? await device.grab(scene,maxEdge:300),let p=PixelFrame(d,edge:240),!Task.isCancelled {
                        if let old=self.last,p.changed(from:old),let dy=MarkSet.displacement(old,p) {self.book.shift(dy);self.draw()}
                        self.last=p
                    }
                }
            }
        }
        draw()
    }
    func draw() {
        guard let view=window?.contentView as? MarksView else {return}
        view.duration=Double(max(10,strokeMS))/1000
        view.items=book.visible
        view.animate(from:book.visible.compactMap{book.born[$0.id ?? ""]}.max() ?? 0)
        view.needsDisplay=true
    }
}

// Drawing and the fallback check must use identical line breaks, insets and type.
struct PlateText {
    static let labelSize:CGFloat=19
    static let replySize:CGFloat=21
    let attributes:[NSAttributedString.Key:Any]
    let size:CGSize
    let leading:CGFloat
    let top:CGFloat
    init(_ text:String,reply:Bool,width:CGFloat) {
        let para=NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        para.lineSpacing=4
        let font=NSFont.systemFont(ofSize:reply ? Self.replySize:Self.labelSize,weight:.medium)
        attributes=[.foregroundColor:NSColor.white,.font:font,.paragraphStyle:para]
        leading=reply ? 43:16
        top=reply ? 14:10
        let padding=leading+16
        let available=max(1,min(reply ? 460:320,floor(width-24-padding)))
        let measured=(text as NSString).boundingRect(with:CGSize(width:available,height:.greatestFiniteMagnitude),
            options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attributes)
        size=CGSize(width:min(available,ceil(measured.width)+2)+padding,height:ceil(measured.height)+2*top)
    }
    func body(in rect:CGRect)->CGRect {
        CGRect(x:rect.minX+leading,y:rect.minY+top,width:max(1,rect.width-leading-16),height:max(1,rect.height-2*top))
    }
}

enum PlateLayout {
    static func place(_ size:CGSize,near point:CGPoint?,inside bounds:CGRect,avoid:[CGRect])->CGRect {
        let safe=bounds.insetBy(dx:12,dy:12)
        let w=min(size.width,safe.width),h=min(size.height,safe.height)
        func fit(_ x:CGFloat,_ y:CGFloat)->CGRect {
            CGRect(x:min(max(safe.minX,x),safe.maxX-w),y:min(max(safe.minY,y),safe.maxY-h),width:w,height:h)
        }
        var options=[CGRect]()
        if let p=point {
            options=[fit(p.x+32,p.y-h/2),fit(p.x-w-32,p.y-h/2),
                     fit(p.x-w/2,p.y+32),fit(p.x-w/2,p.y-h-32)]
        }
        options+=[fit(safe.midX-w/2,safe.maxY-h-22),fit(safe.maxX-w,safe.minY+28),
                  fit(safe.minX,safe.maxY-h),fit(safe.minX,safe.minY+28)]
        func overlap(_ rect:CGRect)->Double {
            var value=0.0
            for obstacle in avoid {
                let hit=obstacle.insetBy(dx:-8,dy:-8).intersection(rect)
                if !hit.isNull {value+=hit.width*hit.height}
            }
            if let p=point,rect.insetBy(dx:-10,dy:-10).contains(p) {value+=1000000}
            return value
        }
        return options.min{overlap($0)<overlap($1)} ?? safe
    }
}
final class MarksView:NSView {
    var items=[DesktopStep]()
    private var animation:Task<Void,Never>?
    var duration=0.24
    private var fraction:CGFloat=1
    func animate(from stamp:Double) {
        guard tick()-stamp<0.04,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {return}
        animation?.cancel()
        animation=Task { [weak self] in
            while !Task.isCancelled,let self {
                self.fraction=min(1,max(0,(tick()-stamp)/self.duration));self.needsDisplay=true
                if self.fraction>=1 {return}
                try? await Task.sleep(for:.milliseconds(16))
            }
        }
    }
    override var isFlipped:Bool {true}
    override var isOpaque:Bool {false}
    static func tint(_ hex:String?)->NSColor {
        if let s=hex?.replacingOccurrences(of:"#",with:""),s.count==6,let n=Int(s,radix:16) {
            return NSColor(srgbRed:CGFloat(n>>16)/255,green:CGFloat(n>>8&255)/255,blue:CGFloat(n&255)/255,alpha:1)
        }
        return NSColor(srgbRed:0.18,green:0.92,blue:0.72,alpha:1)
    }
    private func plate(_ text:String,at anchor:CGPoint?,tint:NSColor,reply:Bool,avoid:[CGRect])->CGRect {
        let layout=PlateText(text,reply:reply,width:bounds.width)
        let rect=PlateLayout.place(layout.size,near:anchor,inside:bounds,avoid:avoid)
        if let p=anchor {
            let end=CGPoint(x:min(rect.maxX,max(p.x,rect.minX)),y:min(rect.maxY,max(p.y,rect.minY)))
            let link=NSBezierPath();link.move(to:p);link.line(to:end)
            tint.setStroke();link.lineWidth=1.6;link.stroke()
            tint.setFill();NSBezierPath(ovalIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6)).fill()
        }
        let path=NSBezierPath(roundedRect:rect,xRadius:reply ? 14:10,yRadius:reply ? 14:10)
        NSGraphicsContext.saveGraphicsState()
        let shadow=NSShadow();shadow.shadowBlurRadius=8;shadow.shadowColor=NSColor.black.withAlphaComponent(0.24);shadow.shadowOffset=NSSize(width:0,height:-2);shadow.set()
        NSColor(srgbRed:0.078,green:0.09,blue:0.134,alpha:0.96).setFill();path.fill()
        NSGraphicsContext.restoreGraphicsState()
        tint.withAlphaComponent(0.6).setStroke();path.lineWidth=1;path.stroke()
        if reply {
            let mid=rect.minY+layout.top+PlateText.replySize*0.6
            tint.setFill()
            for (i,h) in [6.0,14.0,10.0,5.0].enumerated() {
                NSBezierPath(roundedRect:CGRect(x:rect.minX+13+Double(i)*4.1,y:mid-h/2,width:2.6,height:h),xRadius:1.3,yRadius:1.3).fill()
            }
        }
        (text as NSString).draw(with:layout.body(in:rect),options:[.usesLineFragmentOrigin,.usesFontLeading,.truncatesLastVisibleLine],attributes:layout.attributes)
        return rect
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.clear.setFill();dirtyRect.fill(using:.copy)
        var occupied=[CGRect]()
        var captions=[(String,CGPoint?,NSColor,Bool)]()
        func pt(_ x:Double,_ y:Double)->CGPoint {CGPoint(x:x*bounds.width/1000,y:y*bounds.height/1000)}
        for (idx,m) in items.enumerated() {
            let a=pt(m.x ?? 0,m.y ?? 0),b=pt(m.x2 ?? m.x ?? 0,m.y2 ?? m.y ?? 0)
            let r=CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(b.x-a.x),height:abs(b.y-a.y))
            let tint=Self.tint(m.color)
            var anchor:CGPoint?=a
            let path:NSBezierPath
            switch m.action {
            case "pointer":
                let length=min(64,max(12,m.lineWidth ?? 20))
                let arrow=NSBezierPath()
                arrow.move(to:a)
                let vertices:[(Double,Double)]=[(0.14,0.91),(0.34,0.69),(0.51,1),(0.69,0.9),(0.51,0.59),(0.84,0.55)]
                for (x,y) in vertices {arrow.line(to:CGPoint(x:a.x+length*x,y:a.y+length*y))}
                arrow.close();tint.setFill();arrow.fill();NSColor.black.setStroke()
                arrow.lineWidth=1.2;arrow.stroke();continue
            case "circle","point","box":
                let box=r.isEmpty ? CGRect(x:a.x-19,y:a.y-19,width:38,height:38):r
                path=m.action=="box" ? NSBezierPath(roundedRect:box,xRadius:7,yRadius:7):NSBezierPath(ovalIn:box)
                anchor=CGPoint(x:box.maxX,y:box.midY)
                occupied.append(box)
            case "arrow","line":
                path=NSBezierPath();path.move(to:a)
                if let points=m.points,points.count>=2 {
                    for p in points.dropFirst() where p.count==2 {path.line(to:pt(p[0],p[1]))}
                } else {path.line(to:b)}
                if m.action=="arrow" {
                    let angle=atan2(b.y-a.y,b.x-a.x)
                    for t in [-0.48,0.48] {path.move(to:b);path.line(to:CGPoint(x:b.x-15*cos(angle+t),y:b.y-15*sin(angle+t)))}
                }
            default:
                if m.value=="free" {anchor=nil}
                path=NSBezierPath()
            }
            if !path.isEmpty {
                path.lineCapStyle = .round;path.lineJoinStyle = .round
                let thickness=min(12,max(1,m.lineWidth ?? 3))
                if m.style=="filled" {tint.withAlphaComponent(0.20).setFill();path.fill()}
                if idx==items.lastIndex(where:{$0.action != "reply"}) && fraction<1 {
                    let length=max(1,path.bounds.width+path.bounds.height)*2
                    path.setLineDash([length*fraction+0.01,length*2],count:2,phase:0)
                } else if m.style=="dashed" {path.setLineDash([7,5],count:2,phase:0)}
                NSColor.black.withAlphaComponent(0.4).setStroke();path.lineWidth=thickness+2;path.stroke()
                tint.setStroke();path.lineWidth=thickness;path.stroke()
            }
            if let text=m.text,!text.trim.isEmpty,anchor.map({bounds.insetBy(dx:-1,dy:-1).contains($0)}) ?? true {
                captions.append((text,anchor,tint,m.action=="reply"))
            }
        }
        for (text,anchor,tint,reply) in captions {
            occupied.append(plate(text,at:anchor,tint:tint,reply:reply,avoid:occupied))
        }
    }
}

@MainActor extension Pilot {
    // Replies belong to the observed window. Recalling one in another app must not
    // point to an unrelated control at the same coordinates.
    func presentReply(_ text:String,step:DesktopStep?=nil,scene:Scene?) {
        let scene=scene ?? (try? device.scene())
        var item=DesktopStep(action:"reply",text:text,id:step?.id ?? "reply",
                             x:step?.x,y:step?.y,color:step?.color,stay:step?.stay)
        item.linkedTo=step?.linkedTo
        if let scene,item.x==nil || item.y==nil,!marks.summary(in:scene).isEmpty,let subject=step?.linkedTo.flatMap({marks.book.items[$0]}) ?? marks.lastSubject {
            item.linkedTo=subject.id
            if ["circle","box","point"].contains(subject.action) {
                item.x=subject.x2 ?? subject.x
                item.y=((subject.y ?? 0)+(subject.y2 ?? subject.y ?? 0))/2
            } else {
                item.x=subject.x2 ?? subject.x;item.y=subject.y2 ?? subject.y
            }
            item.color=item.color ?? subject.color
        }
        if step?.value=="free" || item.x==nil || item.y==nil {item.value="free";item.x=500;item.y=840}
        if let last=lastPlate,last.action=="reply",last.id != item.id,last.stay != "keep",let id=last.id {
            marks.erase(id)
        }
        screenSummary.clear()
        floatingReply=false
        guard !text.isEmpty else {return}
        func showSummary() {
            if let previous=lastPlate,previous.action=="reply",previous.stay != "keep",let id=previous.id {
                marks.erase(id)
            }
            lastPlate=DesktopStep(action:"reply",text:text,value:"free")
            plateScope=nil
            screenSummary.show(text,scene:scene,display:device is MacDevice)
            floatingReply=true
        }
        // Short, attached explanations stay by their target. Answers live on
        // the display even when the window is small, inactive or absent.
        guard step?.action != "answer",text.count<=80,!text.contains("\n"),
              item.value != "free" || step?.action=="done",
              let scene,device.valid(scene),!scene.background,
              scene.frame.width>=300,scene.frame.height>=145 else {showSummary();return}
        let layout=PlateText(text,reply:true,width:scene.frame.width)
        guard layout.size.height+24<=scene.frame.height else {showSummary();return}
        lastPlate=item;plateScope=WindowScope(scene)
        do {
            if !marks.summary(in:scene).isEmpty,let duplicate=marks.book.visible.last(where:{$0.text==text && $0.action != "reply"}) {
                lastPlate=duplicate
            } else {
                try marks.set(item,in:scene,device:device)
            }
            floatingReply=true
        } catch {showSummary()}
    }
    func recallPlate() {
        guard let item=lastPlate,let text=item.text else {return}
        let scene=try? device.scene()
        let same=scene.map(WindowScope.init)==plateScope && scene.map{!marks.summary(in:$0).isEmpty}==true
        var copy=same ? (marks.book.items[item.id ?? "reply"] ?? item):DesktopStep(action:"reply",value:"free")
        if copy.action != "reply" {copy.id="reply"}
        let message=copy.text ?? text
        floatingReply=false
        presentReply(message,step:copy,scene:scene)
        reply=message;status="";error=false
    }
    func localAnnotation(_ raw:String,key:String) async throws->Bool {
        if ["关闭摘要","收起摘要","closesummary"].contains(key),screenSummary.text != nil || lastPlate != nil {
            screenSummary.clear();clearResult(keepReplyContext:true);return true
        }
        if ["再显示刚才的回复","刚才说了什么","重新显示回复","repeatanswer"].contains(key),lastPlate != nil {
            recallPlate();return true
        }
        if ["恢复标注","重新显示标注","restoremarks"].contains(key),let scene=try? device.scene(),!marks.summary(in:scene).isEmpty {
            try marks.set(.init(action:"restore",id:"all"),in:scene,device:device)
            finish("已恢复标注","本机",save:false);return true
        }
        guard !online.enabled,!Local.marker.contains(raw) else {return false}
        let colors=["红色":"FF605C","蓝色":"5093FF","绿色":"30EABA","黄色":"FFD449","紫色":"A589FF","橙色":"FF913B"]
        if let scene=try? device.scene(),!marks.summary(in:scene).isEmpty,let subject=marks.lastSubject,
           let prefix=["把刚才的圈改成","把标注改成","把它改成","把刚才的标注改成","把刚才的圈换成","保持标注","改成","换成"].first(where:key.hasPrefix) {
            let value=String(key.dropFirst(prefix.count))
            let shape=["箭头":"arrow","圈":"circle","圆圈":"circle","方框":"box","下划线":"line"][value]
            let keep=prefix=="保持标注"
            if shape != nil || colors[value] != nil || keep {
                var change=DesktopStep(action:"restyle",value:shape,id:subject.id,color:colors[value],stay:keep ? "keep":nil)
                if shape=="arrow" || shape=="line",let x=subject.x,let y=subject.y {
                    let endX=subject.x2 ?? x,endY=subject.y2 ?? y
                    change.action=shape!;change.value=nil
                    change.x=max(0,x-45);change.y=min(1000,endY+(shape=="arrow" ? 85:0))
                    change.x2=shape=="arrow" ? (x+endX)/2:endX
                    change.y2=shape=="arrow" ? (y+endY)/2:endY
                    change.color=subject.color;change.stay=subject.stay
                }
                try marks.set(change,in:scene,device:device)
                finish("已更新标注","本机",save:false);return true
            }
        }
        var phrase=Local.phrase(raw)
        for p in ["请帮我","帮我","请"] where phrase.hasPrefix(p) {phrase=String(phrase.dropFirst(p.count))}
        var shape="",name=""
        for (prefix,kind) in [("用箭头指向","arrow"),("用箭头标出","arrow"),("圈出","circle"),("框出","box"),("标注","circle"),("指出","arrow"),("指向","arrow"),("画下划线","line"),("circle ","circle"),("underline ","line"),("point to ","arrow")] where phrase.lowercased().hasPrefix(prefix) {
            shape=kind;name=String(phrase.dropFirst(prefix.count)).trim;break
        }
        if phrase.hasPrefix("给"),phrase.hasSuffix("画下划线") {
            name=String(phrase.dropFirst().dropLast(4));shape="line"
        }
        if name.hasSuffix("按钮"),name.count>2 {name=String(name.dropLast(2)).trim}
        guard !name.isEmpty,!name.contains("然后"),let scene=try? device.scene(),device.valid(scene) else {return false}
        guard let option=try await locateControl(name,in:scene) else {return false}
        try Task.checkCancellation()
        guard device.valid(scene) else {return false}
        let x=option.x,y=option.y
        let w=min(180,Double(min(12,option.label.count)*8+18)*1000/scene.frame.width)
        let h=min(100,20000/scene.frame.height)
        let arrow=shape=="arrow"
        let ax=arrow ? (x>500 ? x-160:x+160):x-w
        let ay=arrow ? (y>500 ? y-140:y+140):y+(shape=="line" ? h:-h)
        let mark=DesktopStep(action:shape,id:"focus",x:max(0,ax),y:max(0,ay),x2:min(1000,arrow ? x:x+w),y2:min(1000,arrow ? y:y+h))
        try marks.set(mark,in:scene,device:device)
        let message=raw.first?.isASCII==true ? "Here’s “"+option.label+"”.":"「"+option.label+"」在这里。"
        presentReply(message,scene:scene)
        finish(message,"本机")
        return true
    }
}


extension SessionMarks {
    /// Run against our own inert panel only. No events are sent or screenshots read.
    static func practice() throws {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        let rect=NSRect(x:0,y:0,width:560,height:240)
        let target=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        let button=NSButton(title:"保存练习便签",target:nil,action:nil)
        button.frame=NSRect(x:385,y:165,width:130,height:35)
        target.contentView?.addSubview(button)
        target.center();target.orderFrontRegardless()
        let origin=Ink.appKit(CGPoint(x:target.frame.minX,y:target.frame.maxY))
        let scene=Scene(frame:CGRect(origin:origin,size:rect.size),pid:Desktop.myPID,name:"Practice",
                        bundle:Bundle.main.bundleIdentifier ?? "practice",id:CGWindowID(target.windowNumber))
        let marks=SessionMarks(),mac=MacDevice()
        defer {marks.clear();target.orderOut(nil)}
        try marks.set(.init(action:"circle",id:"one",x:675,y:110,x2:930,y2:365),in:scene,device:mac)
        try marks.set(.init(action:"reply",text:"点这里保存练习便签。",id:"caption",x:670,y:215,linkedTo:"one"),in:scene,device:mac)
        guard let panel=marks.window,let view=panel.contentView as? MarksView else {throw Problem("No annotation surface")}
        panel.display()
        guard panel.isVisible,panel.frame.equalTo(target.frame),panel.ignoresMouseEvents,!panel.isKeyWindow,
              view.items.count==2 else {throw Problem("Overlay misaligned or intercepted input")}
        try marks.set(.init(action:"moveMark",id:"one",x:600,y:100),in:scene,device:mac)
        guard view.items.first(where:{$0.id=="caption"})?.x==595 else {throw Problem("Attached reply did not move")}
        marks.erase("all")
        guard view.items.isEmpty else {throw Problem("Overlay not cleared")}
        try marks.set(.init(action:"restore",id:"all"),in:scene,device:mac)
        guard view.items.count==2 else {throw Problem("Restore failed")}
        let summary=ScreenSummary()
        let sample=String(repeating:"这是一条用于测试换行与滚动的摘要。\n",count:24)
        summary.show(sample,scene:scene,display:true)
        guard let pane=summary.panel,let screen=pane.screen,pane.isVisible,
              !pane.isKeyWindow,screen.visibleFrame.contains(pane.frame),
              summary.text==sample,pane.frame.height<=screen.visibleFrame.height else {
            throw Problem("Screen summary was hidden or clipped")
        }
        pane.display()
        summary.clear()
        guard !pane.isVisible,summary.text==nil else {throw Problem("Summary did not close")}
        print("PASS long screen summary: visible, inside display, full text, no focus theft, dismissed")
        print("PASS native overlay: aligned, non-activating, ignores mouse, attached reply, move, clear, restore")
    }
}
