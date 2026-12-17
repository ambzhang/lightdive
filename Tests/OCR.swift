import AppKit
import Foundation
import CoreText

#if !LOCAL_TESTS
@main
#endif
struct OCRCheck {
    static func rosterImage()throws->Data {
        let layer=CGContext(data:nil,width:2000,height:1400,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        layer.setFillColor(red:1,green:1,blue:1,alpha:1)
        layer.fill(CGRect(x:0,y:0,width:2000,height:1400))
        for (value,x,y,size) in [("搜索或提问",90,51,18),("测试甲",128,128,18),("12:20",280,128,15),("测试乙发来视频",128,153,15),("测试丙",128,206,18),("11:32",280,206,15),("这是一条预览",128,231,15),("聊天中的视频",455,205,18)] {
            let label=NSAttributedString(string:value,attributes:[.font:NSFont.systemFont(ofSize:CGFloat(2*size)),.foregroundColor:NSColor.black])
            layer.textPosition=CGPoint(x:x*2,y:1400-y*2)
            CTLineDraw(CTLineCreateWithAttributedString(label),layer)
        }
        return try ImageCodec.jpeg(layer.makeImage()!,quality:0.86)
    }
    #if LOCAL_TESTS
    @MainActor static func learnTitles() async throws {
        guard let folder=SpeechPack.location else {return}
        let suite="app.lightcue.ocr.words."+UUID().uuidString
        let prefs=UserDefaults(suiteName:suite)!
        defer {prefs.removePersistentDomain(forName:suite)}
        let device=FakeDevice(),voice=OfflineSpeech()
        let pilot=Pilot(device:device,prefs:prefs,voice:voice)
        defer {pilot.dismiss()}
        device.controlImage=try rosterImage()
        func read(_ command:String) async throws {
            let shots=device.shots
            pilot.draft=command
            pilot.submit()
            let start=tick()
            while pilot.busy && tick()-start<12 {try await Task.sleep(for:.milliseconds(25))}
            try expect(!pilot.busy && !pilot.error && device.shots==shots+1,"one OCR pass per screen command")
        }
        try await read("本机读屏")
        try expect(pilot.contactWords.names.isEmpty,"similar layout in a non-chat window")
        device.visibleChat=true
        try await read("本机读屏")
        let expected=["测试甲","测试丙"]
        try expect(ContactVocabulary(prefs).names==expected,"OCR learns just titles on this Mac")
        try expect(voice.vocabulary.get().contacts==expected.sorted(),"speech snapshot updates without a restart")
        let table=try HotwordTable(folder:folder)
        let graph=table.graph(voice.vocabulary.get())
        try expect(expected.allSatisfy{word in table.tokens(word).map{graph.contains($0+" :1.8")} ?? false},"model has both title boosts")
        pilot.removeContactWord(nil)
        pilot.setContactLearning(false)
        try await read("本机查找测试甲")
        try expect(ContactVocabulary(prefs).names.isEmpty,"paused screen reads do not collect")
        pilot.setContactLearning(true)
        try await read("本机查找测试甲")
        try expect(ContactVocabulary(prefs).names==expected,"lookup learns both visible titles, no previews")
        print("PASS Vision → chat context → persisted local vocabulary → X-ASR tokens, off/on and one capture")
    }
    #endif
    static func main() throws {
        let g=CGContext(data:nil,width:960,height:420,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        g.setFillColor(red:1,green:1,blue:1,alpha:1)
        g.fill(CGRect(x:0,y:0,width:960,height:420))
        g.setFillColor(red:0.1,green:0.15,blue:0.2,alpha:1)
        let text=NSAttributedString(string:"LightCue    保存文档",attributes:[.font:NSFont.systemFont(ofSize:60,weight:.semibold),.foregroundColor:NSColor.black])
        let line=CTLineCreateWithAttributedString(text)
        g.textPosition=CGPoint(x:160,y:142)
        CTLineDraw(line,g)
        let data=try ImageCodec.jpeg(g.makeImage()!,quality:0.85)
        do {
            let start=tick()
            let out=try Reader.recognize(data,"保存")
            guard let a=out.mark,let x=a.x,let y=a.y,x>400,x<740,y>520,y<740 else {throw Problem("Incorrect location")}
            print("PASS  local Vision OCR synthetic label, x=\(Int(x)) y=\(Int(y)) time=\(millis(start)) ms")
            g.textPosition=CGPoint(x:160,y:310)
            CTLineDraw(line,g)
            let pair=try ImageCodec.jpeg(g.makeImage()!,quality:0.90)
            let matches=try Reader.recognize(pair,"保存").options
            guard matches.count==2,matches[0].y<matches[1].y else {throw Problem("Missing ordered OCR choices")}
            print("PASS  two OCR results ordered top to bottom")
            g.setFillColor(red:1,green:1,blue:1,alpha:1)
            g.fill(CGRect(x:0,y:0,width:960,height:420))
            for (s,x,y,pt) in [("陈鑫",104,325,42),("陈熙",104,167,42),("张三",104,101,28),("其他窗口",568,328,42)] {
                let str=NSAttributedString(string:s,attributes:[.font:NSFont.systemFont(ofSize:CGFloat(pt)),.foregroundColor:NSColor.black])
                g.textPosition=CGPoint(x:x,y:y)
                CTLineDraw(CTLineCreateWithAttributedString(str),g)
            }
            let scene=Scene(frame:CGRect(x:0,y:0,width:960,height:420),pid:1,name:"模拟",bundle:DirectMessage.weChatID,id:1)
            let rows=[ChatSurface.Row(name:"陈鑫",rect:CGRect(x:0,y:20,width:380,height:140)),.init(name:"陈熙",rect:CGRect(x:0,y:180,width:380,height:150))]
            var native=ChatSurface()
            native.sidebar=CGRect(x:0,y:0,width:380,height:420)
            native.rows=rows
            let all=try ChatVision.lines(ImageCodec.jpeg(g.makeImage()!,quality:0.95),scene,sidebarOnly:false)
            let names=Delivery(message:.init(recipient:"陈熙",body:"练习"),bundle:scene.bundle)
            let found=ChatVision.windowPeople(all,frame:scene.frame,known:native,flow:names)
            guard all.contains(where:{$0.text.contains("其他窗口")}),Set(found.map{$0.name})==Set(["陈鑫","陈熙"]) else {throw Problem("full window and anchored titles")}
            print("PASS  full window OCR, two AX titles without preview or unrelated text")
            g.setFillColor(red:1,green:1,blue:1,alpha:1)
            g.fill(CGRect(x:0,y:0,width:960,height:420))
            for (s,y) in [("搜索",306),("清空搜索记录",105)] {
                let label=NSAttributedString(string:s,attributes:[.font:NSFont.systemFont(ofSize:48),.foregroundColor:NSColor.black])
                g.textPosition=CGPoint(x:88,y:CGFloat(y))
                CTLineDraw(CTLineCreateWithAttributedString(label),g)
            }
            let search=try Reader.searchLabels(ImageCodec.jpeg(g.makeImage()!,quality:0.95))
            guard search.count==1,search[0].y<450 else {throw Problem("Search OCR selected unrelated text")}
            print("PASS  local Vision OCR finds only the search entrance")
            let image=try rosterImage()
            let target=Scene(frame:CGRect(x:-1040,y:30,width:1000,height:700),pid:7,name:"模拟",bundle:"fixture.ding",id:44)
            let marks=try ChatVision.lines(image,target,sidebarOnly:false)
            guard let panel=ChatVision.roster(marks,frame:target.frame),panel.rows.map({$0.name})==["测试甲","测试丙"] else {
                for v in marks {print(v.text,v.rect)}
                throw Problem("cannot locate synthetic panel")
            }
            let fullRows=ChatVision.windowPeople(marks,frame:target.frame,known:nil,flow:names)
            guard fullRows.map({$0.name})==["测试甲","测试丙"] else {throw Problem("whole window without AX")}
            guard panel.rows[0].rect.midX < -825,abs(panel.rows[0].rect.midY-150)<8 else {throw Problem("window projection")}
            print("PASS Vision → two synthetic rows on offset display without any AX controls")
        } catch {print(error.localizedDescription);exit(1)}
    }
}

#if LOCAL_TESTS
/// A self-contained practice window. It receives in-process NSEvents only.
/// There are no global inputs, external windows or messaging services.
@MainActor final class ConversationPractice:NSView {
    var opened=false,editing=false,submitted=0
    var body="",unexpected=0
    override var isFlipped:Bool {true}
    override var acceptsFirstResponder:Bool {true}
    override func draw(_ dirty:NSRect) {
        NSColor.white.setFill();bounds.fill()
        NSColor(white:0.955,alpha:1).setFill()
        CGRect(x:0,y:0,width:345,height:700).fill()
        func text(_ t:String,_ x:Int,_ y:Int,_ size:CGFloat=18) {
            (t as NSString).draw(at:CGPoint(x:x,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:size),.foregroundColor:NSColor.black])
        }
        text("搜索或提问",90,32)
        text("测试甲",128,110);text("12:20",280,112,15)
        text("测试乙发来视频",128,136,15)
        text("测试丙",128,188);text("11:32",280,190,15)
        text("这是一条预览",128,214,15)
        text(opened ? "测试甲":"测试丙",378,39)
        text("本机练习窗口",760,39)
        NSColor(white:0.90,alpha:1).setFill();CGRect(x:418,y:175,width:420,height:198).fill()
        text("视频",550,250)
        NSColor(white:0.96,alpha:1).setFill();CGRect(x:366,y:535,width:615,height:150).fill()
        text(body.isEmpty ? "输入消息":body,386,565)
        text("发送",890,642)
    }
    override func mouseDown(with event:NSEvent) {
        let p=convert(event.locationInWindow,from:nil)
        if CGRect(x:76,y:93,width:263,height:70).contains(p) {opened=true}
        else if opened,CGRect(x:370,y:545,width:505,height:68).contains(p) {editing=true;window?.makeFirstResponder(self)}
        else if opened,editing,body=="你好",CGRect(x:875,y:625,width:112,height:58).contains(p) {submitted+=1;body=""}
        else {unexpected+=1}
        needsDisplay=true
    }
    override func keyDown(with event:NSEvent) {
        if editing,opened,let text=event.characters {body+=text} else {unexpected+=1}
        needsDisplay=true
    }
    static func run() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        try exercise(named:false)
        try exercise(named:true)
    }
    static func exercise(named:Bool) throws {
        let rect=CGRect(x:0,y:0,width:1000,height:700)
        let panel=NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:false)
        let view=ConversationPractice(frame:rect)
        panel.contentView=view
        panel.center();panel.orderFrontRegardless()
        defer {panel.orderOut(nil)}
        let scene=Scene(frame:rect,pid:getpid(),name:"轻指本机练习",bundle:"fixture.local",id:8)
        var flow=Delivery(message:DirectMessage.parse("给第一个对话发消息说你好")!,bundle:scene.bundle)
        if named {
            flow=Delivery(message:.init(recipient:"测式甲",body:"你好"),bundle:scene.bundle)
            flow.selectVisible(.init(name:"测试甲",rect:CGRect(x:120,y:240,width:70,height:21)))
            flow.choiceNumber=1
        }
        func read() throws->ChatSurface {
            view.displayIfNeeded()
            guard let rep=view.bitmapImageRepForCachingDisplay(in:rect) else {throw Problem("test bitmap")}
            view.cacheDisplay(in:rect,to:rep)
            let image=try ImageCodec.jpeg(rep.cgImage!,quality:0.80)
            guard let surface=try ChatVision.surface(image,scene:scene,flow:flow,known:nil) else {
                for word in try ChatVision.lines(image,scene,sidebarOnly:flow.stage == .list) {print(word.text,word.rect)}
                throw Problem("window recognition failed at "+flow.stage.title)
            }
            return surface
        }
        for _ in 0..<6 {
            var surface=try read()
            // The test window has no scroll range.
            surface.atTop=true
            guard var obs=surface.observation(for:flow,in:scene) else {throw Problem("no observation")}
            obs.visual=true
            guard case .actions(let actions,let next)=try flow.evaluate(obs,scene:scene) else {throw Problem("no action")}
            for action in actions {
                var check=try read();check.atTop=true
                guard ChatVision.confirms(action,flow:flow,scene:scene,fresh:check) else {throw Problem("moved test target")}
                if action.action == .click {
                    let point=view.convert(action.point(rect),to:nil)
                    let event=NSEvent.mouseEvent(with:.leftMouseDown,location:point,modifierFlags:[],timestamp:tick(),windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
                    panel.sendEvent(event)
                } else if action.action == .type,let value=action.value {
                    let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:tick(),windowNumber:panel.windowNumber,context:nil,characters:value,charactersIgnoringModifiers:value,isARepeat:false,keyCode:0)!
                    panel.sendEvent(event)
                } else {throw Problem("unexpected action")}
            }
            print("practice",flow.stage.title,"opened",view.opened,"editing",view.editing,"typed",view.body.count,"submissions",view.submitted)
            flow.stage=next
            if next == .verify {break}
        }
        guard view.opened,view.editing,view.submitted==1,view.unexpected==0 else {throw Problem("practice events incorrect")}
        print("PASS AppKit practice window,",named ? "relocated named candidate":"first row",", input and one local submit, no video hits")
    }
}
#endif
