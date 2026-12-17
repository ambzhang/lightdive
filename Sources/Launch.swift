import Foundation

/// Recognize an explicit application target before inspecting the foreground window.
/// Match the longest installed name ending at a command boundary, including multi-word names.
struct LaunchRequest {
    let name:String
    let bundle:String
    let followUp:String
    static let chatNames = ["钉钉","微信","飞书","DingTalk","WeChat","信息","Messages","企业微信","Slack","Telegram","WhatsApp","Lark","WeCom","QQ","Teams","Microsoft Teams","Discord","Signal","Messenger","iMessage","Skype","Mattermost","LINE","钉钉专业版"]
    private static let starts = ["请帮我","麻烦帮我","帮我","请","麻烦","先"]
    static let launchWords=["打开","启动"]
    private static let verbs = ["帮忙打开","打开一下"] + launchWords + ["切换到","切到","点击进入","点一下进入","点进入","点进","进入","运行"]
    static func simpleName(_ text:String)->String? {
        let line=Local.phrase(text)
        guard let verb=verbs.first(where:line.hasPrefix) else {return nil}
        let name=DirectMessage.unquote(String(line.dropFirst(verb.count)).trimmingCharacters(in:breaks))
        guard !name.isEmpty,!name.contains(where:{"，,。！？；;\n".contains($0)}),
              !connectors.contains(where:{ $0.count>1 && name.contains($0) }) else {return nil}
        return name
    }
    // For an unresolved app in a multi-part request, compare only the
    // leading name. Never rank words from the subsequent query or message.
    static func compound(_ text:String)->(name:String,task:String)? {
        let line=Local.phrase(text)
        guard let verb=(verbs+["通过","使用","用","在"]).first(where:line.hasPrefix) else {return nil}
        let rest=String(line.dropFirst(verb.count)).trimmingCharacters(in:breaks)
        for cut in rest.indices.dropFirst() {
            let tail=rest[cut...]
            guard connectors.contains(where:{($0.count>1 || $0=="给") && tail.hasPrefix($0)}) else {continue}
            var prefix=String(rest[..<cut]).trimmingCharacters(in:breaks)
            if !verbs.contains(verb),let end=["里面","里","中"].first(where:prefix.hasSuffix) {
                prefix=String(prefix.dropLast(end.count)).trim
            }
            let term=DirectMessage.unquote(prefix)
            guard !term.isEmpty,!term.contains(where:{"，,。！!；;、".contains($0)}) else {return nil}
            return (term,String(tail))
        }
        return nil
    }
    static func hasLaunchVerb(_ text:String)->Bool {
        var t=text.trim
        if let start=starts.first(where:t.hasPrefix) {t=String(t.dropFirst(start.count)).trim}
        return verbs.contains(where:t.hasPrefix)
    }
    private static let connectors = ["新建文档","写入","记下","搜一下","搜一搜","填入","按下","刷新","关掉","关闭","保存","回车","给","向","帮我","然后","跟","往","发个消息","发条消息","发消息给","全选","粘贴","复制","按下","下一页","上一页","点一下","单击","往下滑","点击一下","之后","接着","再","并","搜索","查找","找到","查看","发消息","发送","写一","新建","创建","点击","输入","选择","在里面","进入","把","用它","回复","帮忙","查一下","点一下","点开","双击","向下","向上","往下","往上","滚动","滑动","的"]
    private static let breaks = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"，,。！!；;、"))
    static func parse(_ command:String,lookup:(String)->String?) -> LaunchRequest? {
        var line=command.trim
        if let courtesy=starts.first(where:{line.hasPrefix($0)}) {
            line=String(line.dropFirst(courtesy.count)).trim
        }
        func tailText(_ text:Substring)->String {
            String(text.drop(while:{$0.isWhitespace || "，,。！!；;、".contains($0)})).trim
        }
        // Resolve arbitrary installed application names at an action boundary.
        // "在星聊里给小明..." and "用备忘录输入..." share the same parser.
        let lead=["通过","使用","用","在","去"].first(where:line.hasPrefix) ?? ""
        let context=String(line.dropFirst(lead.count)).trim
        if !hasLaunchVerb(line),!context.isEmpty,!["给","向","发消息给","发送消息给","输入","点击","搜索","查找"].contains(where:line.hasPrefix) {
            for cut in context.indices.dropFirst().reversed() {
                let remainder=context[cut...]
                guard connectors.contains(where:remainder.hasPrefix) || ["全选","复制","粘贴","按下","跟","往","对"].contains(where:remainder.hasPrefix) || "里上中，, ".contains(context[cut]) else {continue}
                var task=tailText(remainder)
                if let loc=["里面","里","上","中"].first(where:task.hasPrefix) {task=tailText(task.dropFirst(loc.count))}
                guard connectors.contains(where:task.hasPrefix) || ["发送消息给","回消息","跟","往","对","全选","复制","粘贴","按下"].contains(where:task.hasPrefix) else {continue}
                let app=String(context[..<cut]).trim
                guard !app.isEmpty,!app.contains(where:{$0.isNewline || "，,。！!；;、".contains($0)}),
                      let bundle=lookup(app) else {continue}
                return .init(name:app,bundle:bundle,followUp:task)
            }
        }
        guard let verb=verbs.first(where:{line.hasPrefix($0)}) else {return nil}
        let rest=tailText(line.dropFirst(verb.count))
        guard !rest.isEmpty else {return nil}
        var ends:[String.Index]=[]
        for i in rest.indices.dropFirst() {
            let tail=rest[i...]
            if rest[i].isWhitespace || "，,。！!；;、".contains(rest[i]) || connectors.contains(where:{tail.hasPrefix($0)}) {
                ends.append(i)
            }
            if "，,。！!；;、".contains(rest[i]) {break}
        }
        ends.append(rest.endIndex)
        var seen=Set<String>()
        for index in ends.reversed() {
            let part=String(rest[..<index]).trimmingCharacters(in:breaks)
            let name=part.trimmingCharacters(in:CharacterSet(charactersIn:"「」『』“”\"《》")).trim
            guard !name.isEmpty,!name.contains(where:{$0.isNewline}),
                  seen.insert(name.lowercased()).inserted,let bundle=lookup(name) else {continue}
            let tail=String(rest[index...].drop(while:{$0.isWhitespace || "，,。！!；;、".contains($0)})).trim
            return LaunchRequest(name:name,bundle:bundle,followUp:tail)
        }
        return nil
    }
}
