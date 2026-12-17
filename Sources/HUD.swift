import SwiftUI
import AppKit

enum Palette {
    static let ink = Color(red:0.073,green:0.084,blue:0.12)
    static let layer = Color(red:0.116,green:0.129,blue:0.179)
    static let faint = Color.white.opacity(0.08)
    static let hair = Color.white.opacity(0.11)
    static let low = Color(red:0.675,green:0.703,blue:0.78)
    static let mint = Color(red:0.46,green:0.94,blue:0.805)
    static let lilac = Color(red:0.735,green:0.694,blue:1)
    static let stop = Color(red:1,green:0.59,blue:0.53)
}
struct Logo:View {
    var size:CGFloat = 27
    var body:some View {
        ZStack {
            RoundedRectangle(cornerRadius:size*0.31,style:.continuous)
                .fill(LinearGradient(colors:[Color(red:0.61,green:0.53,blue:1),Color(red:0.32,green:0.24,blue:0.87)],startPoint:.topLeading,endPoint:.bottomTrailing))
            Image(systemName:"cursorarrow").font(.system(size:size*0.62,weight:.heavy)).offset(x:-size*0.065,y:size*0.05)
            Image(systemName:"sparkle").font(.system(size:size*0.36,weight:.heavy)).foregroundStyle(Palette.mint).offset(x:size*0.20,y:-size*0.19)
        }.foregroundStyle(.white).frame(width:size,height:size)
    }
}
struct Tiny:View {
    var icon:String
    var help:String
    var action:()->Void
    @State private var hover = false
    var body:some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:13,weight:.medium))
                .foregroundStyle(hover ? .white : Palette.low)
                .frame(width:25,height:25).background(hover ? Palette.faint : .clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0}.accessibilityLabel(help).help(help)
    }
}
struct Chip:ButtonStyle {
    var fill:Color = Palette.faint
    var ink:Color = .white
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.system(size:12,weight:.medium)).padding(.horizontal,13).frame(height:31)
            .foregroundStyle(ink).background(fill,in:RoundedRectangle(cornerRadius:9,style:.continuous))
            .opacity(configuration.isPressed ? 0.65 : (enabled ? 1 : 0.45))
    }
}
extension Pilot {
    var transcribing:Bool {listening && !draft.isEmpty}
    var showingReply:Bool {!reply.isEmpty && !transcribing && waiting.isEmpty}
    var subtitle:String {
        if transcribing {return draft}
        if let next=waiting.last {return next}
        if busy {return prompt}
        return ""
    }
    var expanded:Bool {!choices.isEmpty || typing || pending != nil || !subtitle.isEmpty || !reply.isEmpty}
    var panelWidth:CGFloat {
        if !choices.isEmpty {return 342}
        if pending != nil || typing {return 394}
        if showingReply {return reply.count>24 ? 394 : 318}
        if !subtitle.isEmpty {
            let len=(subtitle as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:14,weight:.medium)]).width
            return min(390,max(busy ? 220 : 144,ceil(len)+35))
        }
        return 126
    }
    var height:CGFloat {
        if !choices.isEmpty {return 98 + CGFloat(min(6,choices.count))*36}
        if pending != nil {return 201}
        if typing {return 76}
        if showingReply {return reply.count>62 ? 171 : 106}
        if !subtitle.isEmpty {
            return 30 + (subtitle.count>23 ? 58 : 38) + (busy ? 19 : 0)
        }
        return 24
    }
}
struct SoundBars:View {
    @ObservedObject var meter:Meter
    let live:Bool
    let busy:Bool
    let warming:Bool
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/24,paused:!live && !busy && !warming)){timeline in
            let time=timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx,size in
                let values=meter.samples
                for i in values.indices {
                    let relative=Double(i)-12
                    let taper=0.38+0.62*cos(relative*0.119)
                    let swell=(1+sin(time*5.2-Double(i)*0.48))*0.5
                    let value=values[i]
                    let h:Double
                    if busy && live {h=2.8+(4*swell+10.5*value)*taper}
                    else if busy {h=3+10*swell*taper}
                    else if live {h=2.4+(2.6*swell+12.5*value)*taper}
                    else if warming {h=2.2+2.2*swell}
                    else {h=2}
                    let color=busy ? Palette.lilac : (live ? Palette.mint : Palette.low)
                    let alpha=live || busy ? 0.44+0.54*taper : (warming ? 0.65 : 0.42)
                    let rect=CGRect(x:size.width/2+relative*4.15-1.05,y:(size.height-h)/2,width:2.1,height:h)
                    ctx.fill(Path(roundedRect:rect,cornerRadius:1.05),with:.color(color.opacity(alpha)))
                }
            }
        }.frame(width:126,height:24)
    }
}
// Let AppKit move the background while SwiftUI keeps control of editable or selectable content.
private struct HUDControls:PreferenceKey {
    static let defaultValue:[CGRect] = []
    static func reduce(value:inout [CGRect],nextValue:()->[CGRect]) {value += nextValue()}
}
private extension View {
    func hudControl()->some View {
        background(GeometryReader { geo in
            Color.clear.preference(key:HUDControls.self,value:[geo.frame(in:.named("hud"))])
        })
    }
}
extension Pilot {
    func pressWave() {
        if busy {stop()} else {toggleVoice()}
    }
}
struct HUD:View {
    @ObservedObject var session:Pilot
    var controlsChanged:([CGRect])->Void = {_ in}
    @FocusState private var writing:Bool
    private var actionLabel:String {
        if session.busy {return NSLocalizedString("停止任务",comment:"")}
        return session.listening ? NSLocalizedString("暂停聆听",comment:"") : NSLocalizedString("开始聆听",comment:"")
    }
    var body:some View {
        VStack(spacing:6) {
            Button(action:session.pressWave) {
                SoundBars(meter:session.meter,live:session.micLive,busy:session.busy,warming:session.listening && !session.micLive)
                    .background(Palette.ink.opacity(0.55),in:Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14)))
                    .contentShape(Capsule())
            }.buttonStyle(.plain).accessibilityLabel(actionLabel).help(actionLabel+NSLocalizedString(" · 按住拖动 · 右键打开菜单",comment:""))
                .contextMenu {contextMenu}
            if session.expanded {
                Group {
                    if !session.choices.isEmpty {options}
                    else if let q=session.pending {approval(q)}
                    else if session.typing {field}
                    else if session.showingReply {result}
                    else {transcript}
                }.frame(width:session.panelWidth,height:session.height-30)
                    .background(Palette.ink.opacity(0.66),in:RoundedRectangle(cornerRadius:15,style:.continuous))
                    .overlay(RoundedRectangle(cornerRadius:15,style:.continuous).strokeBorder(Palette.hair))
            }
        }.frame(width:session.panelWidth,height:session.height,alignment:.top)
            .coordinateSpace(name:"hud")
            .onPreferenceChange(HUDControls.self,perform:controlsChanged)
            .preferredColorScheme(.dark).foregroundStyle(.white)
            .onChange(of:session.focus){_,_ in writing=session.typing}
            .onExitCommand {if !session.listening {if session.busy {session.stop()} else {session.dismiss()}}}
    }
    @ViewBuilder private var contextMenu:some View {
        Button(actionLabel,action:session.pressWave)
        Button("键盘输入"){session.typeInstead()}.disabled(session.busy)
        Button("新会话"){session.reset();session.startListening()}.disabled(session.busy)
        Divider()
        Button("设置…"){session.setup(0)}.disabled(session.busy)
        Button("最近操作"){session.setup(3)}.disabled(session.busy)
        Button("收起"){session.dismiss()}
        Button("退出轻指"){NSApp.terminate(nil)}
    }
    // Translate our own location hints without changing a control name or
    // the candidate text used to resolve the next spoken answer.
    private func displayOption(_ item:String)->String {
        guard let split=item.range(of:" · ",options:.backwards) else {return item}
        let hint=String(item[split.upperBound...])
        let value=NSLocalizedString("position."+hint,value:hint,comment:"Control location")
        return String(item[..<split.upperBound])+value
    }
    private var options:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(NSLocalizedString(session.status,comment:"")).font(.system(size:14,weight:.semibold)).lineLimit(1)
                Spacer()
                Button("取消"){session.stop()}.buttonStyle(.plain).foregroundStyle(Palette.low).hudControl()
            }
            ScrollView {
                VStack(spacing:2) {
                    ForEach(Array(session.choices.enumerated()),id:\.offset) { i,option in
                        Button {session.chooseNumber(i)} label:{
                            HStack(spacing:9){
                                Text("\(i+1)").font(.system(size:12,weight:.bold)).foregroundStyle(Palette.mint)
                                    .frame(width:24,height:24).background(Palette.mint.opacity(0.12),in:Circle())
                                Text(displayOption(option)).lineLimit(1).truncationMode(.middle)
                                Spacer()
                            }.frame(height:34).contentShape(Rectangle())
                        }.buttonStyle(.plain).hudControl()
                    }
                }
            }.scrollBounceBehavior(.basedOnSize)
            Text(session.draft.isEmpty ? (session.listening ? NSLocalizedString("说「第二个」等编号或点选",comment:"") : NSLocalizedString("点击编号选择",comment:"")) : session.draft)
                .font(.system(size:12)).foregroundStyle(Palette.low).lineLimit(1)
        }.padding(.horizontal,15).padding(.vertical,10)
    }
    private var transcript:some View {
        VStack(spacing:5) {
            Text(session.subtitle).font(.system(size:14,weight:.medium)).lineLimit(2)
                .truncationMode(.head).multilineTextAlignment(.center)
            if session.busy {
                Text(session.waiting.isEmpty ? NSLocalizedString(session.status,comment:"") : NSLocalizedString(session.status,comment:"")+" · 待执行 \(session.waiting.count)").font(.system(size:11)).foregroundStyle(Palette.lilac).lineLimit(1)
            }
        }.padding(.horizontal,12)
    }
    private var field:some View {
        HStack(spacing:7){
            TextField("输入指令",text:$session.draft).textFieldStyle(.plain).focused($writing)
                .font(.system(size:15)).onAppear{writing=true}.onSubmit {session.submit()}
            Button {session.submit()} label:{
                Image(systemName:"arrow.up").font(.system(size:14,weight:.semibold))
                    .foregroundStyle(Palette.ink).frame(width:27,height:27).background(Palette.mint,in:Circle())
            }.buttonStyle(.plain).accessibilityLabel("发送")
            Tiny(icon:"xmark",help:NSLocalizedString("收起输入框",comment:"")){session.typing=false;session.draft="";session.releaseKeyboard()}
        }.hudControl().padding(.leading,14).padding(.trailing,8)
    }
    private var result:some View {
        VStack(alignment:.leading,spacing:4) {
            HStack(spacing:4) {
                Text(session.error ? NSLocalizedString("需要处理",comment:"") : session.prompt).font(.system(size:11,weight:.medium))
                    .foregroundStyle(session.error ? Palette.stop : Palette.low).lineLimit(1)
                Spacer()
                HStack(spacing:4) {
                    Tiny(icon:"doc.on.doc",help:NSLocalizedString("复制回复",comment:"")){
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(session.reply,forType:.string)
                    }
                    if session.error {Tiny(icon:"gearshape",help:NSLocalizedString("设置",comment:"")){session.setup(1)}}
                    Tiny(icon:"xmark",help:NSLocalizedString("收起结果",comment:"")){session.clearResult()}
                }.hudControl()
            }.frame(height:20)
            ScrollView {
                Text(session.reply).font(.system(size:14)).lineSpacing(2).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }.hudControl()
        }.padding(.vertical,9).padding(.horizontal,13)
    }
    private func approval(_ q:Confirmation)->some View {
        VStack(alignment:.leading,spacing:9) {
            Text(q.title).font(.system(size:14,weight:.semibold)).lineLimit(1)
            ScrollView {
                Text(q.detail).font(.system(size:13)).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }.hudControl()
            HStack {
                if q.allowRemember {Toggle("记住窗口授权",isOn:$session.rememberSharing).controlSize(.small)}
                Spacer()
                Button("停止"){session.stop()}.buttonStyle(Chip())
                Button(q.button){session.decide(true)}.buttonStyle(Chip(fill:Palette.mint,ink:Palette.ink))
            }.hudControl()
        }.padding(15)
    }
}
