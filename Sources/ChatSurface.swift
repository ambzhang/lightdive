import AppKit
import ApplicationServices

/// AppKit coordinates are never mixed with AX coordinates. Both AX and Scene use
/// the global top-left origin. The normalised point is relative to this window.
struct ChatSurface {
    struct Row:Equatable {
        let name:String
        let rect:CGRect
        var currentThread=false
        var group:Bool?=nil
        func samePosition(as other:Row)->Bool {
            name==other.name && abs(rect.midX-other.rect.midX)<3 && abs(rect.midY-other.rect.midY)<3
        }
    }
    var sidebar:CGRect?
    var searchResults=false
    var atTop:Bool?
    var rows=[Row]()
    var header:String?
    var headerGroup:Bool?
    var search:(rect:CGRect,value:String?)?
    var editor:(rect:CGRect,value:String,focused:Bool)?
    var send:CGRect?
    var contacts=[Delivery.Candidate]()
    var typedSearchTitles=[String]()
    var sentText:String?
    var evidence:OutgoingEvidence?

    func observation(for flow:Delivery,in scene:Scene)->Delivery.Observation? {
        guard scene.bundle==flow.bundle,!scene.frame.isEmpty else {return nil}
        func point(_ r:CGRect)->(Double,Double)? {
            let p=CGPoint(x:r.midX,y:r.midY)
            guard !r.isEmpty,scene.frame.contains(p) else {return nil}
            return (Double((p.x-scene.frame.minX)/scene.frame.width)*1000,Double((p.y-scene.frame.minY)/scene.frame.height)*1000)
        }
        switch flow.stage {
        case .list:
            if let chosen=flow.visibleChoice {
                guard !searchResults,let sidebar else {return nil}
                let matches=rows.filter { row in
                    row.name==chosen.name && (row.group==nil || row.group==flow.isGroup || (flow.message.position != nil && chosen.group==nil)) &&
                    sidebar.contains(CGPoint(x:row.rect.midX,y:row.rect.midY))
                }
                // New messages can shift a unique choice while the user speaks.
                // Never silently change which of two identically named rows was picked.
                let current=matches.contains(chosen) ? chosen : (matches.count==1 && flow.canRelocate ? matches.first:nil)
                guard let current,let p=point(current.rect) else {return nil}
                var o=Delivery.Observation(state:"visible",x:p.0,y:p.1,name:chosen.name)
                o.fromSidebar=true
                o.sidebarRight=sidebar.maxX
                return o
            }
            if searchResults {return .init(state:"searchOpen")}
            guard let pos=flow.message.position,let n=pos.index,n>0,
                  let sidebar,let p=point(sidebar) else {return nil}
            let visible=rows.filter{$0.rect.intersects(sidebar)}.sorted{$0.rect.minY<$1.rect.minY}
            if atTop==false {
                var obs=Delivery.Observation(state:"belowTop",x:p.0,y:p.1)
                obs.topProbe=visible.first
                return obs
            }
            let eligible=pos.groupsOnly ? visible.filter{$0.group==true} : visible
            guard n<=eligible.count,let first=visible.first else {return nil}
            // Qt can recycle a scrolled list. Without a scrollbar, check whether
            // the same first row remains after scrolling to the top.
            if atTop==nil && flow.topProbe?.samePosition(as:first) != true {
                var obs=Delivery.Observation(state:"belowTop",x:p.0,y:p.1)
                obs.topProbe=first
                return obs
            }
            var result=[Delivery.Candidate]()
            for row in eligible.prefix(n) {
                guard !row.name.isEmpty,let center=point(row.rect),
                      sidebar.contains(CGPoint(x:row.rect.midX,y:row.rect.midY)) else {return nil}
                result.append(.init(name:row.name,x:center.0,y:center.1,direct:row.group.map{!$0},group:row.group))
            }
            var obs=Delivery.Observation(rows:result,state:"list")
            let anchor=eligible[n-1]
            obs.listAnchor=anchor
            obs.uniqueAnchor=visible.filter{$0.name==anchor.name}.count==1
            obs.contactTitles=visible.map(\.name)
            obs.fromSidebar=true
            obs.sidebarRight=sidebar.maxX
            return obs
        case .search:
            guard let search,let p=point(search.rect) else {return nil}
            return .init(state:"search",x:p.0,y:p.1,empty:search.value?.isEmpty ?? false)
        case .contact:
            guard searchResults,search?.value==flow.query else {return nil}
            var obs=Delivery.Observation(rows:contacts,state:"contact")
            obs.localRows=true
            obs.contactTitles=typedSearchTitles
            return obs
        case .editor,.dispatch,.verify:
            guard let header,!header.isEmpty,let editor,let p=point(editor.rect) else {return nil}
            let group=headerGroup ?? (NameSearch.groupTitle(header) != header || (scene.bundle != DirectMessage.weChatID && flow.isGroup))
            let direct = !group && (header==DirectMessage.fileHelper || flow.selected?.direct==true ||
                (flow.message.position != nil && !flow.isGroup))
            guard group != direct else {return nil}
            if flow.stage == .editor {
                var obs=Delivery.Observation(group:group,state:"editor",x:p.0,y:p.1,empty:editor.value.isEmpty,direct:direct,header:header)
                obs.editorRect=editor.rect
                return obs
            }
            if flow.stage == .verify {
                guard editor.value.isEmpty,let sentText else {return nil}
                return .init(group:group,state:"verify",empty:true,direct:direct,header:header,outgoing:sentText,sent:true,evidence:evidence)
            }
            guard editor.focused else {return nil}
            if let send,let button=point(send) {
                return .init(group:group,state:"dispatch",x:button.0,y:button.1,direct:direct,header:header,draft:editor.value,button:"send",evidence:evidence)
            }
            guard editor.value==flow.message.body else {return nil}
            return .init(group:group,state:"dispatch",direct:direct,header:header,draft:editor.value,button:"return",evidence:evidence)
        }
    }
}

