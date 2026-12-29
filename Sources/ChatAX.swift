import AppKit
import ApplicationServices

/// A semantic snapshot of one focused window. The parser needs neither an
/// application allow-list nor fixed screen coordinates. Elements are retained
/// only for the lifetime of a single observation or input check.
struct ChatLayout {
    struct Node {
        var role:String
        var rect:CGRect
        var title=""
        var value:String?
        var hints=""
        var parent:Int?=nil
        var focused=false
        var selected=false
        var enabled=true
        var element:AXUIElement?=nil
        var text:String {
            let source=title.isEmpty ? (value ?? "") : title
            return String(source.prefix(while:{!$0.isNewline})).trim
        }
        var metadata:String {(role+" "+hints).lowercased()}
        func contains(_ words:[String])->Bool {words.contains(where:metadata.contains)}
        var history:Bool {contains(["chat_message_list","message-list","messagelist","message_list","chat-history","chathistory","chat_history","消息记录","聊天记录","axlog","消息气泡","bubble","video","视频"])}
        var input:Bool {SearchUI.edits.contains(role) || contains(["contenteditable","axtextentry"])}
        var search:Bool {input && SearchUI.matches(metadata+" "+title)}
        var composer:Bool {input && !search && contains(["compose","chat-input","chat_input","message-input","message_input","messageinput","发送消息","输入消息","输入信息","输入文字","发消息","写消息","消息输入","回复","write a message","type a message","send a message","message to","text message","聊天输入","输入内容","发送给","im_editor","im-editor"])}
        var roster:Bool {contains(["conversation","session_list","session-list","sessionlist","chat-list","chat_list","chatlist","chats","会话","聊天列表","消息列表","最近聊天","联系人列表","最近联系","群聊列表","聊天栏","联系人和群","侧边栏","axsidebar","direct messages","channels","搜索结果","search-results","search_results"])}
        var listRole:Bool {["AXList","AXTable","AXOutline","AXScrollArea","AXGrid"].contains(role) || contains(["axlistbox","axtree"])}
        var rowRole:Bool {["AXRow","AXCell","AXListItem","AXLink","AXButton"].contains(role) || contains(["axlistitem","axoption","axoutlineitem","session_item","chat-item","chat_item","chatitem","conversation-item","conversation_item","conversationitem","recent-item","listitem"])}
        var group:Bool? {
            if contains(["群聊","群组","group chat","group-chat","group_chat","groupchat","channel-item"]) || NameSearch.groupTitle(text) != text {return true}
            if contains(["联系人","direct message","direct-message","contact-item","contact_item","单聊"]) {return false}
            return nil
        }
        // A disabled Send button still identifies an empty composer. Only
        // an enabled button may be returned as an action target.
        var conversationRow:Bool {hints.contains("edge-conv")}
        var sendLabel:Bool {
            guard role=="AXButton" else {return false}
            return ["发送","发 送","发送消息","send","send message"].contains(text.lowercased()) || contains(["send-button","send_button","sendbutton","btn_send","send-message-button"])
        }
        var isTitle:Bool {role=="AXHeading" || contains(["chat-title","chat_title","chattitle","conversation-title","conversation_title","会话标题","聊天标题","header-title","header_title","session-title","session_title","thread-title","axheading"])}
        var center:CGPoint {CGPoint(x:rect.midX,y:rect.midY)}
    }
    let frame:CGRect
    var nodes:[Node]
    struct Result {
        var ui=ChatSurface()
        var list:Int?
        var rows=[Int]()
        var search:Int?
        var editor:Int?
        var send:Int?
        var chat=false
    }
    func ancestor(_ index:Int,matching accept:(Node)->Bool)->Int? {
        var next:Int?=index
        while let i=next {
            if accept(nodes[i]) {return i}
            next=nodes[i].parent
        }
        return nil
    }
    func analyse(_ flow:Delivery?=nil) -> Result {
        var result=Result()
        let valid=nodes.indices.filter{!nodes[$0].rect.isEmpty && frame.contains(nodes[$0].center) && ancestor($0,matching:{$0.history}) == nil}
        let search=valid.filter { i in
            let n=nodes[i]
            guard n.enabled,n.input else {return false}
            if n.search {return true}
            guard let p=n.parent,nodes[p].role=="AXGroup",!n.composer else {return false}
            return SearchUI.matches(nodes[p].metadata+" "+nodes[p].title) && nodes[p].rect.height<=max(100,n.rect.height*3)
        }.min { a,b in
            if nodes[a].focused != nodes[b].focused {return nodes[a].focused}
            return nodes[a].rect.minX<nodes[b].rect.minX
        }
        if let i=search {
            result.search=i;result.ui.search=(nodes[i].rect,nodes[i].value)
        }
        let sendLabels=valid.filter{nodes[$0].sendLabel}
        let sends=sendLabels.filter{nodes[$0].enabled}
        let grouped=Set(valid.compactMap { i -> Int? in
            guard nodes[i].conversationRow else {return nil}
            return ancestor(i,matching:{$0.role=="AXList"})
        })
        let labels=valid.filter{nodes[$0].isTitle}
        let editors=valid.filter {i in
            let n=nodes[i]
            guard i != search,n.input,!n.search,n.enabled,n.value != nil else {return false}
            if n.composer {return true}
            if !grouped.isEmpty && ancestor(i,matching:{$0.role=="AXTable"}) != nil {return false}
            let related=sendLabels.contains{j in abs(nodes[j].rect.midY-n.rect.midY)<n.rect.height/2+95}
            return (related || (!labels.isEmpty && n.role=="AXTextArea")) && n.rect.midY>frame.midY
        }
        if let i=editors.count==1 ? editors.first : editors.first(where:{nodes[$0].focused}) {
            let field=nodes[i]
            result.editor=i;result.ui.editor=(field.rect,field.value!,field.focused)
            if let j=sends.min(by:{abs(nodes[$0].rect.midY-field.rect.midY)<abs(nodes[$1].rect.midY-field.rect.midY)}),
               abs(nodes[j].rect.midY-field.rect.midY)<field.rect.height/2+130 {
                result.send=j;result.ui.send=nodes[j].rect
            }
        }
        // Use the strongest list semantics. Plain tables are useful only in a
        // window with an independently identified message composer.
        var best=0
        for i in valid {
            let n=nodes[i]
            guard !n.input,!n.rowRole,n.rect.height>49,n.rect.width>75,
                  grouped.contains(i) || n.roster || (n.listRole && (result.editor != nil || (search != nil && flow != nil))) else {continue}
            if let e=result.editor,n.rect.contains(nodes[e].center) {continue}
            if !n.roster && (n.rect.midX>=frame.midX || n.rect.width>frame.width*0.67) {continue}
            var score=(n.roster ? 8 : 0)+(n.listRole ? 4 : 0)
            if grouped.contains(i) {score+=16}
            if n.contains(["搜索结果","search-results","search_results"]),flow?.stage == .contact {score+=12}
            if n.rect.midX<frame.midX {score+=1}
            if score>best {best=score;result.list=i}
        }
        if let list=result.list {
            let box=nodes[list].rect.intersection(frame)
            result.ui.sidebar=box
            result.ui.searchResults=(result.ui.search?.value?.isEmpty==false && (flow?.stage == .contact || nodes[list].contains(["搜索结果","search-results","search_results"])))
            let items=valid.filter{ $0 != list && box.contains(nodes[$0].center) && isChild($0,of:list) }
            let sorted=items.sorted {nodes[$0].rect.minY<nodes[$1].rect.minY}
            var section:Bool?
            for j in sorted {
                let n=nodes[j]
                if n.role=="AXScrollBar",let v=Double(n.value ?? "") {result.ui.atTop=v<=0.0001}
                if grouped.contains(list) {
                    if n.hints.contains("edge-group") {
                        switch n.text {
                        case "群聊","群组":section=true
                        case "单聊","联系人":section=false
                        default:section=nil
                        }
                    }
                    guard n.conversationRow,!n.title.trim.isEmpty else {continue}
                }
                if !n.conversationRow && ["群聊","群组","Groups","Group Chats"].contains(n.text) {section=true;continue}
                if !n.conversationRow && ["联系人","个人","Contacts","People"].contains(n.text) {section=false;continue}
                if ["聊天记录","消息记录","文件","文档","历史消息","Messages","Files","Chat History"].contains(n.text) && result.ui.searchResults {break}
                guard !n.input,n.rect.width>box.width*0.28,n.rect.height>=14,
                      n.conversationRow || n.rowRole || (n.role=="AXGroup" && n.parent==list && n.rect.height<=145) else {continue}
                if result.rows.contains(where:{isChild(j,of:$0) || abs(nodes[$0].rect.midY-n.rect.midY)<5}) {continue}
                let titles=items.filter { k in
                    let child=nodes[k]
                    return (child.role=="AXStaticText" || child.isTitle) && !child.text.isEmpty && isChild(k,of:j)
                }.sorted{ a,b in
                    let x=nodes[a],y=nodes[b]
                    if x.isTitle != y.isTitle {return x.isTitle}
                    return abs(x.rect.minY-y.rect.minY)<5 ? x.rect.minX<y.rect.minX : x.rect.minY<y.rect.minY
                }
                let name=n.conversationRow ? n.title.trim : (titles.first.map{nodes[$0].text} ?? n.text)
                guard !name.isEmpty else {continue}
                result.rows.append(j)
                let row=ChatSurface.Row(name:name,rect:n.rect,group:n.group ?? section)
                result.ui.rows.append(row)
                if n.selected {result.ui.header=name;result.ui.headerGroup=row.group}
                if result.ui.searchResults {
                    // A guessed recipient type is useful for navigation but
                    // not evidence of a contact or group in search history.
                    if row.group != nil {result.ui.typedSearchTitles.append(name)}
                    let group=row.group ?? (flow?.isGroup == true)
                    result.ui.contacts.append(.init(name:name,x:1000*(n.rect.midX-frame.minX)/frame.width,y:1000*(n.rect.midY-frame.minY)/frame.height,direct:!group,group:group))
                }
            }
        }
        if let e=result.editor {
            let field=nodes[e]
            let heading=valid.filter{i in
                let item=nodes[i]
                guard !item.text.isEmpty,item.rect.midY<field.rect.minY,
                      result.ui.sidebar?.contains(item.center) != true else {return false}
                return item.isTitle || (item.role=="AXStaticText" && item.rect.minY<frame.minY+frame.height*0.21 && item.rect.midX>=field.rect.minX && item.rect.midX<=field.rect.maxX)
            }.sorted{a,b in
                let left=nodes[a],right=nodes[b]
                if left.isTitle != right.isTitle {return left.isTitle}
                return left.rect.minY<right.rect.minY
            }.first
            if let i=heading,nodes[i].isTitle || result.ui.header == nil {
                result.ui.header=nodes[i].text;result.ui.headerGroup=nodes[i].group
            }
            if let flow,flow.stage == .verify || flow.stage == .dispatch {
                let body=flow.message.body
                if let list=result.list,grouped.contains(list) {
                    let bubbles=valid.filter { i in
                        let n=nodes[i]
                        return n.role=="AXTextArea" && n.rect.minX>nodes[list].rect.maxX &&
                            n.rect.maxY<field.rect.minY && ancestor(i,matching:{$0.role=="AXTable"}) != nil
                    }
                    func outgoing(_ i:Int)->Bool {nodes[i].value==body && nodes[i].rect.midX>field.center.x}
                    let last=bubbles.last.map(outgoing) ?? false
                    result.ui.evidence=OutgoingEvidence(source:.table,copies:bubbles.filter(outgoing).count,lastMatches:last)
                    if flow.stage == .verify,last,field.value=="",
                       let chosen=result.rows.first(where:{nodes[$0].selected}),
                       nodes[chosen].title==flow.recipient,nodes[chosen].value==body {
                        result.ui.sentText=body
                    }
                }
                let outgoing=nodes.indices.filter { i in
                    let n=nodes[i]
                    return i != e && !n.sendLabel && frame.contains(n.center) &&
                        n.contains(["outgoing","已发送","delivered","已送达","sent-message","message-sent","message_sent","sent message","发送成功"])
                }
                if !outgoing.isEmpty || result.ui.evidence==nil {
                    func matches(_ i:Int)->Bool {nodes[i].value==body || nodes[i].text==body}
                    let last=outgoing.last.map(matches) ?? false
                    result.ui.evidence=OutgoingEvidence(source:.labelled,copies:outgoing.filter(matches).count,lastMatches:last)
                    if flow.stage == .verify,last {result.ui.sentText=body}
                }
            }
        }
        result.chat=(result.editor != nil && (result.ui.header != nil || result.send != nil || nodes[result.editor!].composer)) ||
            (result.list.map{nodes[$0].roster}==true && !result.rows.isEmpty)
        return result
    }
    // A client update may replace a named native list with ordinary AX rows.
    // Reuse the cross-app reader only for a real conversation list, not a history pane.
    func conversationList(_ flow:Delivery)->Result? {
        let layout=analyse(flow)
        guard let list=layout.list,nodes[list].roster,!nodes[list].history,
              !layout.ui.searchResults,!layout.rows.isEmpty else {return nil}
        return layout
    }
    func isChild(_ child:Int,of parent:Int)->Bool {
        var i=nodes[child].parent
        while let k=i {if k==parent {return true};i=nodes[k].parent}
        return false
    }
}

enum ChatAX {
    static func hasChat(_ scene:Scene)->Bool {
        if scene.bundle==DirectMessage.weChatID {return true}
        return snapshot(scene,verify:false)?.analyse().chat==true
    }
    static func surface(_ flow:Delivery,_ scene:Scene)->ChatSurface? {
        guard flow.bundle==scene.bundle else {return nil}
        if scene.bundle==DirectMessage.weChatID {
            let native=WeChatAX.surface(flow,scene)
            if (flow.stage == .search && native?.search==nil) || (flow.stage == .contact && native?.observation(for:flow,in:scene)==nil) {
                return snapshot(scene,verify:false,searchOnly:flow.stage == .search)?.analyse(flow).ui ?? native
            }
            if flow.stage != .list || native?.searchResults==true || native?.rows.isEmpty==false {return native}
            return snapshot(scene,verify:false)?.conversationList(flow)?.ui ?? native
        }
        return snapshot(scene,verify:flow.stage == .verify || flow.stage == .dispatch,searchOnly:flow.stage == .search)?.analyse(flow).ui
    }
    private static func snapshot(_ scene:Scene,verify:Bool,searchOnly:Bool=false)->ChatLayout? {
        let app=AXUIElementCreateApplication(scene.pid)
        AXUIElementSetMessagingTimeout(app,0.085)
        // Some Qt windows temporarily report the application itself as the
        // focused element. Only substitute a window with the same on-screen frame.
        func matches(_ element:AXUIElement)->Bool {
            guard let box=WeChatAX.bounds(element),!box.isEmpty else {return false}
            return abs(box.midX-scene.frame.midX)<5 && abs(box.midY-scene.frame.midY)<5
        }
        func matchingWindow()->AXUIElement? {
            if let focused=Controls.elt(app,kAXFocusedWindowAttribute),matches(focused) {return focused}
            if let main=Controls.elt(app,kAXMainWindowAttribute),matches(main) {return main}
            let matching=(Controls.attr(app,kAXWindowsAttribute) as? [AXUIElement] ?? []).filter(matches)
            return matching.count==1 ? matching.first:nil
        }
        guard let root=matchingWindow() else {return nil}
        let frame=scene.frame
        // A custom search overlay can expose its focused field before it
        // joins the window's children. Verify ownership and metadata on every
        // read, including the final pre-input check.
        if searchOnly,let field=SearchUI.focused(scene),
           let owner=Controls.elt(field,kAXWindowAttribute),CFEqual(owner,root),
           let rect=WeChatAX.bounds(field),let value=Controls.attr(field,kAXValueAttribute) as? String,
           (Controls.attr(field,kAXEnabledAttribute) as? Bool) != false,
           (Controls.attr(field,kAXFocusedAttribute) as? Bool)==true {
            let node=ChatLayout.Node(role:"AXTextField",rect:rect,value:value,hints:"AXSearchField",focused:true,element:field)
            return ChatLayout(frame:frame,nodes:[node])
        }
        let attrs=[kAXRoleAttribute,kAXSubroleAttribute,kAXIdentifierAttribute,kAXTitleAttribute,
                   kAXDescriptionAttribute,kAXPlaceholderValueAttribute,kAXHelpAttribute,kAXValueAttribute,
                   kAXPositionAttribute,kAXSizeAttribute,kAXFocusedAttribute,kAXSelectedAttribute,
                   kAXEnabledAttribute,kAXChildrenAttribute,"AXDOMIdentifier","AXDOMClassList","AXRoleDescription"]
        var layout=ChatLayout(frame:scene.frame,nodes:[])
        var nodes=[(root,Int?.none)]
        let deadline=tick()+0.68
        var cursor=0
        while cursor<nodes.count && cursor<1250 {
            if Task.isCancelled {return nil}
            if tick()>deadline {break}
            let (el,parent)=nodes[cursor];cursor+=1
            var values:CFArray?
            guard AXUIElementCopyMultipleAttributeValues(el,attrs as CFArray,AXCopyMultipleAttributeOptions(rawValue:0),&values) == .success,
                  let arr=values as? [Any],arr.count==attrs.count else {continue}
            func string(_ i:Int)->String {(arr[i] as? String)?.trim ?? ""}
            var pos=CGPoint.zero,size=CGSize.zero
            if CFGetTypeID(arr[8] as CFTypeRef)==AXValueGetTypeID() {_=AXValueGetValue(arr[8] as! AXValue,.cgPoint,&pos)}
            if CFGetTypeID(arr[9] as CFTypeRef)==AXValueGetTypeID() {_=AXValueGetValue(arr[9] as! AXValue,.cgSize,&size)}
            let box=CGRect(origin:pos,size:size)
            let hints=([1,2,3,4,5,6,14,16].map(string)+(arr[15] as? [String] ?? [])).joined(separator:" ")
            let role=string(0)
            let value=(arr[7] as? String) ?? (arr[7] as? NSNumber)?.stringValue
            let title=string(3).isEmpty || (string(2).contains("edge-conv") && !string(4).isEmpty) ? string(4) : string(3)
            let item=ChatLayout.Node(role:role,rect:box,title:title,value:value,hints:hints,parent:parent,
                                     focused:arr[10] as? Bool == true,selected:arr[11] as? Bool == true,
                                     enabled:arr[12] as? Bool != false,element:el)
            let index=layout.nodes.count
            layout.nodes.append(item)
            if item.history && !verify {continue}
            if role=="AXTable" && !item.enabled && !verify && scene.bundle=="com.alibaba.DingTalkMac" {continue}
            if searchOnly && (role=="AXRow" || role=="AXCell" || role=="AXListItem") && item.rowRole {continue}
            guard let children=arr[13] as? [AXUIElement],!children.isEmpty else {continue}
            if role=="AXToolbar" && !box.intersects(frame) {continue}
            if ["AXMenuBar","AXTabGroup"].contains(role) && item.contains(["tab strip","标签页栏","标签栏"]) {continue}
            if item.history && verify {
                for child in children.suffix(3) {nodes.append((child,index))}
            } else {
                for child in children.prefix(250) {nodes.append((child,index))}
            }
        }
        // A long roster can exceed the scan budget after its search bar has
        // already been identified. Partial contact lists must never be ranked.
        guard cursor==nodes.count || searchOnly else {return nil}
        // Keep web controls scoped to the document. Browser tabs and the
        // address bar are outside it, even if their labels also say "search".
        if SearchUI.browser(scene.bundle),let web=layout.nodes.firstIndex(where:{$0.role=="AXWebArea" && $0.rect.intersects(frame)}) {
            for i in layout.nodes.indices where i != web && !layout.isChild(i,of:web) {
                layout.nodes[i].rect=CGRect.null
            }
        } else if searchOnly && SearchUI.browser(scene.bundle) {return nil}
        return layout
    }
    // Re-read the focused window immediately before acting. Pointer positions
    // must still belong to the observed row or the intended input control.
    static func prepare(_ action:Action,flow:Delivery,scene:Scene)throws ->Bool {
        guard flow.bundle==scene.bundle else {throw UnconfirmedTarget()}
        let native=scene.bundle==DirectMessage.weChatID
        if native {
            do {return try WeChatAX.prepare(action,flow:flow,scene:scene)}
            catch is UnconfirmedTarget {
                guard [.list,.search,.contact].contains(flow.stage) else {throw UnconfirmedTarget()}
            }
        }
        guard let tree=snapshot(scene,verify:false,searchOnly:flow.stage == .search) else {throw UnconfirmedTarget()}
        let state:ChatLayout.Result
        if native && flow.stage == .list {
            guard let list=tree.conversationList(flow) else {throw UnconfirmedTarget()}
            state=list
        } else {
            state=tree.analyse(flow)
            if native && flow.stage == .contact {
                guard state.ui.searchResults,state.ui.search?.value==flow.query,let i=state.list,tree.nodes[i].roster else {throw UnconfirmedTarget()}
            }
        }
        let app=AXUIElementCreateApplication(scene.pid)
        AXUIElementSetMessagingTimeout(app,0.08)
        let p=action.point(scene.frame)
        func node(_ index:Int?)throws->ChatLayout.Node {
            guard let index else {throw UnconfirmedTarget()}
            return tree.nodes[index]
        }
        func owns(_ target:ChatLayout.Node)->Bool {
            guard let el=target.element,target.rect.insetBy(dx:-1,dy:-1).contains(p) else {return false}
            var leaf:AXUIElement?
            guard AXUIElementCopyElementAtPosition(app,Float(p.x),Float(p.y),&leaf) == .success else {return false}
            for _ in 0..<32 {
                guard let current=leaf else {break}
                if native {
                    let id=(Controls.attr(current,kAXIdentifierAttribute) as? String ?? "").lowercased()
                    if id=="chat_message_list" || id.contains("video") {return false}
                }
                if CFEqual(current,el) {return true}
                let role=Controls.attr(current,kAXRoleAttribute) as? String
                if action.action != .scroll && (role=="AXButton" || role=="AXLink") {return false}
                leaf=Controls.elt(current,kAXParentAttribute)
            }
            return false
        }
        switch flow.stage {
        case .list,.contact:
            if action.action == .key,action.value=="escape",state.ui.searchResults {return false}
            if action.action == .scroll,let i=state.list,owns(tree.nodes[i]) {return false}
            guard let k=state.ui.rows.firstIndex(where:{$0.name==flow.recipient && $0.rect.contains(p)}) else {throw UnconfirmedTarget()}
            let row=tree.nodes[state.rows[k]]
            if flow.stage == .list,action.action == .click,row.conversationRow,
               row.title==flow.recipient,let el=row.element {
                if row.selected {return true}
                if AXUIElementPerformAction(el,kAXPickAction as CFString) == .success {return true}
            }
            guard owns(row) else {throw UnconfirmedTarget()}
        case .search,.editor,.dispatch:
            let field=try node(flow.stage == .search ? state.search:state.editor)
            guard let el=field.element else {throw UnconfirmedTarget()}
            if flow.stage != .search {
                guard let title=state.ui.header,NameSearch(flow.recipient).matches(title,group:flow.isGroup),
                      field.value==(flow.stage == .dispatch ? flow.message.body:"") else {throw UnconfirmedTarget()}
            }
            if action.action == .click && flow.stage != .dispatch {
                if field.focused {return true}
                if AXUIElementSetAttributeValue(el,kAXFocusedAttribute as CFString,kCFBooleanTrue) == .success,
                   (Controls.attr(el,kAXFocusedAttribute) as? Bool)==true {return true}
                guard owns(field) else {throw UnconfirmedTarget()}
                return false
            }
            guard field.focused else {throw UnconfirmedTarget()}
            if action.action == .click {
                guard flow.stage == .dispatch,owns(try node(state.send)) else {throw UnconfirmedTarget()}
            }
        case .verify:throw UnconfirmedTarget()
        }
        return false
    }
}
