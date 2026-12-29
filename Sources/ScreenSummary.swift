import AppKit
import SwiftUI

/// Read full answers independently of the voice HUD and of window-sized marks.
@MainActor final class ScreenSummary {
    private(set) var text:String?
    private(set) var panel:NSPanel?

    static func frame(for text:String,in visible:CGRect)->CGRect {
        let inset=min(24,floor(min(visible.width,visible.height)*0.05))
        let area=visible.insetBy(dx:inset,dy:inset)
        let width=min(624,area.width)
        let p=NSMutableParagraphStyle()
        p.lineSpacing=7
        let size=(text as NSString).boundingRect(
            with:CGSize(width:max(1,width-60),height:.greatestFiniteMagnitude),
            options:[.usesLineFragmentOrigin,.usesFontLeading],
            attributes:[.font:NSFont.systemFont(ofSize:PlateText.replySize),.paragraphStyle:p])
        let height=min(max(155,ceil(size.height)+106),min(area.height,max(270,area.height*0.72)))
        return CGRect(x:floor(area.maxX-width),y:floor(area.maxY-height),width:floor(width),height:floor(height))
    }
    func clear() {
        panel?.orderOut(nil)
        panel=nil
        text=nil
    }
    func show(_ value:String,scene:Scene?,display:Bool) {
        clear()
        text=value
        guard display else {return}
        let point=scene.map{Ink.appKit(CGPoint(x:$0.frame.midX,y:$0.frame.midY))}
        let screen=point.flatMap {p in NSScreen.screens.first{$0.frame.contains(p)}}
            ?? NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)} ?? NSScreen.main
        guard let screen else {return}
        let frame=Self.frame(for:value,in:screen.visibleFrame)
        let window=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.level = .floating
        window.isOpaque=false
        window.backgroundColor = .clear
        window.hasShadow=true
        window.hidesOnDeactivate=false
        window.becomesKeyOnlyIfNeeded=true
        window.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary,.ignoresCycle]
        window.isMovableByWindowBackground=true
        let view=SummaryBody(text:value,close:{[weak self] in self?.clear()})
        window.contentView=NSHostingView(rootView:view.frame(width:frame.width,height:frame.height))
        window.setFrame(frame,display:true)
        panel=window
        window.orderFrontRegardless()
    }
}

private struct SummaryHandle:NSViewRepresentable {
    final class Handle:NSView {
        override func mouseDown(with event:NSEvent) {window?.performDrag(with:event)}
        override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    }
    func makeNSView(context:Context)->Handle {Handle()}
    func updateNSView(_ view:Handle,context:Context) {}
}

private struct SummaryBody:View {
    let text:String
    var close:()->Void
    @State private var copied=false
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Group {
                    Image(systemName:"text.alignleft").foregroundStyle(Palette.mint)
                    Text("摘要").font(.system(size:17,weight:.semibold))
                    Spacer()
                }
                .allowsHitTesting(false)
                Tiny(icon:copied ? "checkmark":"doc.on.doc",help:NSLocalizedString("复制摘要",comment:"")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text,forType:.string)
                    copied=true
                }
                Tiny(icon:"xmark",help:NSLocalizedString("关闭摘要",comment:""),action:close)
            }
            .padding(.horizontal,20).frame(height:54).background(SummaryHandle())
            Rectangle().fill(Palette.hair).frame(height:1)
            ScrollView(.vertical) {
                Text(verbatim:text).font(.system(size:PlateText.replySize)).lineSpacing(7)
                    .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,22).padding(.vertical,18)
            }
        }
        .foregroundStyle(.white)
        .background(Color(red:0.078,green:0.092,blue:0.13).opacity(0.98),in:RoundedRectangle(cornerRadius:19))
        .clipShape(RoundedRectangle(cornerRadius:19))
        .overlay(RoundedRectangle(cornerRadius:19).strokeBorder(Palette.hair,lineWidth:1).allowsHitTesting(false))
    }
}
