import Foundation

// Dialogue state lives in memory. A correction changes a pending recipient,
// never a previously dispatched message, a global vocabulary or the message body.
struct Dialogue {
    struct Draft {
        var channel:String?
        var recipient:String
        var body:String?
        var isGroup=false
        var position:ConversationPosition?=nil
    }
    enum Result {
        case answer(String)
        case command(String)
    }
    var app:LaunchRequest?
    var draft:Draft?
    var attempted=false
    // A bare reply is meaningful only while answering an explicit send request.
    var awaitingBody=false
    static func isTask(_ text:String)->Bool {
        let task=simplify(text)
        return SpeechBoundary.isStop(task) || DirectMessage.postponesSend(task) ||
            LaunchRequest.hasLaunchVerb(task) || Action.messaging(task) ||
            DesktopGoal.parse(text) != nil || QuickPlan.plan(task,scene:nil,last:nil) != nil || Local.match(task,scene:nil) != nil ||
            Local.namedControl(task) != nil || Reader.query(task) != nil ||
            ["显示选项","列出选项","有哪些选项","有什么选项","显示按钮","选择一下","不用了","算了","不发了","取消","取消发送","别发了","先不发了","不用发了","不要了","别发","不发","等一下","停止发送"].contains(task)
    }
    private static func asksToSend(_ text:String)->Bool {
        let line=Local.phrase(text)
        return line.range(of:DirectMessage.verb,options:.regularExpression) != nil ||
            line.hasSuffix("消息") || line.hasSuffix("信息") || line.hasSuffix("发送")
    }

    private static func groups(_ pattern:String,_ text:String)->[String]? {
        guard let re=try? NSRegularExpression(pattern:pattern),
              let result=re.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) else {return nil}
        return (1..<result.numberOfRanges).map { n in
            guard let r=Range(result.range(at:n),in:text) else {return ""}
            return String(text[r]).trim
        }
    }
    static func channel(_ app:LaunchRequest?,lookup:(String)->String?) -> String? {
        guard let app else {return nil}
        if chatName(app.name) {return app.name}
        return LaunchRequest.chatNames.first(where:{lookup($0)==app.bundle})
    }
    static func chatName(_ name:String) -> Bool {
        LaunchRequest.chatNames.contains{$0.caseInsensitiveCompare(name) == .orderedSame}
    }
    static func simplify(_ raw:String)->String {
        Local.phrase(raw).trimmingCharacters(in:CharacterSet(charactersIn:"，,。.!！?？、：: "))
    }
    static func reading(_ ch:Character)->String {
        let token=String(ch)
        return (token.applyingTransform(.mandarinToLatin,reverse:false) ?? token)
            .folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"zh_CN"))
    }
    static func corrected(_ raw:String,for name:String)->String? {
        let t=simplify(raw).filter{!$0.isWhitespace}
        if let p=groups(#"^(?:不是|不对[，,]?不是)([\p{Han}]{1,12})[，,]?是([\p{Han}]{1,12})$"#,t),
           name.contains(p[0]) {
            return name.replacingOccurrences(of:p[0],with:p[1])
        }
        if let p=groups(#"^(?:收件人|联系人|名字)?(?:改成|改为|换成|是叫)([\p{Han}]{2,10})$"#,t) {return p[0]}
        guard let p=groups(#"^(?:不对[，,]?|是|那个|最后一个字是|最后一个字用|姓)?([\p{Han}]{2,6})的([\p{Han}])$"#,t),
              let wordEnd=p[0].last,let heard=p[1].first else {return nil}
        // “康熙的西” is another possible transcription of “康熙的熙”.
        let replacement:Character
        if p[0].contains(heard) {replacement=heard}
        else if reading(wordEnd)==reading(heard) {replacement=wordEnd}
        else {return nil}
        var letters=Array(name)
        guard !letters.isEmpty else {return nil}
        let index:Int
        if t.hasPrefix("姓") {index=0}
        else if t.hasPrefix("最后一个字") {index=letters.count-1}
        else {index=letters.lastIndex(where:{reading($0)==reading(replacement)}) ?? letters.count-1}
        letters[index]=replacement
        return String(letters)
    }

    static func split(_ input:String,allowShort:Bool)->(String,String?,Bool,ConversationPosition?)? {
        let line=Local.phrase(input)
        if let message=DirectMessage.parse(input) {return (message.recipient,message.body,message.isGroup,message.position)}
        func target(_ raw:String,_ body:String?)->(String,String?,Bool,ConversationPosition?) {
            let (who,group,position)=DirectMessage.destination(raw)
            return (who,body,group,position)
        }
        let person=#"([^，。！？、;；,：:\r\n]+?)"#
        let verb=DirectMessage.verb
        let words=simplify(line)
        if let p=groups(#"^(?:打开|点开|进入)(.+?)[，, ]*(?:然后|再)?(?:给他|给她)?("# + verb + #".*)$"#,line),
           ConversationPosition.parse(p[0]) != nil {
            return split("给"+p[0]+p[1],allowShort:allowShort)
        }
        // Dictation can combine the recipient and spelling clue into one turn.
        if let pair=groups(#"^(?:给|发消息给|发送消息给)([\p{Han}]{2,6})[，,、]\s*(.+)$"#,words),
           let corrected=corrected(pair[1],for:pair[0]) {return (corrected,nil,false,nil)}
        if let p=groups("^"+verb+#"\s*给\s*"# + person + #"(?:[，,：:]\s*(?:说|内容是|内容为)?\s*|\s*(?:说|内容是|内容为)\s*)(.+)$"#,line) {
            return target(p[0],p[1])
        }
        if let p=groups("^"+verb+#"\s*给\s*"# + person + "$",words) {return target(p[0],nil)}
        if let p=groups(#"^(?:给|向|在|往)\s*"# + person + #"\s*[，,]?\s*(?:"# + verb + #"|发送)(?:[，,]?\s*(?:说|内容是|内容为))?$"#,words) {return target(p[0],nil)}
        // The verb can disappear in dictation. Only a parsed chat position qualifies.
        if let p=groups(#"^(?:给|向)\s*"# + person + #"\s*(?:一条|个)?(?:消息|信息)(?:[，,：:\s]*(?:说|内容是|内容为)[，,：:\s]*(.*))?$"#,words),
           ConversationPosition.parse(p[0]) != nil {return target(p[0],p[1].isEmpty ? nil:p[1])}
        if allowShort,let p=groups(#"^(?:给|在|向|往)\s*"# + person + "$",words),(DirectMessage.destination(p[0]).1 || ConversationPosition.parse(p[0]) != nil) {return target(p[0],nil)}
        if allowShort,let p=groups(#"^给\s*([\p{Han}]{2,5})$"#,words),
           !p[0].hasPrefix("我"),!p[0].contains("发") {return target(p[0],nil)}
        return nil
    }
    mutating func prepare(_ raw:String,explicit:LaunchRequest?,foreground:String?,lookup:(String)->String?) -> Result? {
        let preferred=explicit?.name ?? foreground ?? Self.channel(app,lookup:lookup)
        let wasAsking=awaitingBody
        awaitingBody=false
        let text=explicit?.followUp ?? raw
        var note:Draft?
        if let old=draft,explicit==nil,let update=Self.corrected(text,for:old.recipient) {
            if attempted {return .answer("刚才已尝试发送，没有重发。更正后的名字是「"+update+"」。")}
            note=Draft(channel:old.channel,recipient:update,body:old.body,isGroup:old.isGroup)
            awaitingBody=wasAsking
        } else if let old=draft,explicit==nil,!attempted,!Local.phrase(text).hasPrefix("发消息给"),
                  let parts=Self.groups(#"^(?:跟他说|跟她说|告诉他|告诉她|给他发消息说|给她发消息说|发消息说|发消息|就说|说|内容是|内容为|消息内容是|发送内容是)[，,：:\s]*(.+)$"#,Local.phrase(text)) {
            note=Draft(channel:old.channel,recipient:old.recipient,body:parts[0],isGroup:old.isGroup,position:old.position)
        } else if let (who,what,isGroup,position)=Self.split(text,allowShort:preferred != nil && (explicit == nil || Self.channel(explicit,lookup:lookup) != nil)) {
            let helper = !isGroup && who==DirectMessage.fileHelper && preferred==nil && lookup("微信")==DirectMessage.weChatID
            let channel=explicit==nil ? (position?.application ?? preferred) : preferred
            awaitingBody=what==nil && Self.asksToSend(text)
            note=Draft(channel:helper ? "微信" : channel,recipient:who,body:what,isGroup:isGroup,position:position)
        } else if let result=Self.groups(#"^(?:给当前会话|在当前聊天框)?(?:发消息说|发个消息说|发送消息说|回复说|回复一下)[，,：:\s]*(.+)$"#,Local.phrase(text)) {
            let pos=ConversationPosition(index:nil,groupsOnly:false,application:nil)
            note=Draft(channel:preferred,recipient:pos.label,body:result[0],position:pos)
        } else if wasAsking,let old=draft,old.body==nil,!attempted,explicit==nil,!Self.isTask(text),!text.trim.isEmpty {
            note=old
            note?.body=DirectMessage.unquote(text.trim)
        }
        guard let note else {draft=nil;attempted=false;return nil}
        return bind(note)
    }
    mutating func bind(_ note:Draft) -> Result? {
        let address=note.position?.label ?? ("「"+note.recipient+"」"+(note.isGroup ? "的群聊" : ""))
        let canonical="给"+address+"发消息说"+(note.body ?? "校验")
        guard let validated=DirectMessage.parse(canonical),validated.recipient==note.recipient,validated.isGroup==note.isGroup,validated.position?.index==note.position?.index else {draft=nil;return nil}
        draft=note;attempted=false
        if note.body==nil {
            return .answer((note.channel.map{$0+" · "} ?? "")+(note.isGroup ? "群聊 · " : "")+note.recipient+"，要发什么？")
        }
        awaitingBody=false
        return .command((note.channel.map{"打开"+$0+"，"} ?? "")+canonical)
    }
}
