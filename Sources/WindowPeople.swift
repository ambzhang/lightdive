import Foundation

extension ChatVision {
    /// Full-window recognition supplies evidence. Only a conversation title or
    /// a row of the actual roster can address a message. A word in history,
    /// a preview, an account badge or a search field never identifies a row.
    static func windowPeople(_ lines:[Line],frame:CGRect,known:ChatSurface?,flow:Delivery)->[ChatSurface.Row] {
        guard !frame.isEmpty,known?.searchResults != true else {return []}
        let visual=roster(lines,frame:frame,known:known)
        var rows=[ChatSurface.Row]()
        if let known,let sidebar=known.sidebar {
            rows=known.rows.filter{row in
                let center=CGPoint(x:row.rect.midX,y:row.rect.midY)
                return sidebar.contains(center) && frame.contains(center) && !row.name.trim.isEmpty
            }
        }
        // An AX label wins over a second transcription of the same physical row.
        // An OCR title with no AX counterpart remains independently actionable.
        for row in visual?.rows ?? [] {
            let center=CGPoint(x:row.rect.midX,y:row.rect.midY)
            if rows.contains(where:{ item in
                item.rect.contains(center) || (item.name==row.name && abs(item.rect.midY-row.rect.midY)<max(12,item.rect.height*0.5))
            }) {continue}
            rows.append(row)
        }
        func addCurrent(_ raw:String,group:Bool?,box:CGRect) {
            let name=NameSearch.groupTitle(raw.trim)
            guard !name.isEmpty,!rows.contains(where:{NameSearch.groupTitle($0.name)==name}) else {return}
            let isGroup=raw.trim != name ? true:group
            rows.append(.init(name:name,rect:box,currentThread:true,group:isGroup))
        }
        if let title=known?.header,!title.trim.isEmpty {
            addCurrent(title,group:known?.headerGroup,box:CGRect(origin:frame.origin,size:.zero))
        } else {
            // Reuse the composer parser, so that a floating name in a conversation,
            // a title in account chrome or an old preview cannot masquerade as a thread.
            let edge=known?.sidebar?.maxX ?? visual?.sidebar?.maxX ?? frame.minX+frame.width*0.20
            let matcher=SpokenMatch(flow.recipient)
            for line in lines where line.rect.minX>edge && line.rect.midY<frame.minY+min(104,frame.height*0.18) {
                let name=NameSearch.groupTitle(line.text)
                guard matcher.score(name,phonetic:!flow.isGroup)>=SpokenMatch.minimum else {continue}
                var probe=flow
                probe.selectVisible(.init(name:name,rect:line.rect,currentThread:true))
                probe.sidebarRight=edge
                guard let thread=composer(lines,frame:frame,flow:probe) else {continue}
                addCurrent(line.text,group:thread.headerGroup,box:line.rect)
            }
        }
        return rows
    }
}
