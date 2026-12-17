import Foundation
import Vision
import ImageIO

/// A window can be fully drawn while its AX tree contains just AXApplication.
/// Keep visual evidence local and short-lived. Rectangles use global AX points.
enum ChatVision {
    struct Line {
        let text:String
        let rect:CGRect
        var key:String {text.filter{!$0.isWhitespace}.lowercased()}
        var clock:Bool {
            key.range(of:#"^(?:[上下]午)?(?:[0-2]?\d[:：][0-5]\d|昨天|前天|星期[一二三四五六日天]|周[一二三四五六日天]|(?:\d{2,4}[-/.年])?\d{1,2}[-/.月]\d{1,2}日?)(?:am|pm)?$"#,options:.regularExpression) != nil
        }
    }
    static func lines(_ data:Data,_ scene:Scene,sidebarOnly:Bool)throws->[Line] {
        let frame=scene.frame
        let req=VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages=["zh-Hans","en-US"]
        req.usesLanguageCorrection=false
        // Use a real crop. Vision can otherwise report coordinates relative to
        // the ROI, which shifts a row towards the open conversation on Retina.
        var width=frame.width
        try Task.checkCancellation()
        if sidebarOnly {
            guard let source=CGImageSourceCreateWithData(data as CFData,nil),
                  let image=CGImageSourceCreateImageAtIndex(source,0,nil),
                  let crop=image.cropping(to:CGRect(x:0,y:0,width:Int(Double(image.width)*0.57),height:image.height)) else {return []}
            width *= Double(crop.width)/Double(image.width)
            try VNImageRequestHandler(cgImage:crop,options:[:]).perform([req])
        } else {
            try VNImageRequestHandler(data:data,options:[:]).perform([req])
        }
        try Task.checkCancellation()
        return project(req.results ?? [],onto:CGRect(origin:frame.origin,size:CGSize(width:width,height:frame.height)))
    }

    static func project(_ observations:[VNRecognizedTextObservation],onto frame:CGRect)->[Line] {
        let width=frame.width
        return observations.compactMap { result in
            guard let text=result.topCandidates(1).first?.string.trim,!text.isEmpty else {return nil}
            let b=result.boundingBox
            return Line(text:text,rect:CGRect(x:frame.minX+b.minX*width,y:frame.maxY-b.maxY*frame.height,
                                              width:b.width*width,height:b.height*frame.height))
        }
    }

    /// Desktop chat clients with a global search bar can put it to the right
    /// of the entire sidebar. Locate that sidebar by the alignment of the
    /// conversation sections, title/preview pairs and the time column instead.
    private static func sectioned(_ lines:[Line],frame:CGRect,known:ChatSurface?)->ChatSurface? {
        let headings:Set<String>=["置顶","置顶消息","置顶会话","群聊","常用","单聊","最近","最近消息","未读","全部消息","联系人","最近会话"]
        let left=lines.filter {frame.contains(CGPoint(x:$0.rect.midX,y:$0.rect.midY)) &&
            $0.rect.midX<frame.minX+frame.width*0.52}.sorted{$0.rect.midY<$1.rect.midY}
        let upper=left.filter{$0.rect.midY<frame.minY+frame.height*0.26}
        let sections=left.filter{headings.contains($0.key)}
        let search=upper.first{$0.key.contains("搜索或提问") || SearchUI.launcher($0.key)}
        guard let first=sections.first(where:{$0.rect.midY<frame.minY+frame.height*0.26}),
              search != nil || known?.search != nil || upper.contains(where:{$0.key=="消息" && $0.rect.midX<first.rect.minX}),
              !upper.contains(where:{["搜索结果","最近搜索","搜索历史","查找聊天记录","历史搜索"].contains($0.key)}) else {return nil}
        let base=first.rect.minX
        let dividers=sections.filter{abs($0.rect.minX-base)<max(9,first.rect.height)}
        let clocks=left.filter{$0.clock && $0.rect.minX>base+65 && $0.rect.midY>first.rect.maxY}
        let groups=clocks.map { t in clocks.filter{abs($0.rect.maxX-t.rect.maxX)<max(12,t.rect.height)} }
        guard let times=groups.max(by:{$0.count<$1.count}),times.count>=2,
              let right=times.map({$0.rect.maxX}).max(),right-base>100 else {return nil}
        let labels=left.filter { item in
            let r=item.rect
            return r.minY>=first.rect.maxY && r.minX>base+first.rect.height && r.maxX<=right+10 &&
                !item.clock && !headings.contains(item.key) && !item.key.isEmpty
        }
        // A preview is below its title. A badge can be on the same line but
        // is never the first text in the aligned name column.
        let anchors=times.compactMap { t in
            labels.filter { l in l.rect.maxX<=t.rect.minX+2 &&
                abs(l.rect.midY-t.rect.midY)<max(5,l.rect.height*0.55) }
                .min{$0.rect.minX<$1.rect.minX}
        }
        guard anchors.count>=2 else {return nil}
        let nameX=anchors.map{$0.rect.minX}.sorted()[anchors.count/2]
        let height=anchors.map{$0.rect.height}.sorted()[anchors.count/2]
        let titles=labels.filter{abs($0.rect.minX-nameX)<=max(7,height*0.7)}
        var rows=[ChatSurface.Row]()
        var lastTitle:Line?
        for title in titles {
            if let prior=lastTitle,title.rect.midY-prior.rect.midY<max(22,height*2.1) {continue}
            let timed=anchors.contains{$0.rect==title.rect}
            let preview=titles.contains{ n in
                let gap=n.rect.midY-title.rect.midY
                return gap>height*0.70 && gap<height*1.95 && n.rect.height<=title.rect.height*1.24
            }
            let section=dividers.last{$0.rect.maxY<title.rect.midY}
            let belowSection=section.map{title.rect.minY-$0.rect.maxY<height*2.6} ?? false
            let offset=title.rect.minY-(section?.rect.maxY ?? title.rect.minY)
            let sectionTitle=belowSection && offset>=height*0.25 && offset<=height*1.75
            guard timed || sectionTitle || (preview && (belowSection || title.rect.height>=height*0.84)) else {continue}
            guard title.rect.height<=height*1.8 else {continue}
            let count=NameSearch.groupTitle(title.text) != title.text
            rows.append(.init(name:count ? NameSearch.groupTitle(title.text):title.text,
                              rect:title.rect,group:count || (belowSection && section?.key=="群聊") ? true:nil))
            lastTitle=title
        }
        guard let a=rows.first,let b=rows.last else {return nil}
        var result=ChatSurface()
        result.rows=rows
        result.atTop=known?.atTop
        result.sidebar=CGRect(x:base,y:a.rect.minY,width:right-base+4,height:b.rect.maxY-a.rect.minY)
        return result
    }

    // A search heading, a column of aligned times and the names to their left
    // identify the conversation pane. Text below a title is never a candidate.
    static func roster(_ lines:[Line],frame:CGRect,known:ChatSurface?=nil)->ChatSurface? {
        guard !frame.isEmpty,known?.searchResults != true else {return nil}
        if let pane=sectioned(lines,frame:frame,known:known) {return pane}
        let left=lines.filter{$0.rect.midX<frame.minX+frame.width*0.56 && $0.rect.midX>frame.minX}
        let label=left.filter { line in
            let k=line.key.trimmingCharacters(in:CharacterSet(charactersIn:"🔍🔎⌕"))
            return line.rect.midY<frame.minY+frame.height*0.24 && line.rect.minX<frame.minX+frame.width*0.32 &&
                (SearchUI.launcher(k) || k.hasPrefix("搜索或提问") || k.hasPrefix("搜索联系人"))
        }.min{$0.rect.midY<$1.rect.midY}
        let area=known?.sidebar?.intersection(frame)
        guard let anchor=label?.rect ?? known?.search?.rect ?? area.map({CGRect(x:$0.minX,y:$0.minY,width:$0.width,height:0)}) else {return nil}
        let start=max(anchor.maxY,area?.minY ?? frame.minY)
        let locale=left.filter{$0.rect.midY>start && $0.rect.midY<frame.maxY && $0.rect.midX>=(area?.minX ?? frame.minX)}
        let stamps=locale.filter{$0.clock && $0.rect.minX>anchor.minX+60 && $0.rect.maxX<=(area?.maxX ?? frame.maxX)+4}
        let columns=stamps.sorted{$0.rect.maxX<$1.rect.maxX}.map{t in stamps.filter{abs($0.rect.maxX-t.rect.maxX)<max(12,t.rect.height)}}
        guard let clocks=columns.max(by:{$0.count<$1.count}),!clocks.isEmpty else {return nil}
        if locale.contains(where:{["搜索结果","搜索历史","最近搜索","历史搜索","聊天记录","查找聊天记录","searchresults"].contains($0.key) && $0.rect.minY<start+96 && $0.rect.midX<clocks[0].rect.minX}) {return nil}
        let reserved:Set<String>=["全部","未读","群聊","单聊","联系人","消息","消息列表","通讯录","文档","工作台","更多","置顶","会话","聊天记录","文件","视频","搜索","搜索结果","全部消息","最近联系人","聊天","搜索历史"]
        var pairs=[(Line,Line)]()
        for stamp in clocks.sorted(by:{$0.rect.midY<$1.rect.midY}) {
            let names=locale.filter { line in
                let r=line.rect
                return !line.clock && !reserved.contains(line.key) && !line.key.isEmpty &&
                    abs(r.midY-stamp.rect.midY)<max(6,max(r.height,stamp.rect.height)*0.58) &&
                    r.minX>=anchor.minX-16 && r.maxX<=stamp.rect.minX+3 && r.height>=stamp.rect.height*0.72
            }
            // Only a contiguous prefix can be numbered. A clipped last row
            // must not discard the readable rows above it.
            guard let name=names.min(by:{$0.rect.minX<$1.rect.minX}) else {break}
            if let first=pairs.first,abs(name.rect.minX-first.0.rect.minX)>max(17,first.0.rect.height) {break}
            if let previous=pairs.last {
                let gap=name.rect.midY-previous.0.rect.midY
                if gap<=max(23,previous.0.rect.height*1.45) || gap>=max(110,previous.0.rect.height*5) {break}
            }
            pairs.append((name,stamp))
        }
        guard let first=pairs.first,let last=pairs.last else {return nil}
        let firstTitle=first.0.rect
        guard firstTitle.minY-start<max(145,firstTitle.height*8) else {return nil}
        let nameX=firstTitle.minX
        let leftEdge=max(frame.minX,area?.minX ?? min(anchor.minX,nameX))
        let rightEdge=min(frame.maxX,clocks.map{$0.rect.maxX}.max()!+4)
        guard rightEdge-leftEdge>80,rightEdge<frame.midX+frame.width*0.07 else {return nil}
        if pairs.count==1 && area==nil {
            guard locale.contains(where:{abs($0.rect.minX-nameX)<10 && $0.rect.midY>firstTitle.maxY && $0.rect.midY<firstTitle.maxY+firstTitle.height*2 && $0.rect.midX<rightEdge}) else {return nil}
        }
        var result=ChatSurface()
        result.atTop=known?.atTop
        result.sidebar=CGRect(x:leftEdge,y:firstTitle.minY,width:rightEdge-leftEdge,height:last.0.rect.maxY-firstTitle.minY)
        for (line,time) in pairs {
            let counted=NameSearch.groupTitle(line.text) != line.text
            let group=counted || locale.contains{["群","群聊","内部群","外部群"].contains($0.key) && $0.rect.minX>=line.rect.maxX && $0.rect.maxX<time.rect.minX && abs($0.rect.midY-line.rect.midY)<8}
            result.rows.append(.init(name:counted ? NameSearch.groupTitle(line.text):line.text,rect:line.rect,group:group ? true:nil))
        }
        return result
    }
}

extension ChatVision {
    /// For a custom-drawn composer, require the actual thread title and a
    /// labelled send button. Never infer a focus point from a blank rectangle.
    static func composer(_ lines:[Line],frame:CGRect,flow:Delivery)->ChatSurface? {
        guard let chosen=flow.selected,flow.stage == .editor || flow.stage == .dispatch else {return nil}
        let headers=lines.filter{ line in
            line.rect.minX>(flow.sidebarRight ?? frame.minX+frame.width*0.20) && line.rect.midY<frame.minY+min(104,frame.height*0.18) &&
            (line.text==chosen.name || NameSearch.groupTitle(line.text)==chosen.name)
        }
        let buttons=lines.filter{ line in
            ["发送","send","发送(s)","发送（s）"].contains(line.key) && line.rect.midX>frame.minX+frame.width*0.70 &&
                line.rect.midY>frame.maxY-min(90,frame.height*0.16)
        }
        guard headers.count==1,buttons.count==1,let title=headers.first,let send=buttons.first else {return nil}
        let text=lines.filter { item in
            item.rect.minX>=title.rect.minX-26 && item.rect.midY>frame.maxY-min(184,frame.height*0.32) &&
            item.rect.maxY<send.rect.minY && item.rect.minX<send.rect.minX
        }.sorted{$0.rect.minY<$1.rect.minY}
        guard let line=text.last,line.rect.minX<title.rect.minX+70 else {return nil}
        let placeholder=["输入消息","请输入消息","输入消息…","输入消息...","请输入消息…","发送消息","输入文字","typeamessage","writeamessage","按enter发送","按回车发送"]
        var ui=ChatSurface()
        ui.header=title.text
        if NameSearch.groupTitle(title.text) != title.text {ui.headerGroup=true}
        ui.send=send.rect
        if flow.stage == .editor {
            guard placeholder.contains(line.key) else {return nil}
            ui.editor=(line.rect,"",false)
        } else {
            guard let expected=flow.editorRect,
                  expected.insetBy(dx:-12,dy:-8).contains(CGPoint(x:line.rect.minX,y:line.rect.midY)),
                  !placeholder.contains(line.key),line.text==flow.message.body else {return nil}
            ui.editor=(line.rect,line.text,true)
        }
        return ui
    }

    static func surface(_ data:Data,scene:Scene,flow:Delivery,known:ChatSurface?)throws->ChatSurface? {
        switch flow.stage {
        case .list:
            let labels=try lines(data,scene,sidebarOnly:true)
            return roster(labels,frame:scene.frame,known:known)
        case .editor,.dispatch:
            guard known?.editor==nil,flow.selected != nil else {return nil}
            let labels=try lines(data,scene,sidebarOnly:false)
            return composer(labels,frame:scene.frame,flow:flow)
        default:return nil
        }
    }

    /// A second frame, not a cached point, must still describe the same action.
    static func confirms(_ action:Action,flow:Delivery,scene:Scene,fresh:ChatSurface)->Bool {
        let p=action.point(scene.frame)
        switch flow.stage {
        case .list:
            guard let sidebar=fresh.sidebar,sidebar.contains(p),!fresh.searchResults else {return false}
            if action.action == .scroll {return action.dy == -1250 && !fresh.rows.isEmpty}
            guard action.action == .click,let obs=fresh.observation(for:flow,in:scene),
                  let row=fresh.rows.first(where:{$0.rect.contains(p)}),row.name==flow.recipient else {return false}
            var check=flow
            guard case .actions(let actions,.editor)=try? check.evaluate(obs,scene:scene),let next=actions.first,
                  row.rect.contains(next.point(scene.frame)),check.recipient==flow.recipient else {return false}
            return true
        case .editor,.dispatch:
            guard let obs=fresh.observation(for:flow,in:scene),flow.isReady(obs) else {return false}
            var check=flow
            guard case .actions(let actions,_)=try? check.evaluate(obs,scene:scene) else {return false}
            if action.action == .type {
                guard let field=fresh.editor?.rect,let original=flow.editorRect else {return false}
                return flow.stage == .editor && actions.contains(action) &&
                    field.contains(CGPoint(x:original.midX,y:original.midY))
            }
            let field=flow.stage == .editor ? fresh.editor?.rect : fresh.send
            return action.action == .click && field?.contains(p)==true && actions.first?.action == .click
        default:return false
        }
    }
}
