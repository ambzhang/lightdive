import Foundation

/// An ordinal refers to a row of the conversation list, never a search term.
struct ConversationPosition:Equatable {
    /// nil refers to the active conversation rather than a numbered row.
    let index:Int?
    let groupsOnly:Bool
    let application:String?

    var label:String { index.map{"聊天列表第\($0)" + (groupsOnly ? "个群聊":"条会话")} ?? "当前会话" }
    var instruction:String { index.map{"定位第\($0)" + (groupsOnly ? "个群聊":"条会话")} ?? "核对当前会话" }

    static func parse(_ raw:String)->Self? {
        var s=raw.filter{!$0.isWhitespace}
        guard !s.isEmpty else {return nil}
        if DirectMessage.unquote(s) != s {
            // A quoted proper name such as 「第一名」 is still a name.
            guard s.contains("聊天框") || s.contains("聊天列表") || s.contains("聊天帮") || s.contains("会话列表") else {return nil}
            s=DirectMessage.unquote(s)
        }
        if s.hasPrefix("我的微信") {s=String(s.dropFirst(2))}
        let app=LaunchRequest.chatNames.sorted{$0.count>$1.count}.first(where:s.hasPrefix)
        if let app {s=String(s.dropFirst(app.count))}
        if ["当前会话","当前聊天","当前聊天框","当前窗口","现在的会话","正在聊天的人","当前聊天的人","这个聊天框","这个会话"].contains(s) {
            return Self(index:nil,groupsOnly:false,application:app)
        }
        let prefix=#"^(?:里|里面|中)?的?(?:我的?|咱们的?)?(?:(?:最?左[侧边]|当前|最近|这个|那个)的?)*(聊天框|聊天窗(?:口)?|聊天帮|聊天筐|聊天狂|聊天款|聊天矿|聊天栏|聊天界面|聊天列表|聊天页面|会话列表|会话栏|消息列表|对话列表|对话框|对话|聊天记录|列表|聊天|微信)?(?:当中|里面|里边|里|上面|上|中)?的?"#
        let number=#"(?:从上往下(?:数)?的?)?(?:排在)?(?:第([0-9０-９〇零一二两三四五六七八九十百千]+)|最上(?:面|头|边)(?:的)?(?:一)?|最顶部(?:的)?(?:一)?|排在最前面(?:的)?(?:一)?)"#
        let suffix=#"(?:那|这)?(个|位|条|行)?(人|联系人|好友|朋友|聊天对象|聊天窗口|聊天框|聊天|会话|对话框|对话|对画|对华|群聊|群|消息)?(?:里(?:面)?|中)?$"#
        guard let regex=try? NSRegularExpression(pattern:prefix+number+suffix),
              let match=regex.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)) else {return nil}
        func group(_ i:Int)->String {
            guard let r=Range(match.range(at:i),in:s) else {return ""}
            return String(s[r])
        }
        let category=group(4)
        guard app != nil || !group(1).isEmpty || !category.isEmpty || !group(3).isEmpty else {return nil}
        let numeral=group(2)
        guard let index=Int(numeral.isEmpty ? "1" : NameSearch.digits(numeral) ?? ""),index>0 else {return nil}
        return Self(index:index,groupsOnly:category=="群聊" || category=="群",application:app)
    }
}
