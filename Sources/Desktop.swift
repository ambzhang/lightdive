import AppKit
import ScreenCaptureKit
import ApplicationServices
import ImageIO
import UniformTypeIdentifiers

enum Access {
    static var screen: Bool { CGPreflightScreenCaptureAccess() }
    static var control: Bool { AXIsProcessTrusted() }
    static func pane(_ name: String) {
        if let u = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+name) {
            NSWorkspace.shared.open(u)
        }
    }
    static func requestScreen() {
        if screen || !CGRequestScreenCaptureAccess() { pane("ScreenCapture") }
    }
    static func requestAX() {
        if control { pane("Accessibility"); return }
        let options = ["AXTrustedCheckOptionPrompt":true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}
struct Scene {
    var frame: CGRect
    var pid: pid_t
    var name: String
    var bundle: String
    var id: CGWindowID?
    var background=false
    var summary: String { "\(name), \(Int(frame.width)) × \(Int(frame.height)) logical points" }
    var systemSettings:Bool {bundle.lowercased()==SystemPage.bundle}
}
enum Desktop {
    static var mouse: CGPoint { CGEvent(source:nil)?.location ?? .zero }
    static var myPID: pid_t { ProcessInfo.processInfo.processIdentifier }
    static func matchesApp(_ a:NSRunningApplication, _ name:String) -> Bool {
        a.localizedName?.lowercased() == name || a.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() == name
    }
    static func front() throws -> NSRunningApplication {
        guard let app = NSWorkspace.shared.frontmostApplication,app.processIdentifier != myPID else { throw Problem("请先切到要操作的应用，再按 \(Hotkeys.label) 唤起轻指。") }
        return app
    }
    static func display(_ at: CGPoint) -> CGDirectDisplayID {
        var d: CGDirectDisplayID = 0, n:UInt32 = 0
        if CGGetDisplaysWithPoint(at,1,&d,&n) == .success && n > 0 { return d }
        return CGMainDisplayID()
    }
    static func info() -> [[String:Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]]) ?? []
    }
    static func rect(_ item:[String:Any]) -> CGRect? {
        guard let b = item[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation:b)
    }
    static func window(_ pid:pid_t) -> (CGWindowID,CGRect)? {
        for w in info() {
            guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let frame = rect(w),frame.width >= 60,frame.height >= 40 else { continue }
            return (id,frame)
        }
        return nil
    }
    static func scene() throws -> Scene {
        let a = try front()
        let pid = a.processIdentifier
        var current = Scene(frame:.zero,pid:pid,name:a.localizedName ?? "前台应用",bundle:a.bundleIdentifier ?? "",id:nil)
        guard let win = window(pid) else { throw Problem("「\(current.name)」尚未显示可操作的窗口。") }
        current.id = win.0; current.frame = win.1
        return current
    }
    static func valid(_ s: Scene) -> Bool {
        if s.background {return WindowMouse.current(s)}
        guard let a = NSWorkspace.shared.frontmostApplication, a.processIdentifier == s.pid, !a.isTerminated else { return false }
        if let id = s.id {
            guard let w = window(s.pid),w.0 == id else { return false }
            return abs(w.1.minX-s.frame.minX) < 2 && abs(w.1.minY-s.frame.minY) < 2 && abs(w.1.width-s.frame.width) < 2 && abs(w.1.height-s.frame.height) < 2
        }
        return true
    }
    enum Hit:Equatable {
        case target, outside, unknown, ownPanel, sibling, otherApp(String)

        func explanation(_ scene:Scene) -> String {
            switch self {
            case .target: return ""
            case .outside: return "操作位置超出屏幕范围。"
            case .unknown: return "系统暂时无法确定鼠标指向的窗口。"
            case .ownPanel: return "轻指悬浮窗挡住了操作位置。"
            case .sibling: return "「\(scene.name)」的另一个窗口挡住了操作位置。"
            case .otherApp(let name): return "「\(name)」挡住了「\(scene.name)」的操作位置。"
            }
        }
    }

    // A bounding box may be transparent or ignore input. Resolve the actual mouse-down
    // receiver first. Never search below an interactive window to reach the target.
    @MainActor static func hit(_ p:CGPoint, belongsTo scene:Scene) -> Hit {
        guard CGDisplayBounds(display(p)).contains(p) else {return .outside}
        let number=NSWindow.windowNumber(at:Ink.appKit(p),belowWindowWithWindowNumber:0)
        return classify(number,scene:scene,windows:info())
    }

    static func classify(_ number:Int,scene:Scene,windows:@autoclosure ()->[[String:Any]]) -> Hit {
        guard let id=CGWindowID(exactly:number),id != kCGNullWindowID else {return .unknown}
        // Input.check already verified this exact window and owner. No second
        // enumeration is needed in the common case.
        if scene.id==id {return .target}
        guard let w=windows().first(where:{($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value==id}),
              let pid=(w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else {return .unknown}
        if pid==myPID {return .ownPanel}
        guard pid==scene.pid else {
            let app=(w[kCGWindowOwnerName as String] as? String)?.trim ?? ""
            return .otherApp(app.isEmpty ? "其他应用" : app)
        }
        // Preserve the existing allowance for auxiliary panels of the target app.
        guard let layer=w[kCGWindowLayer as String] as? Int,layer>=0,layer<1000 else {return .unknown}
        return scene.id==nil || layer>0 ? .target : .sibling
    }
    static let aliases = ["访达":"com.apple.finder","finder":"com.apple.finder","备忘录":"com.apple.Notes",
                       "终端":"com.apple.Terminal","终端机":"com.apple.Terminal","terminal":"com.apple.Terminal",
                       "iterm":"com.googlecode.iterm2","iterm2":"com.googlecode.iterm2","快捷指令":"com.apple.shortcuts",
                       "脚本编辑器":"com.apple.ScriptEditor2","自动操作":"com.apple.Automator","钥匙串访问":"com.apple.keychainaccess",
                       "计算器":"com.apple.calculator","日历":"com.apple.iCal","文本编辑":"com.apple.TextEdit",
                       "预览":"com.apple.Preview","邮件":"com.apple.mail","音乐":"com.apple.Music",
                       "提醒事项":"com.apple.reminders","系统设置":SystemPage.bundle,"系统偏好设置":SystemPage.bundle,"系统设定":SystemPage.bundle,"system settings":SystemPage.bundle,"system preferences":SystemPage.bundle,"照片":"com.apple.Photos",
                       "微信":DirectMessage.weChatID,"钉钉":"com.alibaba.DingTalkMac","dingtalk":"com.alibaba.DingTalkMac","信息":"com.apple.MobileSMS","飞书":"com.electron.lark"]
    static let appDirectories = ["/Applications","/System/Applications","/System/Applications/Utilities",NSHomeDirectory()+"/Applications"]
    private static let installed:[String:URL] = {
        var entries=[String:URL]()
        for base in appDirectories {
            let list=(try? FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:base),includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []
            for url in list where url.pathExtension.lowercased()=="app" {
                let file=url.deletingPathExtension().lastPathComponent
                let title=FileManager.default.displayName(atPath:url.path)
                let display=title.lowercased().hasSuffix(".app") ? String(title.dropLast(4)):title
                for name in [file,display] where !name.isEmpty && entries[name]==nil {entries[name]=url}
            }
        }
        return entries
    }()
    static let installedNames=Array(installed.keys)
    static let webScheme=URL(string:"https://example.invalid/")!
    // A URL handler can also be a link dispatcher. Combine Launch Services
    // with bundle declarations, even when an index is unavailable at startup.
    static let browsers:[URL] = {
        let workspace=NSWorkspace.shared
        let registered=Set(workspace.urlsForApplications(toOpen:webScheme))
        let preferred=workspace.urlForApplication(toOpen:webScheme)
        var result=[String:URL]()
        for url in registered.union(installed.values) {
            guard let bundle=Bundle(url:url),let id=bundle.bundleIdentifier else {continue}
            let types=bundle.object(forInfoDictionaryKey:"CFBundleURLTypes") as? [[String:Any]] ?? []
            let schemes=Set(types.flatMap{$0["CFBundleURLSchemes"] as? [String] ?? []})
            guard registered.contains(url) || schemes.isSuperset(of:["http","https"]) else {continue}
            let docs=bundle.object(forInfoDictionaryKey:"CFBundleDocumentTypes") as? [[String:Any]] ?? []
            let rendersHTML=docs.contains{ doc in
                (doc["LSItemContentTypes"] as? [String] ?? []).contains("public.html") ||
                (doc["CFBundleTypeExtensions"] as? [String] ?? []).contains("html")
            }
            if rendersHTML || preferred==url {result[id]=url}
        }
        return Array(result.values)
    }()
    static let browserIDs=Set(browsers.compactMap{Bundle(url:$0)?.bundleIdentifier})
    static let browserNames=browsers.map{$0.deletingPathExtension().lastPathComponent}
    static func names()->[String] {
        let active=NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && $0.processIdentifier != myPID}.compactMap{$0.localizedName}
        return Array(Set(Array(aliases.keys)+active+installedNames))
    }
    static func appURL(_ raw:String) -> URL? {
        let name=raw.trim
        if name.hasPrefix("/") || name.hasPrefix("~/") || name.hasPrefix("file:") {
            let path=(name as NSString).expandingTildeInPath
            let url=name.hasPrefix("file:") ? URL(string:name) : URL(fileURLWithPath:path)
            if let url,url.isFileURL,url.pathExtension.lowercased()=="app",Bundle(url:url)?.bundleIdentifier != nil {return url}
            return nil
        }
        let key = ApplicationSearch.key(name) == "terminal" ? "terminal" : name.lowercased()
        if SystemPage.names.contains(ApplicationSearch.key(key)) || key=="设置" {
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier:SystemPage.bundle)
        }
        if key=="浏览器" {return NSWorkspace.shared.urlForApplication(toOpen:webScheme)}
        if let url=installed[name],FileManager.default.fileExists(atPath:url.path) {return url}
        if let url=browsers.first(where:{$0.deletingPathExtension().lastPathComponent.lowercased()==key}),
           FileManager.default.fileExists(atPath:url.path) {return url}
        if let bid = aliases[key],let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bid) {return u}
        if let u = NSWorkspace.shared.runningApplications.first(where:{matchesApp($0,key)})?.bundleURL {return u}
        let fileName = key == "钉钉" ? "dingtalk" : key
        for path in appDirectories {
            let list = (try? FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:path),includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []
            if let u = list.first(where: { $0.pathExtension == "app" && $0.deletingPathExtension().lastPathComponent.lowercased() == fileName }) {return u}
        }
        return nil
    }
    @MainActor static func open(_ name: String,indexed:ApplicationSearch.Entry?=nil) async throws {
        guard let u = appURL(name) ?? indexed?.url, let bid = Bundle(url:u)?.bundleIdentifier, bid != Bundle.main.bundleIdentifier else {
            throw Problem("没有找到可打开的应用「\(name)」。")
        }
        try await withCheckedThrowingContinuation { (reply:CheckedContinuation<Void,Error>) in
            let config=NSWorkspace.OpenConfiguration()
            config.activates=true
            NSWorkspace.shared.openApplication(at:u,configuration:config) { app,error in
                if let error {reply.resume(throwing:error)}
                else if let app {
                    if app.isHidden {_ = app.unhide()}
                    if !app.isActive {_ = app.activate(options:[])}
                    reply.resume()
                }
                else {reply.resume(throwing:Problem("打开应用失败。"))}
            }
        }
        try Task.checkCancellation()
    }
}
enum Controls {
    static func attr(_ el:AXUIElement, _ key:String) -> CFTypeRef? {
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(el,key as CFString,&value) == .success else {return nil}
        return value
    }
    static func elt(_ el:AXUIElement,_ key:String) -> AXUIElement? {
        guard let obj = attr(el,key),CFGetTypeID(obj)==AXUIElementGetTypeID() else {return nil}
        return (obj as! AXUIElement)
    }
    static func label(_ el: AXUIElement) -> String {
        let role = attr(el,kAXRoleAttribute) as? String ?? ""
        if role == "AXTextField" || role == "AXTextArea" {return ""}
        for attribute in [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute] {
            if let t = attr(el,attribute) as? String, !t.trim.isEmpty { return t.trim.clipped(80) }
        }
        return ""
    }
    static func secure(_ pid: pid_t) -> Bool {
        if !Access.control {return false}
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        guard let el = elt(app,kAXFocusedUIElementAttribute) else {return false}
        return (attr(el,kAXSubroleAttribute) as? String) == "AXSecureTextField" || (attr(el,"AXProtectedContent") as? Bool) == true
    }
    static func editorText(_ pid:pid_t) -> String? {
        guard Access.control,!secure(pid) else {return nil}
        let app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.12)
        guard let edit=elt(app,kAXFocusedUIElementAttribute),
              let role=attr(edit,kAXRoleAttribute) as? String,
              ["AXTextField","AXTextArea","AXComboBox"].contains(role) else {return nil}
        return attr(edit,kAXValueAttribute) as? String
    }
    // Only consider windows owned by the chosen app. Never transmit window titles to a router.
    static func raiseNamedWindow(_ command:String,bundle:String,choose:([String]) async throws ->Int) async throws -> Bool {
        guard Access.control, let a=NSWorkspace.shared.frontmostApplication,a.bundleIdentifier==bundle else {return false}
        let app=AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(app,0.15)
        guard let windows=attr(app,kAXWindowsAttribute) as? [AXUIElement],windows.count>1 else {return false}
        let matches=windows.compactMap { win -> (AXUIElement,Int)? in
            guard let name=attr(win,kAXTitleAttribute) as? String else {return nil}
            let title=name.components(separatedBy:" — ").first?.trim ?? name
            guard title.count>=2,title != a.localizedName,command.localizedCaseInsensitiveContains(title) else {return nil}
            return (win,title.count)
        }.sorted{$0.1 > $1.1}
        guard let length=matches.first?.1 else {return false}
        let tied=matches.filter{$0.1==length}
        var best=tied[0]
        if tied.count>1 {
            let labels=tied.enumerated().map { n,row in
                let title=(attr(row.0,kAXTitleAttribute) as? String) ?? "窗口"
                return title+" · 窗口 "+String(n+1)
            }
            let index=try await choose(labels)
            best=tied[index]
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier==a.processIdentifier,
                  let now=attr(app,kAXWindowsAttribute) as? [AXUIElement],
                  now.contains(where:{CFEqual($0,best.0)}) else {throw Problem("窗口已切换。")}
        }
        if let current=elt(app,kAXFocusedWindowAttribute),CFEqual(current,best.0) {return false}
        if attr(best.0,kAXMinimizedAttribute) as? Bool == true {
            AXUIElementSetAttributeValue(best.0,kAXMinimizedAttribute as CFString,kCFBooleanFalse)
        }
        guard AXUIElementPerformAction(best.0,kAXRaiseAction as CFString) == .success else {throw Problem("无法切到指定的文稿窗口。")}
        return true
    }
    static func elementName(at p: CGPoint) -> String {
        guard Access.control else {return ""}
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys,0.10)
        var found:AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys,Float(p.x),Float(p.y),&found) == .success,let el = found else {return ""}
        var owner:pid_t=0
        if AXUIElementGetPid(el,&owner) == .success && owner==Desktop.myPID {return ""}
        let t = label(el)
        if !t.isEmpty {return t}
        return elt(el,kAXParentAttribute).map { label($0) } ?? ""
    }
    static func attachedSheet(_ root:AXUIElement)->AXUIElement? {
        let children=attr(root,kAXChildrenAttribute) as? [AXUIElement] ?? []
        return children.first{(attr($0,kAXRoleAttribute) as? String)=="AXSheet"}
    }
    static func modal(_ scene:Scene)->Bool {
        let app=AXUIElementCreateApplication(scene.pid)
        AXUIElementSetMessagingTimeout(app,0.06)
        guard let root=elt(app,kAXFocusedWindowAttribute) else {return false}
        return (attr(root,kAXModalAttribute) as? Bool)==true ||
            ["AXDialog","AXSystemDialog"].contains((attr(root,kAXSubroleAttribute) as? String) ?? "") ||
            (attr(root,kAXRoleAttribute) as? String)=="AXSheet" ||
            attachedSheet(root) != nil
    }
    static func find(_ name:String,in scene:Scene)->CGPoint? {
        let hits=options(name,in:scene)
        guard hits.count==1,let only=hits.first else {return nil}
        return CGPoint(x:scene.frame.minX+only.x*scene.frame.width/1000,y:scene.frame.minY+only.y*scene.frame.height/1000)
    }
    static func options(_ name:String,in scene:Scene,fields:Bool=false,buttonsOnly:Bool=false,onMatch:((LocalOption,AXUIElement)->Bool)?=nil)->[LocalOption] {
        guard Access.control,!scene.frame.isEmpty else {return []}
        let app=AXUIElementCreateApplication(scene.pid)
        AXUIElementSetMessagingTimeout(app,0.10)
        guard let root=scene.background ? WindowMouse.root(app,scene) : elt(app,kAXFocusedWindowAttribute) else {return []}
        let actionable=["AXButton","AXLink","AXCheckBox","AXRadioButton","AXPopUpButton","AXMenuButton","AXTab","AXDisclosureTriangle","AXSwitch","AXMenuItem"]
        let edits=["AXTextField","AXTextArea","AXComboBox","AXSearchField"]
        let symbol=fields ? nil:ControlSymbol(name)
        var roles=fields ? edits : (name.isEmpty ? actionable : actionable+edits+["AXStaticText","AXCell","AXRow"])
        if buttonsOnly {roles=actionable}
        else if symbol != nil {roles.append("AXImage")}
        let sheet=attachedSheet(root)
        var stack=[sheet ?? root], visited=0, matches=[LocalOption]()
        var similar=[LocalOption](),near=[LocalOption]()
        let match=SpokenMatch(name)
        let deadline=tick()+(buttonsOnly ? 0.16:0.55)
        var exhaustive=true
        while visited<650,tick()<deadline,!Task.isCancelled,let el=stack.popLast() {
            visited+=1
            if let role=attr(el,kAXRoleAttribute) as? String,roles.contains(role) {
                let value=(role=="AXStaticText" ? (attr(el,kAXValueAttribute) as? String)?.trim : nil)
                let title:String
                let edit=edits.contains(role)
                if let symbol,actionable.contains(role) || role=="AXImage",
                   [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute,kAXIdentifierAttribute].contains(where:{
                       guard let value=attr(el,$0) as? String else {return false}
                       return symbol.matches(value)
                   }) {
                    title=symbol.label
                } else if edit {
                    // Treat editable contents as data, never as control names.
                    let labels=[kAXTitleAttribute,kAXDescriptionAttribute,kAXPlaceholderValueAttribute,kAXHelpAttribute]
                        .compactMap{(attr(el,$0) as? String)?.trim}.filter{!$0.isEmpty}
                    let search=SearchUI.matches(([role,(attr(el,kAXSubroleAttribute) as? String) ?? ""]+labels).joined(separator:" "))
                    let fallback=search ? "搜索框" : "输入框"
                    if name==fallback || (fields && name=="输入框") {title=fallback}
                    else {title=labels.first(where:{$0.localizedCaseInsensitiveContains(name)}) ?? labels.first ?? fallback}
                } else {title=value?.isEmpty==true || value==nil ? label(el) : value!}
                let exact=name.isEmpty || title.localizedCaseInsensitiveCompare(name) == .orderedSame || (symbol != nil && symbol==ControlSymbol(title))
                let partial=(actionable.contains(role) || edit) && title.localizedCaseInsensitiveContains(name)
                let approximate = !exact && !name.isEmpty && title.count<=64 && match.score(title)>=SpokenMatch.minimum
                if !title.isEmpty,(exact || partial || approximate),
                   (attr(el,kAXEnabledAttribute) as? Bool) != false,let r=WeChatAX.bounds(el),
                   scene.frame.contains(CGPoint(x:r.midX,y:r.midY)) {
                    let option=LocalOption(label:title,x:1000*(r.midX-scene.frame.minX)/scene.frame.width,
                                           y:1000*(r.midY-scene.frame.minY)/scene.frame.height)
                    if onMatch?(option,el)==true {return [option]}
                    if exact {
                        if buttonsOnly && !matches.isEmpty {return []}
                        if !matches.contains(option) {matches.append(option)}
                    } else {
                        if partial && !similar.contains(option) {similar.append(option)}
                        if approximate && !near.contains(option) {near.append(option)}
                    }
                    // Ignore nested text belonging to an already matched button.
                    if exact && actionable.contains(role) {continue}
                }
            }
            if let children=attr(el,kAXChildrenAttribute) as? [AXUIElement] {
                if children.count>650-visited {exhaustive=false}
                stack.append(contentsOf:children.prefix(650-visited).reversed())
            }
        }
        if buttonsOnly {return exhaustive && stack.isEmpty && matches.count==1 ? matches:[]}
        if !matches.isEmpty {return LocalOption.ordered(matches)}
        if !near.isEmpty {return match.ranked(LocalOption.ordered(near),title:{$0.label}).map{$0.row}}
        return LocalOption.ordered(similar)
    }
}
enum ImageCodec {
    static func jpeg(_ img:CGImage, quality:Double) throws -> Data {
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data,UTType.jpeg.identifier as CFString,1,nil) else {throw Problem("无法编码截图。")}
        CGImageDestinationAddImage(dst,img,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else {throw Problem("无法压缩截图。")}
        return data as Data
    }
}
actor Capture {
    private var stamp: Double = 0
    private var cached: SCShareableContent?
    private func content() async throws -> SCShareableContent {
        if let saved = cached, tick()-stamp < 1.4 {return saved}
        let current = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
        stamp = tick()
        cached = current
        return current
    }
    func warmup() async { if Access.screen { _ = try? await content() } }
    func source(_ s:Scene,maxEdge:Int) async throws -> (SCContentFilter,SCStreamConfiguration) {
        try Task.checkCancellation()
        guard Access.screen else {throw Problem("请在设置中允许屏幕录制，授权后重新启动轻指。")}
        var c = try await content()
        if let id = s.id, !c.windows.contains(where:{$0.windowID==id && $0.frame == s.frame}) {
            stamp = 0; c = try await content()
        }
        let filter:SCContentFilter
        if let id = s.id,let w = c.windows.first(where:{$0.windowID==id && $0.owningApplication?.processID==s.pid}) {
            filter = SCContentFilter(desktopIndependentWindow:w)
        } else {throw Problem("目标窗口已切换，请重新发起。")}
        let size = s.frame.size
        let ratio = min(Double(maxEdge)/max(size.width,size.height),Double(filter.pointPixelScale))
        let cfg = SCStreamConfiguration()
        cfg.width = max(2,Int((size.width*ratio).rounded()))
        cfg.height = max(2,Int((size.height*ratio).rounded()))
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        cfg.captureResolution = .nominal
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        try Task.checkCancellation()
        return (filter,cfg)
    }
    func grab(_ s:Scene,maxEdge:Int,quality:Double=0.73) async throws -> Data {
        let (filter,cfg)=try await source(s,maxEdge:maxEdge)
        let image = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:cfg)
        try Task.checkCancellation()
        return try ImageCodec.jpeg(image,quality:quality)
    }
}
