import Foundation

/// Only consider a completed application clause recognized by the same grammar
/// as the final command. Later speech can extend the second clause freely.
struct VoiceLead:Equatable {
    let name:String
    let bundle:String
    static func parse(_ raw:String,lookup:(String)->String?)->Self? {
        let line=CommandsEN.normalize(Intent.clean(raw))
        guard LaunchRequest.launchWords.contains(where:line.hasPrefix) else {return nil}
        // Recognize the connector itself. The next object may still be
        // changing, and a payload inside quotes must never become a lead.
        if let bridge=line.range(of:#"[，,。；;]?\s*(?:接下来|然后|接着|之后再|再帮我)"#,options:.regularExpression),
           let first=LaunchRequest.simpleName(String(line[..<bridge.lowerBound])),
           let bundle=lookup(first) {
            return VoiceLead(name:first,bundle:bundle)
        }
        let parts=Intent.tasks(line)
        let name:String
        if parts.count>1,let first=LaunchRequest.simpleName(parts[0]) {
            name=first
        } else if let goal=LaunchRequest.compound(line),Action.messaging(goal.task),
                  ["给","向","发消息给","发送消息给"].contains(where:goal.task.hasPrefix) {
            name=goal.name
        } else {return nil}
        guard let bundle=lookup(name) else {return nil}
        return VoiceLead(name:name,bundle:bundle)
    }
}
