import AppKit
import Carbon.HIToolbox

enum Local {
    static let marker = ["标记鼠标","标注鼠标","指向鼠标","圈出鼠标","鼠标在哪","演示标注"]
    static func phrase(_ input:String) -> String {
        var text=input.trim.trimmingCharacters(in:CharacterSet(charactersIn:"。！？!?，,"))
        for group in [["然后","接着","之后","并且","并","再"],["请帮我","麻烦帮我","帮我","麻烦","请"]] {
            if let s=group.first(where:text.hasPrefix) {text=String(text.dropFirst(s.count)).trim}
        }
        return text
    }
    static func namedControl(_ input:String) -> (Kind,String)? {
        let t=phrase(input)
        guard let verb=["帮我点击","轻点一下","轻点","选择一下","选择","选中","按一下","右键点击","右击","圈出","标注","双击","点击一下","点击","单击","点一下","点开","指出","指向","点"].first(where:t.hasPrefix) else {return nil}
        var name=String(t.dropFirst(verb.count).drop(while:{"，,。 ".contains($0)})).trim
        if name.hasSuffix("按钮") && name.count>2 {name=String(name.dropLast(2)).trim}
        name=name.trimmingCharacters(in:CharacterSet(charactersIn:"「」“”\""))
        guard !name.isEmpty else {return nil}
        let kind:Kind
        if verb=="双击" {kind = .doubleClick}
        else if verb.hasPrefix("右") {kind = .rightClick}
        else if ["标注","圈出","指出","指向"].contains(verb) {kind = .point}
        else {kind = .click}
        return (kind,name)
    }
    static func match(_ input:String,scene:Scene?) -> Action? {
        let command = phrase(input)
        switch command {
        case "上一页","向上翻一页","往上翻一页":return Action(action:.key,value:"pageup")
        case "下一页","向下翻一页","往下翻一页":return Action(action:.key,value:"pagedown")
        case "往下滑一下","向下滑一下","往上滑一下","向上滑一下","往下滑","向下滑","向下滑动","往下滑动","往下滚","向下滚","下滑","往上滑","向上滑","向上滑动","往上滑动","往上滚","向上滚","上滑","往下滚动","向下滚动","下滚","往下翻","下翻一页","向下翻页","向上滚动","往上滚动","上滚","往上翻","上翻一页","向上翻页":
            return Action(action:.scroll,x:500,y:500,dy:command.contains("下") ? 550 : -550)
        default: break
        }
        for prefix in ["输入 ","输入：","输入:"] where input.hasPrefix(prefix) {
            return Action(action:.type,value:String(input.dropFirst(prefix.count)))
        }
        let keys = ["回车":"return","空格":"space","退出键":"escape","撤销":"cmd+z","查找":"cmd+f","全选":"cmd+a","复制":"cmd+c","新建标签页":"cmd+t","放大":"cmd+plus","缩小":"cmd+minus"]
        if command.hasPrefix("按下") {
            let name = String(command.dropFirst(2)).trim.lowercased()
            let k=keys[name] ?? name
            if KeyStroke.parse(k) != nil {return Action(action:.key,value:k)}
        }
        if let scene,let (kind,name)=namedControl(input) {
            if let p = Controls.find(name,in:scene) {
                let r = scene.frame
                return Action(action:kind,
                              text:name,x:(p.x-r.minX)*1000/r.width,y:(p.y-r.minY)*1000/r.height)
            }
        }
        return nil
    }
}
@MainActor enum Input {
    static let tag:Int64 = 0x4C435545
    static func post(_ e:CGEvent?,flags:CGEventFlags = []) throws {
        guard let e else { throw Problem("无法创建系统输入事件。") }
        e.flags = flags
        e.setIntegerValueField(.eventSourceUserData,value:tag)
        e.post(tap:.cghidEventTap)
    }
    static func mouse(_ kind:CGEventType,_ point:CGPoint,_ n:Int64=1,_ right:Bool=false) throws {
        let e = CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:point,mouseButton:right ? .right : .left)
        e?.setIntegerValueField(.mouseEventClickState,value:n)
        try post(e)
    }
    static func keyboard(_ code:UInt16,_ flags:CGEventFlags = [],_ units:[UInt16] = []) throws {
        for down in [true,false] {
            let e = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
            if !units.isEmpty { e?.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units) }
            try post(e,flags:flags)
        }
    }
    static func check(_ scene:Scene) throws {
        try Task.checkCancellation()
        guard Access.control else { throw Problem("请先在设置中允许辅助功能。") }
        guard Desktop.valid(scene) else {throw Problem("目标窗口已切换。")}
    }
    static func destination(_ a:Action,_ s:Scene,hit:(CGPoint,Scene)->Desktop.Hit) -> Desktop.Hit {
        guard a.action.positioned else {return .target}
        let first=hit(a.point(s.frame),s)
        if first == .target && a.action == .drag {return hit(a.point(s.frame,end:true),s)}
        return first
    }
    static func run(_ a:Action,_ s:Scene,afterHitWait:(() async throws->Bool)?=nil) async throws {
        try a.validate()
        try Task.checkCancellation()
        if a.action == .open {try await Desktop.open(a.value ?? ""); return}
        try check(s)
        let p = a.point(s.frame), end = a.point(s.frame,end:true)
        var receiver=destination(a,s,hit:Desktop.hit)
        if receiver == .ownPanel || receiver == .unknown {
            // Wait for the HUD to disappear before any input is posted.
            try await Task.sleep(for:.milliseconds(75))
            try check(s)
            receiver=destination(a,s,hit:Desktop.hit)
            if receiver == .target,let afterHitWait {
                if try await afterHitWait() {return}
                try Task.checkCancellation()
                try check(s)
                receiver=destination(a,s,hit:Desktop.hit)
            }
        }
        guard receiver == .target else {throw Problem(receiver.explanation(s)+"未执行"+a.action.label+"。")}
        switch a.action {
        case .scroll:
            let distance = a.dy!
            let delta = distance == Int.min ? Int.max : -distance
            let scroll = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:Int32(clamping:delta),wheel2:0,wheel3:0)
            scroll?.location = p
            scroll?.setIntegerValueField(.scrollWheelEventPointDeltaAxis1,value:Int64(delta))
            try post(scroll)
        case .move: try mouse(.mouseMoved,p)
        case .doubleClick,.click,.rightClick:
            let right = a.action == .rightClick
            let count:Int64 = a.action == .doubleClick ? 2 : 1
            for n in 1...count {
                if n>1 {
                    try await Task.sleep(for:.milliseconds(52))
                    try check(s)
                    let next=Desktop.hit(p,belongsTo:s)
                    guard next == .target else {throw Problem(next.explanation(s)+"未执行第二次点击。")}
                }
                try mouse(right ? .rightMouseDown : .leftMouseDown,p,n,right)
                try mouse(right ? .rightMouseUp : .leftMouseUp,p,n,right)
            }
        case .drag:
            var current = p
            try mouse(.leftMouseDown,p)
            defer {try? mouse(.leftMouseUp,current)}
            for i in 1...18 {
                try await Task.sleep(for:.milliseconds(14))
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == s.pid else {throw Problem("拖动已停止。")}
                let t = CGFloat(i)/18
                current = CGPoint(x:p.x+(end.x-p.x)*t,y:p.y+(end.y-p.y)*t)
                try mouse(.leftMouseDragged,current)
            }
        case .type:
            var chunk:[UInt16] = []
            for ch in a.value!.unicodeScalars {
                let part = String(ch).utf16
                if chunk.count+part.count>20 {
                    try keyboard(0,[],chunk); chunk.removeAll()
                    try await Task.sleep(for:.milliseconds(12)); try check(s)
                }
                chunk.append(contentsOf:part)
            }
            try keyboard(0,[],chunk)
        case .key:
            guard let key=KeyStroke.parse(a.value!) else {throw Problem("没认出这个按键组合。")}
            try keyboard(key.code,key.flags)
        default: throw Problem("无效的输入动作。")
        }
    }
}

final class Hotkeys {
    private var handler: EventHandlerRef?
    private var registrations:[EventHotKeyRef] = []
    var onPress: (UInt32)->Void = {_ in}
    static let options = [NSLocalizedString("⌃⌥ 空格",comment:"Shortcut"),"⌃⌥ J","⌃⌥ K","⌃⌥ L","⌃⌥ /"]
    static var chosen:Int {min(options.count-1,max(0,UserDefaults.standard.integer(forKey:"summon")))}
    static var label:String {options[chosen]}
    @discardableResult func install() -> Bool {
        for item in registrations {UnregisterEventHotKey(item)}
        registrations.removeAll()
        if let handler {RemoveEventHandler(handler);self.handler=nil}
        var type = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _,event,ctx in
            guard let event,let ctx else {return OSStatus(eventNotHandledErr)}
            var hot = EventHotKeyID()
            let rc = GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&hot)
            guard rc == noErr,hot.signature == 0x4C435545 else {return OSStatus(eventNotHandledErr)}
            let keys = Unmanaged<Hotkeys>.fromOpaque(ctx).takeUnretainedValue()
            keys.onPress(hot.id)
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)
        guard result == noErr else {return false}
        let main = [kVK_Space,kVK_ANSI_J,kVK_ANSI_K,kVK_ANSI_L,kVK_ANSI_Slash][Self.chosen]
        for (i,code) in [main,kVK_ANSI_Period,kVK_ANSI_M].enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature:0x4C435545,id:UInt32(i))
            if RegisterEventHotKey(UInt32(code),UInt32(controlKey | optionKey),id,GetApplicationEventTarget(),0,&ref)==noErr,let ref {registrations.append(ref)}
        }
        return registrations.count == 3
    }
    deinit {for ref in registrations {UnregisterEventHotKey(ref)}; if let handler {RemoveEventHandler(handler)}}
}

struct EscapePair {
    private var last:TimeInterval?
    mutating func press(escape:Bool,repeating:Bool=false,at time:TimeInterval)->Bool {
        guard !repeating else {return false}
        guard escape else {last=nil;return false}
        if let last,time>last,time-last<=0.55 {self.last=nil;return true}
        last=time
        return false
    }
}

extension SpeakKey {
    func held(_ event:NSEvent)->Bool? {
        switch self {
        case .f8:
            guard event.type == .keyDown || event.type == .keyUp,event.keyCode==kVK_F8,!event.isARepeat else {return nil}
            return event.type == .keyDown
        case .right:
            guard event.type == .flagsChanged,event.keyCode==kVK_RightControl else {return nil}
            return event.modifierFlags.contains(.control)
        case .pair:
            guard event.type == .flagsChanged else {return nil}
            return event.modifierFlags.intersection([.control,.option,.command,.shift]) == [.control,.option]
        case .back,.forward:
            guard event.type == .otherMouseDown || event.type == .otherMouseUp,
                  event.buttonNumber==(self == .back ? 3:4) else {return nil}
            return event.type == .otherMouseDown
        }
    }
}
/// Passive monitors leave the event with the foreground application.
@MainActor final class ListenShortcut {
    private var monitors=[Any]()
    private var pair=EscapePair()
    private func observe(_ event:NSEvent,_ pilot:Pilot) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Input.tag else {return}
        if pilot.online.push,let held=(pilot.online.speakKey ?? .f8).held(event) {
            pilot.push(held);return
        }
        if event.type != .keyDown {return}
        if Int(event.keyCode)==pilot.online.behavior.acceptKey,pilot.pending != nil,!event.isARepeat,
           event.modifierFlags.intersection([.control,.option,.command,.shift]) == [.control,.option,.shift] {
            pilot.decide(true);return
        }
        if Int(event.keyCode)==pilot.online.behavior.pauseKey,event.modifierFlags.intersection([.control,.option,.command,.shift]) == [.control,.option,.shift] {
            if !event.isARepeat {pilot.toggleTaskPause()}
            return
        }
        let plain=event.modifierFlags.intersection([.option,.command,.control,.shift]).isEmpty
        if pair.press(escape:(pilot.listening || pilot.activeCloud) && plain && event.keyCode==kVK_Escape,
                      repeating:event.isARepeat,at:event.timestamp) {if pilot.activeCloud {pilot.stop()} else {pilot.pauseDictation()}}
    }
    func install(for pilot:Pilot) {
        remove()
        if let manual=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown,.keyDown,.scrollWheel],handler:{ [weak pilot] event in
            guard let cg=event.cgEvent,cg.getIntegerValueField(.eventSourceUserData) != Input.tag,
                  cg.getIntegerValueField(.eventSourceUnixProcessID) != Int64(Desktop.myPID) else {return}
            MainActor.assumeIsolated {
                if pilot?.online.push==true,(pilot?.online.speakKey ?? .f8).held(event) != nil {return}
                if event.type == .keyDown,let pilot,[pilot.online.behavior.pauseKey,pilot.online.behavior.acceptKey].contains(Int(event.keyCode)),event.modifierFlags.contains([.control,.option,.shift]) {return}
                pilot?.manualInput()
            }
        }) {monitors.append(manual)}
        let keys:NSEvent.EventTypeMask=[.keyDown,.keyUp,.flagsChanged,.otherMouseDown,.otherMouseUp]
        if let global=NSEvent.addGlobalMonitorForEvents(matching:keys,handler:{ [weak self,weak pilot] e in
            MainActor.assumeIsolated {if let pilot {self?.observe(e,pilot)}}
        }) {monitors.append(global)}
        if let local=NSEvent.addLocalMonitorForEvents(matching:keys,handler:{[weak self,weak pilot] e in
            MainActor.assumeIsolated {if let pilot {self?.observe(e,pilot)}}
            return e
        }) {monitors.append(local)}
    }
    func remove() {monitors.forEach{NSEvent.removeMonitor($0)};monitors=[];pair=EscapePair()}
}
