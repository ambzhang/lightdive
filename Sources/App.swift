import AppKit
import SwiftUI
import Combine

final class CommandPanel:NSPanel {
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
    var cancel:(()->Void)?
    var pressWave:(()->Void)?
    var movedTo:((CGPoint,NSScreen)->Void)?
    var controls:[CGRect]=[]
    private var motion:HUDMotion?

    // The waveform fills the entire collapsed window. Route a physical click on release,
    // so dragging never invokes pause or stop. Keyboard and accessibility use the Button.
    override func sendEvent(_ event:NSEvent) {
        switch event.type {
        case .leftMouseDown:
            motion=nil
            let p=CGPoint(x:event.locationInWindow.x,y:frame.height-event.locationInWindow.y)
            guard !event.modifierFlags.contains(.control),
                  !controls.contains(where:{$0.contains(p)}) else {break}
            let wave=CGRect(x:(frame.width-126)/2,y:0,width:126,height:24)
            let onWave=CGPath(roundedRect:wave,cornerWidth:12,cornerHeight:12,transform:nil).contains(p)
            guard onWave || p.y>=30 else {break}
            motion=HUDMotion(mouse:convertPoint(toScreen:event.locationInWindow),frame:frame,wave:onWave)
            return
        case .leftMouseDragged, .leftMouseUp:
            guard var track=motion else {break}
            let mouse=convertPoint(toScreen:event.locationInWindow)
            let anchor=track.update(mouse)
            let released=event.type == .leftMouseUp
            motion=released ? nil : track
            if let anchor,let display=NSScreen.screens.first(where:{$0.frame.contains(mouse)}) ?? screen {
                let target=HUDMotion.frame(anchor:anchor,size:frame.size,visible:display.visibleFrame)
                setFrameOrigin(target.origin)
                movedTo?(CGPoint(x:target.midX,y:target.maxY),display)
            } else if released && track.shouldClick {pressWave?()}
            return
        default: break
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender:Any?) {cancel?()}
}

@MainActor final class Coordinator:NSObject,NSApplicationDelegate,NSWindowDelegate {
    let pilot = Pilot(journal:.standard)
    let keys = Hotkeys()
    let listenShortcut = ListenShortcut()
    private var menuItem:NSStatusItem!
    private var hud:CommandPanel!
    private var settings:NSWindow?
    private var observation:AnyCancellable?
    private var prior:NSRunningApplication?
    private var activeInput=false
    private var returnToVoice=false
    private var hidden=false
    private var placed=false
    private var userAnchor:CGPoint?
    private var lastScreen:NSScreen?
    func applicationDidFinishLaunching(_ notification:Notification) {
        pilot.reportPermissions(ax:Access.control,screen:Access.screen,mic:Voice.mic)
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle:NSLocalizedString("设置…",comment:""),action:#selector(options),keyEquivalent:",").target=self
        app.addItem(withTitle:NSLocalizedString("退出轻指",comment:""),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let first = NSMenuItem();first.submenu = app;main.addItem(first)
        let edit = NSMenu(title:NSLocalizedString("编辑",comment:""))
        for (title,key,sel) in [("撤销","z","undo:"),("剪切","x","cut:"),("复制","c","copy:"),("粘贴","v","paste:"),("全选","a","selectAll:")] {
            edit.addItem(withTitle:NSLocalizedString(title,comment:""),action:NSSelectorFromString(sel),keyEquivalent:key)
        }
        let second = NSMenuItem();second.submenu=edit;main.addItem(second)
        NSApp.mainMenu=main
        menuItem=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        menuItem.button?.image = NSImage(systemSymbolName:"cursorarrow.rays",accessibilityDescription:NSLocalizedString("轻指",comment:""))
        menuItem.button?.toolTip = NSLocalizedString("轻指 · lightdive",comment:"")
        let menu = NSMenu()
        for (title,sel) in [(NSLocalizedString("显示 / 收起     ",comment:"")+Hotkeys.label,#selector(toggle)),("聆听 / 暂停      ⌃⌥ M",#selector(talk)),("键盘输入",#selector(keyboard)),("停止任务         ⌃⌥ .",#selector(stop)),("标记鼠标",#selector(demo)),("新会话",#selector(newSession)),("设置…",#selector(options)),("退出轻指",#selector(quit))] {
            if title=="标记鼠标" || title=="退出轻指" {menu.addItem(.separator())}
            menu.addItem(withTitle:NSLocalizedString(title,comment:""),action:sel,keyEquivalent:"").target=self
        }
        menuItem.menu = menu
        let win = CommandPanel(contentRect:NSRect(x:0,y:0,width:pilot.panelWidth,height:pilot.height),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        hud=win
        win.isFloatingPanel=true;win.level = .floating
        // A system shadow on a transparent panel can retain the previous waveform silhouette.
        win.isOpaque=false;win.backgroundColor = .clear;win.hasShadow=false;win.hidesOnDeactivate=false;win.isMovableByWindowBackground=false
        win.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        win.isReleasedWhenClosed=false;win.becomesKeyOnlyIfNeeded=false
        win.cancel = {[weak self] in guard let self,!self.pilot.listening else {return};if self.pilot.idle {self.pilot.dismiss()} else {self.stop()}}
        win.pressWave = {[weak self] in self?.pilot.pressWave()}
        win.movedTo = {[weak self] point,display in
            self?.userAnchor=point;self?.lastScreen=display;self?.placed=true
        }
        let root = NSHostingView(rootView:HUD(session:pilot,controlsChanged:{[weak win] in win?.controls=$0}))
        root.sizingOptions = []
        win.contentView=root
        pilot.setup = {[weak self] tab in self?.openSettings(tab)}
        pilot.hide = {[weak self] in self?.hidden=true;self?.hud.orderOut(nil)}
        pilot.show = {[weak self] in self?.present(key:false)}
        pilot.focusKeyboard = {[weak self] in self?.present(key:true)}
        pilot.releaseKeyboard = {[weak self] in
            if self?.hud.isKeyWindow==true {self?.hud.resignKey()}
        }
        pilot.beforeInput = {[weak self] in self?.activeInput=true;self?.hud.orderOut(nil)}
        pilot.afterInput = {[weak self] in
            guard let self else {return}
            self.activeInput=false
            if !self.hidden && self.settings == nil {self.hud.orderFrontRegardless()}
        }
        pilot.moveAside = {[weak self] p in self?.avoid(Ink.appKit(p))}
        observation = pilot.objectWillChange.receive(on:RunLoop.main).sink { [weak self] _ in self?.resize() }
        keys.onPress = {[weak self] n in
            if n == 0 {self?.toggle()} else if n == 1 {self?.stop()} else {self?.talk()}
        }
        pilot.refreshKeys = {[weak self] in
            guard let self else {return}
            self.pilot.shortcutOK=self.keys.install()
            self.menuItem.menu?.items.first?.title=NSLocalizedString("显示 / 收起     ",comment:"")+Hotkeys.label
        }
        pilot.refreshKeys()
        listenShortcut.install(for:pilot)
        let center=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification,NSWorkspace.sessionDidResignActiveNotification,NSWorkspace.willSleepNotification] {
            center.addObserver(self,selector:#selector(suspendSession),name:name,object:nil)
        }
        present(key:false)
        #if PREVIEW
        if CommandLine.arguments.contains("--smoke") {
            Task {await smoke()}
        }
        #else
        pilot.startListening()
        #endif
    }
    #if PREVIEW
    private func smoke() async {
        try? await Task.sleep(for:.milliseconds(350))
        print("Initial visible",hud.isVisible,"key",hud.isKeyWindow,"height",Int(hud.frame.height),"shortcuts",pilot.shortcutOK,"external focus",NSWorkspace.shared.frontmostApplication?.processIdentifier != Desktop.myPID)
        pilot.demo()
        try? await Task.sleep(for:.milliseconds(400))
        print("Local",pilot.status,"idle",pilot.idle)
        pilot.stop()
        pilot.draft="测试"
        pilot.submit()
        try? await Task.sleep(for:.milliseconds(250))
        print("No key",pilot.error,"idle",pilot.idle,"height",Int(hud.frame.height))
        pilot.reset()
        pilot.dismiss()
        try? await Task.sleep(for:.milliseconds(120))
        print("Hidden",!hud.isVisible)
        present(key:true)
        try? await Task.sleep(for:.milliseconds(100))
        print("Reopened",hud.isVisible)
        NSApp.terminate(nil)
    }
    #endif
    private func resize() {
        let h = pilot.height, width=pilot.panelWidth
        let rect = hud.frame
        guard abs(rect.height-h)>0.2 || abs(rect.width-width)>0.2,
              let visible=(hud.screen ?? NSScreen.main)?.visibleFrame else {return}
        let anchor=userAnchor ?? CGPoint(x:rect.midX,y:rect.maxY)
        hud.setFrame(HUDMotion.frame(anchor:anchor,size:CGSize(width:width,height:h),visible:visible),display:true)
    }
    private func present(key:Bool) {
        guard settings == nil else {settings?.makeKeyAndOrderFront(nil);return}
        hidden=false;resize()
        if let screen = NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? NSScreen.main {
            if !placed || (key && screen != lastScreen) {
                userAnchor=nil
                let f=screen.visibleFrame
                hud.setFrameTopLeftPoint(CGPoint(x:f.midX-hud.frame.width/2,y:f.maxY-9))
                lastScreen=screen;placed=true
            }
        }
        if activeInput {return}
        hud.orderFrontRegardless()
        if key {hud.makeKey();pilot.focus+=1}
    }
    private func avoid(_ point:CGPoint) {
        guard let rect=hud.screen?.visibleFrame,hud.frame.insetBy(dx:-24,dy:-85).contains(point) else {return}
        let y = point.y>rect.midY ? rect.minY+max(285,hud.frame.height)+26 : rect.maxY-18
        hud.setFrameTopLeftPoint(CGPoint(x:hud.frame.minX,y:y))
        userAnchor=nil;placed=false
    }
    @objc func toggle() {
        if settings != nil {settings?.close();return}
        if hud.isVisible {pilot.dismiss()}
        else {present(key:false);pilot.startListening()}
    }
    @objc func suspendSession(_ notification:Notification){pilot.dismiss();returnToVoice=false}
    @objc func stop(){pilot.stop()}
    @objc func keyboard(){guard settings == nil else {return};present(key:false);pilot.typeInstead()}
    @objc func talk(){guard settings == nil else {return};present(key:false);pilot.toggleVoice()}
    @objc func demo(){guard settings == nil else {return};present(key:false);pilot.demo()}
    @objc func newSession(){pilot.reset();present(key:false);pilot.startListening()}
    @objc func quit(){NSApp.terminate(nil)}
    @objc func options(){openSettings(0)}
    func openSettings(_ tab:Int) {
        if let settings {settings.makeKeyAndOrderFront(nil);return}
        returnToVoice=pilot.listening || pilot.online.push;listenShortcut.remove();pilot.stop(silent:true);pilot.settingsTab=tab
        hidden=true;hud.orderOut(nil)
        prior = try? Desktop.front()
        let w = NSWindow(contentRect:NSRect(x:0,y:0,width:484,height:478),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        settings=w;w.title=NSLocalizedString("轻指  ·  lightdive",comment:"");w.isReleasedWhenClosed=false
        w.delegate=self;w.appearance=NSAppearance(named:.darkAqua)
        w.contentView=NSHostingView(rootView:SettingsPane(session:pilot,close:{[weak w] in w?.close()}))
        w.center();NSApp.activate(ignoringOtherApps:true);w.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification:Notification) {
        guard notification.object as? NSWindow === settings else {return}
        listenShortcut.install(for:pilot)
        settings=nil
        if NSApp.isActive {if let prior,!prior.isTerminated {_ = prior.activate(options:[])} else {NSApp.deactivate()}}
        prior=nil
        DispatchQueue.main.asyncAfter(deadline:.now()+0.16){ [weak self] in
            guard let self,self.settings==nil else {return}
            self.present(key:self.pilot.typing)
            if self.returnToVoice {self.pilot.startListening()}
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {present(key:false);if settings==nil {pilot.startListening()};return true}
    func applicationWillTerminate(_ notification:Notification){listenShortcut.remove();pilot.stop(silent:true);OperationLog.standard.flush()}
}

@main struct LightCue {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first=="--background-receiver" {BackgroundPractice.receive()}
        if CommandLine.arguments.dropFirst().first=="--check-window-stream" {
            Task { @MainActor in
                do {try await StreamPractice.run();exit(0)}
                catch {print(error.localizedDescription);exit(1)}
            }
            RunLoop.main.run()
            return
        }
        if CommandLine.arguments.dropFirst().first=="--check-background-mouse" {
            Task { @MainActor in
                do {try await BackgroundPractice.run();exit(0)}
                catch {print(error.localizedDescription);exit(1)}
            }
            RunLoop.main.run()
            return
        }
        let diagnostic=CommandLine.arguments.dropFirst()
        if diagnostic.first=="--rtc-loopback" || diagnostic.first=="--check-live-synthetic-openai" {
            let local=diagnostic.first=="--rtc-loopback"
            let port=local ? Int(diagnostic.last ?? ""):nil
            guard (local && diagnostic.count==2 && port != nil) || (!local && diagnostic.count==1) else {exit(2)}
            Task { @MainActor in
                do {try await LivePractice.run(port:port);exit(0)}
                catch {print(error.localizedDescription);exit(1)}
            }
            RunLoop.main.run();return
        }
        if CommandLine.arguments.dropFirst().first=="--check-annotations" {
            do {try SessionMarks.practice();exit(0)}
            catch {print(error.localizedDescription);exit(1)}
        }
        if CommandLine.arguments.contains("--check-permissions") {
            print("accessibility=\(Access.control) screen=\(Access.screen) microphone=\(Voice.mic)")
            return
        }
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        #if PREVIEW
        if CommandLine.arguments.contains("--preview") {Preview.run();return}
        #endif
        let owner=Coordinator()
        app.delegate=owner
        withExtendedLifetime(owner){app.run()}
    }
}
