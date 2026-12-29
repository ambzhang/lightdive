import AppKit

/// All device-sensitive operations cross one boundary. Tests supply an isolated implementation.
@MainActor protocol Device:AnyObject {
    var feed:WindowFeed? {get}
    func windows(_ bundle:String)->[Scene]
    func background(_ action:Action,in scene:Scene) async throws ->String
    func key(_ key:KeyStroke,down:Bool,in scene:Scene)throws
    func appNames()->[String]
    func indexedNames()->[String]
    func browserNames()->[String]
    func isBrowser(_ id:String)->Bool
    func openFolder(_ directory:FileManager.SearchPathDirectory)throws
    var copyRevision:Int? {get}
    func fields(_ name:String,in scene:Scene) async ->[LocalOption]
    func searchPanel(in scene:Scene) async ->SearchPanel
    func searchLabels(in scene:Scene) async ->[LocalOption]
    func isLaunched(_ bundle:String)->Bool
    func hasChat(in scene:Scene) async ->Bool
    func visiblePeople(_ flow:Delivery,in scene:Scene) async ->[ChatSurface.Row]
    func hasDialog(_ scene:Scene)->Bool
    func controls(_ name:String,in scene:Scene) async ->[LocalOption]
    func singleButton(_ name:String,in scene:Scene) async ->LocalOption?
    func prepareChat(_ action:Action,flow:Delivery,in scene:Scene) async throws ->Bool
    func performChat(_ action:Action,flow:Delivery,in scene:Scene) async throws
    var chatRead:[String:String] {get}
    func observe(_ flow:Delivery,in scene:Scene) async -> Delivery.Observation?
    func focusWindow(_ command:String,bundle:String,choose:([String]) async throws ->Int) async throws->Bool
    func editorText(_ pid:pid_t)->String?
    func findReady(_ scene:Scene)->Bool
    var screen:Bool {get}
    var control:Bool {get}
    func secret(_ id:UUID)throws->String
    func refreshApplications() async
    func showSettings(_ page:SystemPage) throws
    func bundleID(for name:String)->String?
    func scene()throws->Scene
    func valid(_ s:Scene)->Bool
    func name(_ p:CGPoint)->String
    func warmup() async
    func grab(_ s:Scene,maxEdge:Int) async throws->Data
    func perform(_ a:Action,in s:Scene) async throws
    func draw(_ a:Action,frame:CGRect,hold:Bool)
    func clear()
}
extension Device {
    var feed:WindowFeed? {nil}
    func singleButton(_ name:String,in scene:Scene) async ->LocalOption? {nil}
    func watch(_ scene:Scene,_ purpose:WindowFeed.Purpose) {
        guard let feed,screen else {return}
        feed.start(scene,purpose) { [weak self] in self?.valid(scene)==true }
    }
    func waitForView(_ scene:Scene,_ milliseconds:Int) async throws {
        try Task.checkCancellation()
        if let feed {try await feed.waitForUpdate(in:scene,upTo:milliseconds)}
        else {try await Task.sleep(for:.milliseconds(milliseconds))}
    }
    func scan(_ image:Data,in scene:Scene) async throws->Reader.Scan {
        if let feed {return try await feed.text.read(image,scene:scene)}
        return try await Task.detached(priority:.userInitiated){try Reader.scan(image)}.value
    }
    func indexedNames()->[String] {[]}
    func browserNames()->[String] {[]}
    func isBrowser(_ id:String)->Bool {browserNames().contains{bundleID(for:$0)==id}}
    var chatRead:[String:String] {[:]}
    func isLaunched(_ bundle:String)->Bool {false}
}
@MainActor final class MacDevice:Device {
    func windows(_ bundle:String)->[Scene] {WindowMouse.windows(bundle)}
    func background(_ action:Action,in scene:Scene) async throws ->String {
        try await WindowMouse.send(action,in:scene)
    }
    func key(_ key:KeyStroke,down:Bool,in scene:Scene)throws {
        if down && !valid(scene) {throw Problem("按键目标窗口已变化。")}
        guard let event=CGEvent(keyboardEventSource:nil,virtualKey:key.code,keyDown:down) else {throw Problem("未创建按键事件。")}
        event.flags=key.flags
        event.postToPid(scene.pid)
    }
    private(set) var chatRead=[String:String]()
    private func describe(_ ui:ChatSurface?,for flow:Delivery)->String {
        guard let ui else {return "none"}
        switch flow.stage {
        case .list:
            if ui.searchResults {return "searchOverlay"}
            let matches=ui.rows.filter{$0.name==flow.recipient}.count
            return "rows=\(ui.rows.count) nameHits=\(matches) sidebar=\(ui.sidebar != nil)"
        case .search:return ui.search==nil ? "noField":"field"
        case .contact:return "contacts=\(ui.contacts.count) expectedQuery=\(ui.search?.value==flow.query)"
        case .editor,.dispatch,.verify:
            return "title=\(ui.header != nil) editor=\(ui.editor != nil) button=\(ui.send != nil) receipt=\(ui.sentText != nil)"
        }
    }
    func isLaunched(_ bundle:String)->Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier:bundle).contains {
            !$0.isTerminated && $0.isFinishedLaunching && ($0.isActive || $0.activationPolicy != .regular)
        }
    }
    func appNames()->[String] {Desktop.names()}
    func indexedNames()->[String] {Array(catalog.names)}
    func browserNames()->[String] {Desktop.browserNames}
    func isBrowser(_ id:String)->Bool {SearchUI.browser(id)}
    var copyRevision:Int? {NSPasteboard.general.changeCount}
    func openFolder(_ directory:FileManager.SearchPathDirectory)throws {
        guard let url=FileManager.default.urls(for:directory,in:.userDomainMask).first,
              NSWorkspace.shared.open(url) else {throw Problem("访达未能打开这个文件夹。")}
    }
    func searchLabels(in scene:Scene) async ->[LocalOption] {
        guard valid(scene),let image=try? await grab(scene,maxEdge:1600) else {return []}
        guard let scan=try? await scan(image,in:scene),valid(scene) else {return []}
        return await Task.detached(priority:.userInitiated) {
            let labels=Reader.searchLabels(scan)
            return labels.filter{SearchUI.hit($0,in:scene)}
        }.value
    }
    func searchPanel(in scene:Scene) async ->SearchPanel {
        await Task.detached(priority:.userInitiated){SearchPanel.read(scene)}.value
    }
    func fields(_ name:String,in scene:Scene) async ->[LocalOption] {
        await Task.detached(priority:.userInitiated){Controls.options(name,in:scene,fields:true)}.value
    }
    func hasChat(in scene:Scene) async ->Bool {
        guard control,valid(scene) else {return false}
        return await Task.detached(priority:.userInitiated) {ChatAX.hasChat(scene)}.value
    }
    func visiblePeople(_ flow:Delivery,in scene:Scene) async ->[ChatSurface.Row] {
        guard scene.bundle==flow.bundle,valid(scene) else {return []}
        var list=flow
        list.stage = .list
        let probe=list
        // Capture the whole target window while AX enumerates its controls.
        // A screen read is scoped to this window, even on multi-display setups.
        let job=Task.detached(priority:.userInitiated){ChatAX.surface(probe,scene)}
        let initial=feed?.text.reused ?? 0
        let image=screen ? try? await grab(scene,maxEdge:2200) : nil
        // Start recognition as soon as pixels arrive, even if AX is still
        // traversing the sidebar. Only merge results for the same live window.
        var labels=[ChatVision.Line]()
        if let image,!Task.isCancelled,valid(scene),let scan=try? await scan(image,in:scene) {
            labels=ChatVision.project(scan.observations,onto:scene.frame)
        }
        let native=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
        guard valid(scene),!Task.isCancelled else {return []}
        chatRead=["axRows":String(native?.rows.count ?? 0),"ocrLines":String(labels.count),
                  "capture":image==nil ? "unavailable":"fullWindow",
                  "ocrReuse":String((feed?.text.reused ?? 0)>initial)]
        return ChatVision.windowPeople(labels,frame:scene.frame,known:native,flow:flow)
    }
    func hasDialog(_ scene:Scene)->Bool {Controls.modal(scene)}
    func singleButton(_ name:String,in scene:Scene) async ->LocalOption? {
        await Task.detached(priority:.userInitiated){Controls.options(name,in:scene,buttonsOnly:true).first}.value
    }
    func controls(_ name:String,in scene:Scene) async ->[LocalOption] {
        await Task.detached(priority:.userInitiated){Controls.options(name,in:scene)}.value
    }
    func performChat(_ action:Action,flow:Delivery,in scene:Scene) async throws {
        try await Input.run(action,scene,afterHitWait:{
            try await self.prepareChat(action,flow:flow,in:scene)
        })
    }
    func prepareChat(_ action:Action,flow:Delivery,in scene:Scene) async throws ->Bool {
        if !flow.visual {return try ChatAX.prepare(action,flow:flow,scene:scene)}
        let known=await Task.detached(priority:.userInitiated){ChatAX.surface(flow,scene)}.value
        let fresh:ChatSurface?
        if flow.stage != .list,let known,known.observation(for:flow,in:scene) != nil {
            return try ChatAX.prepare(action,flow:flow,scene:scene)
        } else {
            fresh=await visualSurface(flow,in:scene,known:known)
        }
        try Task.checkCancellation()
        guard valid(scene),let fresh,ChatVision.confirms(action,flow:flow,scene:scene,fresh:fresh) else {throw UnconfirmedTarget()}
        return false
    }
    func focusWindow(_ command:String,bundle:String,choose:([String]) async throws ->Int) async throws->Bool {try await Controls.raiseNamedWindow(command,bundle:bundle,choose:choose)}
    func editorText(_ pid:pid_t)->String? {Controls.editorText(pid)}
    func findReady(_ scene:Scene)->Bool {
        SearchUI.focused(scene) != nil
    }
    func observe(_ flow:Delivery,in scene:Scene) async -> Delivery.Observation? {
        let job=Task.detached(priority:.userInitiated){ChatAX.surface(flow,scene)}
        let native=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
        chatRead=["ax":describe(native,for:flow)]
        let ax=native?.observation(for:flow,in:scene)
        if let ax,!(flow.stage == .list && flow.preferVisual) {return ax}
        let ui=await visualSurface(flow,in:scene,known:native)
        chatRead["ocr"]=describe(ui,for:flow)
        guard var observed=ui?.observation(for:flow,in:scene) else {return ax}
        observed.visual=true
        return observed
    }
    private func visualSurface(_ flow:Delivery,in scene:Scene,known:ChatSurface?) async ->ChatSurface? {
        guard [.list,.editor,.dispatch].contains(flow.stage),known?.searchResults != true,
              flow.stage == .list || (known?.editor==nil && flow.selected != nil),
              scene.bundle==flow.bundle,screen,valid(scene),!Task.isCancelled,
              let image=try? await grab(scene,maxEdge:2200) else {return nil}
        let job=Task.detached(priority:.userInitiated) {
            try? ChatVision.surface(image,scene:scene,flow:flow,known:known)
        }
        let result=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
        return valid(scene) && !Task.isCancelled ? result:nil
    }
    private var catalog=ApplicationSearch()
    private var lastSearch = -Double.infinity
    private var searchTask:Task<ApplicationSearch?,Never>?
    func refreshApplications() async {
        if tick()-lastSearch<45 {return}
        if searchTask==nil {searchTask=Task.detached(priority:.userInitiated){try? ApplicationSearch.read()}}
        if let index=await searchTask?.value {catalog=index;lastSearch=tick()}
        searchTask=nil
    }
    func showSettings(_ page:SystemPage) throws {
        guard NSWorkspace.shared.open(page.url) else {throw Problem("未能打开系统设置中的「"+page.title+"」。")}
    }
    var imageQuality=0.73
    private let capture=Capture()
    private(set) lazy var feed:WindowFeed?=WindowFeed(capture)
    private let ink=Ink()
    var screen:Bool {Access.screen}
    var control:Bool {Access.control}
    func secret(_ id:UUID)throws->String {try Vault.read(id)}
    func bundleID(for name:String)->String? {
        guard let url = Desktop.appURL(name) else {return catalog.match(name)?.id}
        return Bundle(url:url)?.bundleIdentifier
    }
    func scene()throws->Scene {try Desktop.scene()}
    func valid(_ s:Scene)->Bool {Desktop.valid(s)}
    func name(_ p:CGPoint)->String {Controls.elementName(at:p)}
    func warmup() async {await capture.warmup()}
    func grab(_ s:Scene,maxEdge:Int) async throws->Data {try await capture.grab(s,maxEdge:maxEdge,quality:imageQuality)}
    func perform(_ a:Action,in s:Scene) async throws {
        if a.action == .open,let name=a.value {
            try a.validate()
            try Task.checkCancellation()
            try await Desktop.open(name,indexed:catalog.match(name))
        } else {try await Input.run(a,s)}
    }
    func draw(_ a:Action,frame:CGRect,hold:Bool) {ink.draw(a,in:frame,hold:hold)}
    func clear(){ink.clear()}
}
