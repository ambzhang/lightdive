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
        if CommandLine.arguments.contains("--connections") {
            let language=Bundle.main.preferredLocalizations.first?.hasPrefix("en")==true ? "en":"zh"
            render(AnnotationSample(english:language=="en"),680,308,"marks-"+language)
            render(SettingsPane(session:p,close:{}),484,478,"settings-"+language)
            p.online.enabled=true
            render(SettingsPane(session:p,close:{}),484,478,"model-"+language)
            p.online.ear = .live
            p.online.behavior.video=true
            render(SettingsPane(session:p,close:{}),484,478,"live-"+language)
            NSApp.terminate(nil)
            return
        }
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

private struct AnnotationSample:View {
    let english:Bool
    @MainActor var overlay:NSImage {
        let view=MarksView(frame:NSRect(x:0,y:0,width:680,height:308))
        view.items=[
            .init(action:"circle",x:783,y:54,x2:978,y2:234,color:"#18DFAC"),
            .init(action:"arrow",x:752,y:557,x2:868,y2:247,color:"#18DFAC"),
            .init(action:"reply",text:english ? "Save your note here.":"点这里保存这条便签。",x:780,y:142,color:"#40F3C0")
        ]
        let image=NSImage(size:view.bounds.size)
        image.lockFocus()
        if let context=NSGraphicsContext.current {
            context.cgContext.translateBy(x:0,y:308)
            context.cgContext.scaleBy(x:1,y:-1)
            let flipped=NSGraphicsContext(cgContext:context.cgContext,flipped:true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current=flipped
            view.draw(view.bounds)
            NSGraphicsContext.restoreGraphicsState()
        }
        image.unlockFocus()
        return image
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Image(systemName:"square.and.pencil").font(.system(size:19))
                Text(english ? "Notes":"便签").font(.system(size:16,weight:.semibold))
                Spacer()
                Text(english ? "Save":"保存便签").foregroundColor(.white).font(.system(size:14,weight:.semibold))
                    .frame(width:100,height:34).background(Color(red:0.17,green:0.27,blue:0.78),in:RoundedRectangle(cornerRadius:10))
            }.padding(.horizontal,31).frame(height:88)
            Divider()
            VStack(alignment:.leading,spacing:14) {
                Text(english ? "Weekend plans":"周末计划").font(.system(size:23,weight:.bold)).padding(.bottom,5)
                ForEach(english ? ["Choose a walking route","Bring a camera and water"]:["选一条适合散步的路线","带上相机和水"],id:\.self){row in
                    HStack(spacing:10){
                        Image(systemName:"circle").foregroundStyle(Color.gray)
                        Text(row).font(.system(size:16))
                    }
                }
            }.padding(.leading,34).padding(.top,33)
            Spacer()
        }.frame(width:680,height:308).foregroundStyle(Color(red:0.10,green:0.13,blue:0.20))
        .background(Color(red:0.96,green:0.97,blue:0.99)).overlay(Image(nsImage:overlay))
        .clipShape(RoundedRectangle(cornerRadius:20))
    }
}
