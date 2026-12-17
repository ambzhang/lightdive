import AppKit
import ApplicationServices

// Use field metadata only. The text someone has typed is never a search label.
enum SearchUI {
    static let edits=["AXSearchField","AXTextField","AXTextArea","AXComboBox"]
    static func requested(_ term:String)->Bool {
        ["搜索框","搜索栏","搜索输入框","搜索条","查找框","查询框","检索框","searchbox","searchfield"].contains(SpeechBoundary.key(term))
    }
    static func browser(_ bundle:String)->Bool {
        ["com.apple.Safari","com.google.Chrome","com.microsoft.edgemac","org.mozilla.firefox","com.brave.Browser","company.thebrowser.Browser"].contains(bundle)
    }
    static func matches(_ description:String)->Bool {
        let t=description.lowercased()
        if ["address and search","address bar","地址和搜索","地址栏","地址与搜索","omnibox","location bar","urlbar","url bar","搜索或输入网址","search or enter","搜索聊天记录","搜索结果","search results"].contains(where:t.contains) {return false}
        return ["搜索","查找","搜一搜","搜素","搜尋","搜尋欄","查询","检索","search","find contacts","find people","find in","findfield","find_field","find-field","找人","找群"].contains(where:t.contains)
    }
    static func launcher(_ title:String)->Bool {
        let t=SpeechBoundary.key(title).trimmingCharacters(in:CharacterSet(charactersIn:"…🔍🔎"))
        return ["搜索","搜一搜","搜索联系人","查找联系人","搜索联系人和群聊","全局搜索","搜索或提问","搜尋","search","searchcontacts","searchpeople","opensearch","打开搜索","查找","检索","查询"].contains(t) ||
            ["搜索⌘","搜索(⌘","搜索（⌘","search⌘","search(⌘","搜索或提问("].contains(where:t.hasPrefix)
    }
    static func field(_ el:AXUIElement)->Bool {
        let attrs=[kAXRoleAttribute,kAXSubroleAttribute,kAXIdentifierAttribute,kAXTitleAttribute,kAXDescriptionAttribute,kAXPlaceholderValueAttribute,kAXHelpAttribute,"AXDOMIdentifier","AXRoleDescription"]
        var values:CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el,attrs as CFArray,AXCopyMultipleAttributeOptions(rawValue:0),&values) == .success,
              let a=values as? [Any],let role=a.first as? String,edits.contains(role) else {return false}
        return matches(a.compactMap{$0 as? String}.joined(separator:" "))
    }
    static func focused(_ scene:Scene)->AXUIElement? {
        let app=AXUIElementCreateApplication(scene.pid)
        AXUIElementSetMessagingTimeout(app,0.06)
        guard let el=Controls.elt(app,kAXFocusedUIElementAttribute),field(el),
              let rect=WeChatAX.bounds(el),scene.frame.contains(CGPoint(x:rect.midX,y:rect.midY)) else {return nil}
        if browser(scene.bundle) {
            var ancestor=Controls.elt(el,kAXParentAttribute)
            for _ in 0..<36 {
                guard let parent=ancestor else {return nil}
                if Controls.attr(parent,kAXRoleAttribute) as? String=="AXWebArea" {return el}
                ancestor=Controls.elt(parent,kAXParentAttribute)
            }
            return nil
        }
        return el
    }
}

struct SearchPanel {
    var fields=[LocalOption]()
    var buttons=[LocalOption]()

    // One AX request per node. Prefer the visible document and skip large
    // histories and tab strips rather than walking them before the toolbar.
    static func read(_ scene:Scene)->Self {
        var panel=Self()
        guard Access.control,!scene.frame.isEmpty else {return panel}
        let app=AXUIElementCreateApplication(scene.pid)
        AXUIElementSetMessagingTimeout(app,0.075)
        guard let root=Controls.elt(app,kAXFocusedWindowAttribute) else {return panel}
        let keys=[kAXRoleAttribute,kAXSubroleAttribute,kAXIdentifierAttribute,kAXTitleAttribute,kAXDescriptionAttribute,kAXPlaceholderValueAttribute,kAXHelpAttribute,"AXDOMIdentifier","AXRoleDescription",kAXEnabledAttribute,kAXChildrenAttribute]
        let web=SearchUI.browser(scene.bundle)
        var stack=[(Controls.attachedSheet(root) ?? root,false,false)]
        let until=tick()+0.42
        var visited=0
        while let (el,inside,wrapper)=stack.popLast(),visited<950,tick()<until,!Task.isCancelled {
            visited+=1
            var values:CFArray?
            guard AXUIElementCopyMultipleAttributeValues(el,keys as CFArray,AXCopyMultipleAttributeOptions(rawValue:0),&values) == .success,
                  let a=values as? [Any],a.count==keys.count else {continue}
            func text(_ i:Int)->String {(a[i] as? String)?.trim ?? ""}
            let role=text(0),id=text(2).lowercased(),document=inside || role=="AXWebArea"
            if ["AXMenuBar","AXScrollBar"].contains(role) || ["chat_message_list","session_list","search_list"].contains(id) {continue}
            let hints=(0...8).map(text).joined(separator:" ")
            let edit=SearchUI.edits.contains(role)
            let search=SearchUI.matches(hints)
            let field=edit && (search || wrapper)
            let button=["AXButton","AXMenuButton","AXPopUpButton","AXLink","AXDisclosureTriangle"].contains(role) &&
                ((3...6).contains{SearchUI.launcher(text($0))} || ["search_button","search-button","searchbutton","btn_search","open-search","search_trigger"].contains(id))
            if (!web || document),a[9] as? Bool != false,(field || button),let box=WeChatAX.bounds(el),
               scene.frame.contains(CGPoint(x:box.midX,y:box.midY)) {
                let option=LocalOption(label:field ? "搜索框":"搜索",x:(box.midX-scene.frame.minX)*1000/scene.frame.width,
                                       y:(box.midY-scene.frame.minY)*1000/scene.frame.height)
                if field && !panel.fields.contains(option) {panel.fields.append(option)}
                if button && !panel.buttons.contains(option) {panel.buttons.append(option)}
                continue
            }
            if let children=a[10] as? [AXUIElement] {
                let group=role=="AXGroup" && search && children.count<=5
                for child in children.prefix(950-visited).reversed() {stack.append((child,document,group))}
            }
        }
        panel.fields=LocalOption.ordered(panel.fields)
        panel.buttons=LocalOption.ordered(panel.buttons)
        return panel
    }
}

extension SearchUI {
    static func hit(_ option:LocalOption,in scene:Scene)->Bool {
        let app=AXUIElementCreateApplication(scene.pid)
        AXUIElementSetMessagingTimeout(app,0.055)
        let frame=scene.frame
        var next:AXUIElement?
        guard let window=Controls.elt(app,kAXFocusedWindowAttribute),
              AXUIElementCopyElementAtPosition(app,Float(frame.minX+option.x*frame.width/1000),
                                              Float(frame.minY+option.y*frame.height/1000),&next) == .success else {return false}
        var control=false,inside = !browser(scene.bundle)
        for _ in 0..<32 {
            guard let el=next else {return false}
            if CFEqual(el,window) {return control && inside}
            let role=Controls.attr(el,kAXRoleAttribute) as? String ?? ""
            let id=(Controls.attr(el,kAXIdentifierAttribute) as? String ?? "").lowercased()
            if ["chat_message_list","session_list","search_list"].contains(id) || id.contains("video") {return false}
            if role=="AXWebArea" {inside=true}
            if ["AXButton","AXMenuButton","AXPopUpButton","AXDisclosureTriangle"].contains(role) || edits.contains(role) {control=true}
            next=Controls.elt(el,kAXParentAttribute)
        }
        return false
    }
}
