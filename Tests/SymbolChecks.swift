import AppKit
import ImageIO

enum SymbolFixture {
    static func image(dark:Bool,scale:Int,duplicate:Bool=false,empty:Bool=false) throws->Data {
        let ctx=CGContext(data:nil,width:240*scale,height:124*scale,bitsPerComponent:8,bytesPerRow:0,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.scaleBy(x:CGFloat(scale),y:CGFloat(scale))
        ctx.setFillColor(gray:dark ? 0.18:0.96,alpha:1)
        ctx.fill(CGRect(x:0,y:0,width:240,height:124))
        ctx.setFillColor(gray:dark ? 0.78:0.21,alpha:1)
        func plus(_ x:Int,_ y:Int) {
            ctx.fill(CGRect(x:x-5,y:y-1,width:10,height:2))
            ctx.fill(CGRect(x:x-1,y:y-5,width:2,height:10))
        }
        if !empty {
            plus(23,18)
            ctx.fill(CGRect(x:46,y:17,width:10,height:2))
            if duplicate {plus(216,101)}
        }
        // A divider, an L, a T, a long line and a close glyph must not match.
        ctx.fill(CGRect(x:36,y:0,width:1,height:35))
        ctx.fill(CGRect(x:1,y:37,width:237,height:1))
        ctx.fill(CGRect(x:80,y:73,width:14,height:2))
        ctx.fill(CGRect(x:86,y:62,width:2,height:12))
        ctx.fill(CGRect(x:134,y:52,width:2,height:12))
        ctx.fill(CGRect(x:134,y:52,width:12,height:2))
        ctx.setStrokeColor(gray:dark ? 0.75:0.25,alpha:1);ctx.setLineWidth(2)
        ctx.strokeLineSegments(between:[CGPoint(x:52,y:91),CGPoint(x:63,y:102),CGPoint(x:63,y:91),CGPoint(x:52,y:102)])
        return try ImageCodec.jpeg(ctx.makeImage()!,quality:0.73)
    }
}
@MainActor func symbolChecks(_ path:String?,spoken:[String]=[]) async throws {
    for word in ["+","＋","加号","加号按钮","加號","加号图标","plus"] {
        try expect(ControlSymbol(word) == .plus,word)
    }
    for word in ["添加","Add","NSAddTemplate","plus.circle"] {try expect(ControlSymbol.plus.matches(word),"AX "+word)}
    for word in ["C++","十月","加入会议","加号键盘","加号减号","移除","-"] {
        try expect(!ControlSymbol.plus.matches(word),"not plus "+word)
    }
    for dark in [false,true] {
        for scale in [1,2,3] {
            let frame=try SymbolFixture.image(dark:dark,scale:scale)
            for sign in [ControlSymbol.plus,.minus] {
                let found=sign.options(in:frame)
                try expect(found.count==1 && abs(found[0].x*0.24-(sign == .plus ? 23:51))<1 &&
                           abs(found[0].y*0.124-106)<1,"symbol \(sign) dark=\(dark) scale=\(scale) \(found)")
            }
            let blank=try SymbolFixture.image(dark:dark,scale:scale,empty:true)
            try expect(ControlSymbol.plus.options(in:blank).isEmpty && ControlSymbol.minus.options(in:blank).isEmpty,
                       "no crosses from lines or text")
        }
    }
    var image=try SymbolFixture.image(dark:true,scale:2)
    if let path {
        image=try Data(contentsOf:URL(fileURLWithPath:path))
        let cg=CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(image as CFData,nil)!,0,nil)!
        let jpeg=try ImageCodec.jpeg(cg,quality:0.73)
        for frame in [image,jpeg] {
            let plus=ControlSymbol.plus.options(in:frame),minus=ControlSymbol.minus.options(in:frame)
            try expect(plus.count==1 && abs(plus[0].x*0.214-38)<1 && abs(plus[0].y*0.142-75)<1,"actual plus \(plus)")
            try expect(minus.count==1 && abs(minus[0].x*0.214-88)<1 && abs(minus[0].y*0.142-75.5)<1,"actual minus \(minus)")
        }
        image=jpeg
        print("PASS supplied crop and runtime JPEG, plus (38,75), minus (88,75.5)")
    }
    let suite="app.lightcue.icons."+UUID().uuidString,prefs=UserDefaults(suiteName:suite)!
    let dev=FakeDevice(),voice=FakeVoice()
    let p=Pilot(device:dev,prefs:prefs,voice:voice)
    defer {p.dismiss();prefs.removePersistentDomain(forName:suite)}
    func wait(_ label:String,_ check:()->Bool) async throws {
        let start=tick()
        while !check() && tick()-start<5 {try await Task.sleep(for:.milliseconds(8))}
        try expect(check(),label+" "+p.status+" "+p.reply)
    }
    func say(_ command:String) async throws {
        try await wait("listen"){voice.end != nil}
        let starts=voice.starts
        voice.text?(command);voice.end?(nil)
        try await wait("ready"){voice.starts>starts}
    }
    p.startListening()
    let commands=spoken.isEmpty ? ["点击加号","点击加号按钮","点一下左下角的加号","点击减号","点击＋","点击加号图标"]:spoken
    for (i,command) in commands.enumerated() {
        dev.reset();dev.controlImage=image
        let expected=(i==3 ? ControlSymbol.minus:ControlSymbol.plus).options(in:image)[0]
        try await say(command)
        try await wait("click"){!p.busy}
        try expect(dev.events==[.click] && dev.actions.first?.x==expected.x && dev.actions.first?.y==expected.y &&
                   dev.shots==1,"\(i) expected \(expected), got \(dev.actions) \(p.reply)")
    }
    dev.reset();dev.controlImage=try SymbolFixture.image(dark:false,scale:2,duplicate:true)
    try await say("点击加号")
    try await wait("two symbols"){p.choices.count==2}
    try expect(dev.actions.isEmpty,"wait for selection")
    try await say("第二个")
    try await wait("picked"){!p.busy}
    try expect(dev.events==[.click] && dev.actions[0].x!<200 && dev.shots==2,"second icon and recheck")
    dev.reset();dev.controlImage=try SymbolFixture.image(dark:true,scale:1,duplicate:true)
    try await say("点击左下角的加号")
    try await wait("corner"){!p.busy}
    try expect(dev.events==[.click] && dev.actions[0].x!<200 && dev.shots==1,"select by corner")
    dev.reset();dev.onControls={name in name=="加号" ? [.init(label:name,x:22,y:942)]:[]}
    try await say("点击 +")
    try await wait("native"){!p.busy}
    try expect(dev.events==[.click] && dev.actions.first?.x==22 && dev.shots==0,"native controls first")
    dev.reset()
    try await say("输入加号")
    try await wait("literal"){!p.busy}
    try expect(dev.typed==["加号"],"literal not rewritten")
    print("PASS icon commands, native and drawn symbols, selection, same-window recheck, corner and literal input")
}

// Draw the provided fixture in a private window. Only this window receives the event.
// No click is posted to the system and no other application is inspected.
@MainActor final class SymbolPractice:NSView {
    var picture:NSImage?
    var pressed=[String]()
    override var isFlipped:Bool {true}
    override func draw(_ dirty:NSRect){
        picture?.draw(in:bounds,from:.zero,operation:.copy,fraction:1,respectFlipped:true,hints:nil)
    }
    override func mouseDown(with event:NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        if CGRect(x:20,y:58,width:35,height:34).contains(point) {pressed.append("plus")}
        else if CGRect(x:71,y:58,width:35,height:34).contains(point) {pressed.append("minus")}
        else {pressed.append("miss")}
    }
    static func run(_ path:String,_ command:String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let rect=CGRect(x:0,y:0,width:214,height:142)
        let panel=NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:false)
        let view=SymbolPractice(frame:rect)
        view.picture=NSImage(contentsOfFile:path)
        panel.contentView=view;panel.center();panel.orderFrontRegardless()
        defer {panel.orderOut(nil)}
        view.displayIfNeeded()
        guard let rep=view.bitmapImageRepForCachingDisplay(in:rect) else {throw Problem("bitmap")}
        view.cacheDisplay(in:rect,to:rep)
        let dev=FakeDevice(),voice=FakeVoice(),suite="app.lightcue.practice."+UUID().uuidString
        let prefs=UserDefaults(suiteName:suite)!
        let pilot=Pilot(device:dev,prefs:prefs,voice:voice)
        defer {pilot.dismiss();prefs.removePersistentDomain(forName:suite)}
        dev.controlImage=try ImageCodec.jpeg(rep.cgImage!,quality:0.73)
        pilot.startListening()
        let start=tick()
        while voice.end==nil && tick()-start<2 {try await Task.sleep(for:.milliseconds(10))}
        let armed=voice.starts
        voice.text?(command);voice.end?(nil)
        while (voice.starts==armed || pilot.busy) && tick()-start<4 {try await Task.sleep(for:.milliseconds(8))}
        guard dev.events==[.click],let click=dev.actions.first else {throw Problem("symbol action "+pilot.reply)}
        let hit=click.point(rect)
        guard let event=NSEvent.mouseEvent(with:.leftMouseDown,location:view.convert(hit,to:nil),modifierFlags:[],
            timestamp:tick(),windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)
        else {throw Problem("mouse event")}
        panel.sendEvent(event)
        try expect(view.pressed==["plus"],"expected only plus; got \(view.pressed)")
        print("PASS AppKit fixture, click",hit,"plus=1 minus=0",millis(start),"ms after transcript")
    }
}

