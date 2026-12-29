import Foundation

/// Translate the command grammar only. App names, labels, quoted text and
/// answers to pending questions are never translated.
enum CommandsEN {
    static func normalize(_ raw:String)->String {
        let line=Local.phrase(raw)
        guard line.first?.isASCII==true else {return raw}
        switch line.lowercased() {
        case "last task status","check last task","task progress":return "上次任务进度"
        case "resume last task","retry this step":return "继续上次任务"
        default:break
        }
        if let m=QuickPlan.parts(#"^(?:please )?(?:open|launch) (.+)$"#,line) {return "打开"+m[0]}
        if let m=QuickPlan.parts(#"^(?:please )?(?:type|enter text) (.+)$"#,raw.trim) {return "输入："+DirectMessage.unquote(m[0])}
        if let m=QuickPlan.parts(#"^(?:please )?(?:in the background,? )?(double[ -]click|right[ -]click|click) (.+?) in (.+?) in the background$"#,line) {
            return "后台在"+m[2]+"里"+verb(m[0])+m[1]
        }
        if let m=QuickPlan.parts(#"^(?:please )?(in the background,? )?(double[ -]click|right[ -]click|click) (.+?) in (.+)$"#,line) {
            return (m[0].isEmpty ? "":"后台")+"在"+m[3]+"里"+verb(m[1])+m[2]
        }
        if let m=QuickPlan.parts(#"^(?:please )?(double[ -]click|right[ -]click|click) (.+)$"#,line) {
            return verb(m[0])+m[1]
        }
        if let m=QuickPlan.parts(#"^(?:please )?scroll (up|down) in (.+?)( in the background)?$"#,line) {
            return (m[2].isEmpty ? "":"后台")+"在"+m[1]+"里"+(m[0].lowercased()=="up" ? "向上滚动":"向下滚动")
        }
        if let m=QuickPlan.parts(#"^(hold|release) (?:the )?(left|right|up|down|space|[a-z])(?: arrow)?(?: key)?(?: for ([0-9.]+) seconds?)?$"#,line) {
            return (m[0].lowercased()=="hold" ? "按住":"松开")+m[1]+(m[2].isEmpty ? "":m[2]+"秒")
        }
        if let m=QuickPlan.parts(#"^track (?:the )?(red|blue|green) ball(?: for ([0-9.]+) seconds?)?$"#,line),
           let name=["red":"红球","blue":"蓝球","green":"绿球"][m[0].lowercased()] {
            return "跟踪"+name+(m[1].isEmpty ? "":m[1]+"秒")
        }
        if let m=QuickPlan.parts(#"^wait for (.+?)(?:,? then| and) click (.+)$"#,line) {
            return "等到出现「"+m[0]+"」后点击"+m[1]
        }
        return ["release":"松开","release all keys":"松开","show options":"显示选项",
                "read screen":"本机读屏","read the screen":"本机读屏"][line.lowercased()] ?? raw
    }
    private static func verb(_ input:String)->String {
        input.lowercased().hasPrefix("double") ? "双击":input.lowercased().hasPrefix("right") ? "右击":"点击"
    }
}
