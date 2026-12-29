import AppKit
import ApplicationServices

enum WeChatAX {
    static func bounds(_ el:AXUIElement)->CGRect? {
        guard let a=Controls.attr(el,kAXPositionAttribute),let b=Controls.attr(el,kAXSizeAttribute),
              CFGetTypeID(a)==AXValueGetTypeID(),CFGetTypeID(b)==AXValueGetTypeID() else {return nil}
        var origin=CGPoint.zero,size=CGSize.zero
        guard AXValueGetValue(a as! AXValue,.cgPoint,&origin),AXValueGetValue(b as! AXValue,.cgSize,&size),
              size.width>2,size.height>2 else {return nil}
        return CGRect(origin:origin,size:size)
    }
    static func heading(_ el:AXUIElement)->String? {
        for attr in [kAXValueAttribute,kAXTitleAttribute,kAXDescriptionAttribute] {
            if let value=Controls.attr(el,attr) as? String,!value.trim.isEmpty {return value.trim}
        }
        return nil
    }
    private static func results(_ list:AXUIElement,in frame:CGRect,area:CGRect,until end:Double)->[Delivery.Candidate] {
        let children=Controls.attr(list,kAXChildrenAttribute) as? [AXUIElement] ?? []
        var section:Bool?,matches=[Delivery.Candidate]()
        for row in children {
            if Task.isCancelled || tick()>end {return []}
            guard let value=heading(row),let name=value.components(separatedBy:.newlines).first?.trim,!name.isEmpty else {continue}
            if ["联系人","好友","Contacts","Friends"].contains(name) {section=false;continue}
            if ["群聊","Group Chats"].contains(name) {section=true;continue}
            if ["聊天记录","搜索聊天记录","Chat History","公众号","小程序","网络结果","搜一搜","更多"].contains(name) {section=nil;continue}
            guard let r=bounds(row),area.contains(CGPoint(x:r.midX,y:r.midY)),frame.contains(CGPoint(x:r.midX,y:r.midY)) else {continue}
            guard let isGroup=section ?? (name==DirectMessage.fileHelper ? false : nil) else {continue}
            matches.append(.init(name:name,x:1000*(r.midX-frame.minX)/frame.width,y:1000*(r.midY-frame.minY)/frame.height,direct:!isGroup,group:isGroup))
        }
        return matches
    }
    static func observe(_ flow:Delivery,_ scene:Scene)->Delivery.Observation? {
        surface(flow,scene)?.observation(for:flow,in:scene)
    }
    static func surface(_ flow:Delivery,_ scene:Scene)->ChatSurface? {
        guard scene.bundle==DirectMessage.weChatID else {return nil}
        let app=AXUIElementCreateApplication(scene.pid)
        AXUIElementSetMessagingTimeout(app,0.10)
        guard let root=Controls.elt(app,kAXFocusedWindowAttribute),let frame=bounds(root),
              abs(frame.midX-scene.frame.midX)<5,abs(frame.midY-scene.frame.midY)<5 else {return nil}
        var ui=ChatSurface(),editors=[AXUIElement]()
        let end=tick()+0.45
        var stack=[root]
        while let item=stack.popLast() {
            if Task.isCancelled || tick()>end {return nil}
            let id=Controls.attr(item,kAXIdentifierAttribute) as? String ?? ""
            if id=="chat_message_list" {
                if flow.stage == .dispatch || flow.stage == .verify,
                   let children=Controls.attr(item,kAXChildrenAttribute) as? [AXUIElement] {
                    // Inspect only a bounded suffix. The two observations use
                    // the same evidence even if the composer changed height.
                    var copies=0,last=false
                    for bubble in children.suffix(4) {
                        let status=Controls.attr(bubble,kAXDescriptionAttribute) as? String
                        last=["已发送","Sent"].contains(status ?? "") &&
                            (Controls.attr(bubble,kAXValueAttribute) as? String)==flow.message.body
                        if last {copies+=1}
                    }
                    ui.evidence=OutgoingEvidence(source:.native,copies:copies,lastMatches:last)
                    if flow.stage == .verify,last {ui.sentText=flow.message.body}
                }
                continue
            }
            if id=="search_list" {
                if let area=bounds(item),area.intersects(frame) {
                    ui.searchResults=true
                    if flow.stage == .contact {
                        ui.contacts=results(item,in:frame,area:area,until:end)
                        ui.typedSearchTitles=ui.contacts.map(\.name)
                    }
                }
                continue
            }
            if id=="session_list" {
                guard flow.stage == .list,let area=bounds(item),area.intersects(frame) else {continue}
                ui.sidebar=area.intersection(frame)
                let children=(Controls.attr(item,kAXVisibleChildrenAttribute) as? [AXUIElement]).flatMap{$0.isEmpty ? nil:$0}
                    ?? (Controls.attr(item,kAXChildrenAttribute) as? [AXUIElement]) ?? []
                var scroll=Controls.elt(item,kAXVerticalScrollBarAttribute)
                var pending=Array(children.reversed())
                while let child=pending.popLast() {
                    if Task.isCancelled || tick()>end {return nil}
                    let key=Controls.attr(child,kAXIdentifierAttribute) as? String ?? ""
                    if key.hasPrefix("session_item_"),let rect=bounds(child) {
                        let name=String(key.dropFirst("session_item_".count)).trim
                        if !name.isEmpty {ui.rows.append(.init(name:name,rect:rect))}
                    } else if (Controls.attr(child,kAXRoleAttribute) as? String)=="AXScrollBar",
                              (Controls.attr(child,kAXOrientationAttribute) as? String)=="AXVerticalOrientation" {scroll=child}
                    else if key != "chat_message_list",!key.contains("video"),
                            let nested=Controls.attr(child,kAXChildrenAttribute) as? [AXUIElement] {
                        pending.append(contentsOf:nested.reversed())
                    }
                }
                if let scroll,let value=Controls.attr(scroll,kAXValueAttribute) as? NSNumber {
                    ui.atTop=value.doubleValue<=0.0001
                }
                continue
            }
            if flow.stage == .list,id=="big_title_line_h_view" {ui.header=heading(item)}
            if flow.stage != .list {
                let role=Controls.attr(item,kAXRoleAttribute) as? String
                if id=="big_title_line_h_view" {
                    ui.header=heading(item)
                } else if SearchUI.edits.contains(role ?? "") {
                    if SearchUI.field(item),let rect=bounds(item),frame.contains(CGPoint(x:rect.midX,y:rect.midY)) {
                        let value=Controls.attr(item,kAXValueAttribute) as? String
                        ui.search=(rect,value)
                        if flow.stage == .search {return ui}
                    } else if role=="AXTextArea",let rect=bounds(item),rect.midX>frame.minX+frame.width*0.4,
                              rect.midY>frame.minY+frame.height*0.6 {editors.append(item)}
                } else if role=="AXButton",["发送","Send"].contains(Controls.label(item)),
                          (Controls.attr(item,kAXEnabledAttribute) as? Bool)==true,
                          let rect=bounds(item),rect.midX>frame.midX,rect.midY>frame.midY {ui.send=rect}
            }
            if let children=Controls.attr(item,kAXChildrenAttribute) as? [AXUIElement] {
                stack.append(contentsOf:children.reversed())
            }
        }
        if ui.searchResults && [.editor,.dispatch,.verify].contains(flow.stage) {return nil}
        if editors.count==1,let e=editors.first,let rect=bounds(e),
           (Controls.attr(e,kAXChildrenAttribute) as? [AXUIElement] ?? []).isEmpty,
           let value=Controls.attr(e,kAXValueAttribute) as? String {
            ui.editor=(rect,value,(Controls.attr(e,kAXFocusedAttribute) as? Bool)==true)
        }
        return ui
    }
}

// The window owner alone does not establish which region will receive a click.
// Inspect the live hit path. Only a proven composer may receive message text.
struct UnconfirmedTarget:Error {
    let site:String
    init(file:String=#fileID,line:Int=#line) {
        site=String(file.split(separator:"/").last ?? "unknown")+"#"+String(line)
    }
}
extension WeChatAX {
    struct Hit {
        var ids=[String]()
        var captions=[String]()
        var inHistory:Bool {
            ids.contains { id in
                id=="chat_message_list" || id.lowercased().contains("video") || id.hasPrefix("message_item_")
            }
        }
        func confirms(_ name:String,search:Bool)->Bool {
            guard !inHistory,!name.isEmpty else {return false}
            if search {
                return ids.contains("search_list") && captions.contains(name)
            }
            guard let index=ids.firstIndex(of:"session_item_"+name),
                  let list=ids.firstIndex(of:"session_list") else {return false}
            return index<list
        }
    }
    // True means AX already put focus on the verified field. Omit the mouse event.
    static func prepare(_ a:Action,flow:Delivery,scene:Scene)throws ->Bool {
        guard flow.bundle==DirectMessage.weChatID else {return false}
        if flow.stage == .list,a.action == .key,a.value=="escape" {return false}
        let app=AXUIElementCreateApplication(scene.pid)
        AXUIElementSetMessagingTimeout(app,0.08)
        guard let root=Controls.elt(app,kAXFocusedWindowAttribute),
              let frame=bounds(root),abs(frame.midX-scene.frame.midX)<5,abs(frame.midY-scene.frame.midY)<5 else {throw UnconfirmedTarget()}
        let p=a.point(scene.frame)
        var leaf:AXUIElement?
        if a.action.positioned {
            guard AXUIElementCopyElementAtPosition(app,Float(p.x),Float(p.y),&leaf) == .success else {throw UnconfirmedTarget()}
        } else {leaf=Controls.elt(app,kAXFocusedUIElementAttribute)}
        var hit=Hit(),field:AXUIElement?,button=false,reachedRoot=false
        for _ in 0..<22 {
            guard let el=leaf else {break}
            if CFEqual(el,root) {reachedRoot=true;break}
            let id=Controls.attr(el,kAXIdentifierAttribute) as? String ?? ""
            let role=Controls.attr(el,kAXRoleAttribute) as? String ?? ""
            hit.ids.append(id)
            if hit.inHistory {throw UnconfirmedTarget()}
            if flow.stage == .contact,let first=heading(el)?.components(separatedBy:.newlines).first {
                hit.captions.append(first.trim)
            }
            if role=="AXButton" && flow.stage == .dispatch,
               ["发送","Send"].contains(Controls.label(el)),
               (Controls.attr(el,kAXEnabledAttribute) as? Bool)==true {button=true}
            if SearchUI.edits.contains(role) {
                let search=SearchUI.field(el)
                if flow.stage == .search && search {field=el}
                if [.editor,.dispatch].contains(flow.stage),!search,role=="AXTextArea",let r=bounds(el),
                   frame.contains(CGPoint(x:r.midX,y:r.midY)),r.midX>frame.minX+frame.width*0.4,r.midY>frame.minY+frame.height*0.6 {field=el}
            }
            leaf=Controls.elt(el,kAXParentAttribute)
        }
        guard reachedRoot,!hit.inHistory else {throw UnconfirmedTarget()}
        switch flow.stage {
        case .list:
            if a.action == .scroll,hit.ids.contains("session_list") {return false}
            guard hit.confirms(flow.recipient,search:false) else {throw UnconfirmedTarget()}
        case .contact:
            guard hit.confirms(flow.recipient,search:true) else {throw UnconfirmedTarget()}
        case .editor,.search:
            guard let field else {throw UnconfirmedTarget()}
            if flow.stage == .editor,(Controls.attr(field,kAXValueAttribute) as? String) != "" {throw UnconfirmedTarget()}
            if a.action == .click {
                if (Controls.attr(field,kAXFocusedAttribute) as? Bool)==true {return true}
                if AXUIElementSetAttributeValue(field,kAXFocusedAttribute as CFString,kCFBooleanTrue) == .success,
                   (Controls.attr(field,kAXFocusedAttribute) as? Bool)==true {return true}
            } else if (Controls.attr(field,kAXFocusedAttribute) as? Bool) != true {throw UnconfirmedTarget()}
        case .dispatch:
            if a.action == .click {
                guard button,let focused=Controls.elt(app,kAXFocusedUIElementAttribute),
                      (Controls.attr(focused,kAXRoleAttribute) as? String)=="AXTextArea",
                      (Controls.attr(focused,kAXValueAttribute) as? String)==flow.message.body else {throw UnconfirmedTarget()}
            } else {
                guard let field,a.value=="return",(Controls.attr(field,kAXFocusedAttribute) as? Bool)==true,
                      (Controls.attr(field,kAXValueAttribute) as? String)==flow.message.body else {throw UnconfirmedTarget()}
            }
        case .verify:throw UnconfirmedTarget()
        }
        return false
    }
}
