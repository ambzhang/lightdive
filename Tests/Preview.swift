import SwiftUI
import AppKit
@MainActor enum Preview {
    static func render<V:View>(_ view:V,_ w:Int,_ h:Int,_ name:String) {
        let rect = CGRect(x:0,y:0,width:w,height:h)
        let window = NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:.darkAqua);window.isReleasedWhenClosed=false
        window.backgroundColor = .clear;window.isOpaque=false
        let host=NSHostingView(rootView:view)
        host.frame=rect;window.contentView=host
        window.display()
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until:Date().addingTimeInterval(0.18))
        if let img=host.bitmapImageRepForCachingDisplay(in:rect) {
            host.cacheDisplay(in:rect,to:img)
            try! img.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/"+name+".png"))
        }
        window.close()
    }
    static func run() {
        let p=Pilot(load:false)
        let mac=MacDevice()
        let launch=LaunchRequest.parse("打开钉钉给测试联系人发消息说你好",lookup:mac.bundleID(for:))
        print("Launch lookup",launch?.name ?? "unknown",launch?.bundle ?? "none",launch?.followUp.isEmpty == false)
        func draw(_ name:String){render(HUD(session:p),Int(p.panelWidth),Int(p.height),name)}
        draw("idle")
        p.listening=true;p.micLive=true
        let samples:[Double]=[0.04,0.1,0.3,0.9,0.7,0.55,0.27,0.17,0.12,0.36,0.48,0.94,0.8,0.61,0.83,0.56,0.3,0.22,0.12,0.35,0.68,0.75,0.53,0.18,0.04]
        for value in samples {p.meter.update(value);RunLoop.current.run(until:Date().addingTimeInterval(0.039))}
        draw("hud")
        p.draft="打开备忘录，记下今天的会议要点"
        draw("transcript")
        p.listening=false;p.micLive=false;p.busy=true;p.status="打开备忘录";p.prompt=p.draft;p.draft=""
        draw("running")
        p.busy=false;p.reply="已在备忘录中创建笔记。";draw("answer")
        p.reply="";p.typing=true;draw("keyboard");p.typing=false
        p.pending=Confirmation(title:"确认操作",detail:"请核对所选按钮。",button:"确认执行")
        draw("confirm");p.pending=nil
        render(SettingsPane(session:p,close:{}),484,478,"settings")
        p.settingsTab=3
        render(SettingsPane(session:p,close:{}),484,478,"history")
    }
}
