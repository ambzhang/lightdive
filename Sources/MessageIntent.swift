#if TRANSPORT_FIXTURES
import Foundation

/// A text-only interpretation of the speaker's request, before opening, searching or typing.
struct MessageIntent:Decodable {
    var intent:String
    var target:String?
    var index:Int?
    var name:String?
    var group:Bool?
    var app:String?
    var body:String?
    var answer:String?

    static func needed(_ text:String,explicit:LaunchRequest?,local:Dialogue.Result?,inChat:Bool)->Bool {
        if let local {
            if case .command=local {return true}
            return false // A pending name or correction has no action to execute yet.
        }
        let task=explicit?.followUp ?? text
        guard !task.trim.isEmpty else {return false}
        if Action.messaging(task) || ["发给","说一声","发一句","回一句","回他","回她","回个","捎句话","捎个话","告诉他","告诉她"].contains(where:task.contains) {return true}
        let chat=explicit.map{Dialogue.chatName($0.name)} ?? inChat
        if chat && ["发","回","说","告诉","那位","最上","置顶","聊过","打招呼","最前","捎","问候"].contains(where:task.contains) {return true}
        // Resolve references and multi-step instructions before a named app launch.
        guard explicit != nil, Local.match(task,scene:nil)==nil, SystemPage.parse(text,inside:false)==nil else {return false}
        return ["刚才","上次","上一个","接着","然后","帮我","那个","是不是","什么意思","能不能","不要","换成","改成","上一条","第一个"].contains(where:task.contains)
    }

    static func packet(_ raw:String,app:String?,last:String?,front:String?,draft:Dialogue.Draft?,pending:Dialogue.Draft?)->ContextPacket {
        let instructions="""
        Interpret a spoken request to a macOS assistant. Return one compact JSON object. This step interprets intent only. Do not click, search, suggest coordinates, or claim execution. Infer meaning in context, including misheard words. The local hypothesis and previous target may be wrong. Respect the speaker's latest correction and distinguish asking a question, discussing an example, drafting, and actually sending.
        For an explicit send or reply use {"intent":"send","target":"list|current|named","index":1,"name":"verbatim name only","group":false,"app":"微信","body":"verbatim requested words"}. Omit irrelevant fields. Use only words supplied by the speaker for the message. Never add recipients from history. The previous app or a pending recipient can resolve a follow-up.
        A position, ordinal, pinned top or relative row in recent chats means list, never a name. 聊天帮 can mean 聊天框. Count all chats from the top including pinned chats and groups, even when the user says 第一个人. index is one-based. Set group=true for list only if the speaker asks for the Nth GROUP specifically. A reply to the conversation already open means current. Use named only for an actual name. A numeral in an actual name is part of the name. Strip grammatical suffixes such as 的群聊里面. Do not treat a description as a literal name. If the local hypothesis already matches the intent, return {"intent":"asParsed"}. For a question or a correction that does not request an action return {"intent":"answer","answer":"brief response in the user's language"}. For a different task return {"intent":"other"}.
        """
        var data=["request":raw]
        data["explicitApp"]=app
        data["lastChatApp"]=last
        data["frontChatApp"]=front
        data["pendingTarget"]=pending?.recipient
        data["hypothesis"]=draft?.recipient
        data["hypothesisApp"]=draft?.channel
        if let draft {data["hypothesisGroup"]=draft.isGroup ? "true":"false"}
        let json=(try? JSONEncoder().encode(data)).map{String(decoding:$0,as:UTF8.self)} ?? raw
        return ContextPacket(instructions:instructions,request:json,image:nil)
    }

    static func read(_ text:String)->Self? {
        var s=text.trim
        if s.hasPrefix("```"),s.hasSuffix("```"),let end=s.firstIndex(of:"\n") {
            s=String(s[s.index(after:end)...].dropLast(3)).trim
        }
        return try? JSONDecoder().decode(Self.self,from:Data(s.utf8))
    }

    func draft(request:String,local:Dialogue.Draft?,pending:Dialogue.Draft?,channel:String?)->Dialogue.Draft? {
        guard intent=="send",!DirectMessage.postponesSend(request) else {return nil}
        // The interpreter identifies a referent. It cannot compose text or invent a contact.
        let supplied=body?.trim
        let payload=local?.body ?? supplied.flatMap{!$0.isEmpty && request.contains($0) ? $0:nil}
        guard let payload else {return nil}
        let explicitApp=app.flatMap{request.contains($0) && Dialogue.chatName($0) ? $0:nil}
        let messenger=local?.channel ?? explicitApp ?? channel
        if let known=local?.position {
            return .init(channel:messenger,recipient:known.label,body:payload,isGroup:known.groupsOnly,position:known)
        }
        switch target {
        case "list","current":
            let current=target=="current"
            guard current || (index ?? 0)>0 else {return nil}
            let pos=ConversationPosition(index:current ? nil:index,groupsOnly:!current && group==true,application:nil)
            return .init(channel:messenger,recipient:pos.label,body:payload,isGroup:pos.groupsOnly,position:pos)
        case "named":
            if let local,local.isGroup {return local}
            guard let who=name?.trim,!who.isEmpty,request.contains(who) || who==pending?.recipient else {return local}
            return .init(channel:messenger,recipient:who,body:payload,isGroup:group==true)
        default:return nil
        }
    }
}

#endif
