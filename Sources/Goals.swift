import Foundation

/// Keep the user's payload separate from operations. The planner never splits
/// the inside of a quote or interprets unquoted dictation as further actions.
enum GoalSyntax {
    private static let separators=try! NSRegularExpression(pattern:#"[，,。；;]?\s*(?:接下来|之后再|然后再|然后|接着|再帮我|并且|再|并)|[，,。；;]"#)
    private static let quotes:[Character:Character]=["「":"」","“":"”","『":"』","\"":"\"","《":"》"]
    private static let payload=try! NSRegularExpression(pattern:#"(输入(?!框|栏)|写入|写上|记下|记一下|填入|键入|打上|填上|填到|搜索(?!框|栏)|搜一下|查找(?!框|栏)|发(?:送)?(?:一?条|个)?(?:小?消息|信息|私信)|回复说|发给|发送)"#)
    static func split(_ raw:String)->[String] {
        let s=Intent.clean(raw)
        var lineStart=s.startIndex, cursor=s.startIndex
        var stack=[Character](),parts=[String]()
        for m in separators.matches(in:s,range:NSRange(s.startIndex...,in:s)) {
            guard let r=Range(m.range,in:s) else {continue}
            for c in s[cursor..<r.lowerBound] {
                if c==stack.last {stack.removeLast()}
                else if let end=quotes[c] {stack.append(end)}
            }
            cursor=r.upperBound
            guard stack.isEmpty else {continue}
            let left=String(s[lineStart..<r.lowerBound]).trim
            let rest=String(s[r.upperBound...].drop(while:{"，,、 ".contains($0)})).trim
            guard !left.isEmpty,!rest.isEmpty else {continue}
            // "打开微信，给小明…" and "找到小明然后发消息" are single goals.
            if ["给","向","发消息","发信息","发个消息","发送消息","回复说","跟他","跟她"].contains(where:rest.hasPrefix),
               LaunchRequest.hasLaunchVerb(left) || left.contains("找到") || left.contains("搜索") {continue}
            if Local.namedControl(left)==nil,let p=payload.firstMatch(in:left,range:NSRange(left.startIndex...,in:left)),let token=Range(p.range,in:left) {
                let tail=left[token.upperBound...].drop(while:{"说：:,， ".contains($0)})
                guard let first=tail.first,let end=quotes[first],tail.last==end else {break}
            } else if Action.messaging(left) && Local.namedControl(left)==nil {break}
            let op=Intent.common(left)
            let actions=["启动","打开","进入","切换","切到","回到","关闭","关掉","点击","点","选择","选中","输入","写入","填入","按","查找","搜索","搜一下","给","用","在","发消息","新建","向上","向下","全选","粘贴","复制","剪切","保存","撤销","滚","换行","回车","刷新","返回","把","记下","创建"]
            guard actions.contains(where:rest.hasPrefix) || QuickPlan.plan(rest,scene:nil,last:nil) != nil else {continue}
            guard LaunchRequest.hasLaunchVerb(op) || QuickPlan.plan(op,scene:nil,last:nil) != nil ||
                    Local.namedControl(op) != nil || Local.match(op,scene:nil) != nil ||
                    DesktopGoal.parse(op) != nil || op.hasPrefix("查找") ||
                    (Action.messaging(left) && left.last.map{quotes.values.contains($0)}==true) else {continue}
            parts.append(op)
            lineStart=s[r.upperBound...].drop(while:{"，,、 ".contains($0)}).startIndex
        }
        let end=String(s[lineStart...]).trim
        if !end.isEmpty {parts.append(Intent.common(end))}
        return parts.flatMap { $0=="全选然后复制" ? ["全选","复制"]:[$0] }
    }
}

enum DesktopGoal:Equatable {
    case note(String)
    case transfer(all:Bool,to:String,new:Bool)
    case folder(FileManager.SearchPathDirectory)
    case web(String)
    case fill(field:String,text:String,replace:Bool)
    case search(String)
    case newDocument

    static func parse(_ expression:String)->Self? {
        let line=Intent.clean(expression)
        let t=Local.phrase(line)
        func body(_ v:String)->String {DirectMessage.unquote(v.trim)}
        if let m=QuickPlan.parts(#"^(?:把|将)(当前页面(?:的)?(?:全部)?(?:文字|内容)|这(?:一)?页(?:的)?(?:全部)?(?:内容|文字)?|全部(?:文字|内容)|全文|选中(?:的)?(?:内容|文字|文本)?|所选(?:的)?(?:内容|文字|文本)?|这段(?:文字|文本|内容)?)(?:全选)?(?:复制|拷贝)(?:粘贴)?(?:到|进)(.+?)(?:里面|里|中)?$"#,t) {
            let app=body(m[1])
            let all = !(m[0].contains("选") || m[0].hasPrefix("这段"))
            return .transfer(all:all,to:app,new:["备忘录","文本编辑"].contains(app))
        }
        if let m=QuickPlan.parts(#"(?s)^(?:用备忘录(?:帮我)?记(?:一下|下)?|(?:在)?备忘录(?:里|中)?(?:新建(?:一条)?(?:笔记|备忘录)?|记下|记一下|写下)|帮我记下|记下|记一下|新建(?:一条)?(?:备忘录|笔记)|记(?:一条|个)笔记|做个笔记)[，,：:\s]*(.*)$"#,line) {
            return .note(body(m[0]))
        }
        if ["新建","新建文档","新建窗口","新建文件","新建一份文档"].contains(t) {return .newDocument}
        if let m=QuickPlan.parts(#"^(?:打开|进入|查看|前往)(?:我的)?(下载|文稿|桌面|图片|音乐|影片)(?:目录|文件夹)$"#,t),
           let folder:FileManager.SearchPathDirectory=["下载":.downloadsDirectory,"文稿":.documentDirectory,"桌面":.desktopDirectory,"图片":.picturesDirectory,"音乐":.musicDirectory,"影片":.moviesDirectory][m[0]] {
            return .folder(folder)
        }
        if let m=QuickPlan.parts(#"^(?:在网上(?:搜索|搜|查)(?:一下)?|上网(?:搜索|搜|查)(?:一下)?|搜一下网页|(?:访问|打开)(?:网址|网站|网页))[，,：: ]*(.+)$"#,t) {return .web(body(m[0]))}
        if let m=QuickPlan.parts(#"^(?:访问|打开|前往)\s*((?:https?://|www\.)\S+)$"#,t) {return .web(m[0])}
        if let m=QuickPlan.parts(#"(?s)^(?:在|往|向)(.+?)(?:里面|里|中|内)?(填入|填上|输入|写入|键入|写上|打上|改成|改为)[，,：: ]*(.+)$"#,line) {
            return .fill(field:body(m[0]),text:body(m[2]),replace:m[1].hasPrefix("改"))
        }
        if let m=QuickPlan.parts(#"(?s)^(?:把|将)(.+?)(?:填入|填到|输入到|写入|写到)([^\n]+?)(?:里面|里|中|内)?$"#,line) {
            return .fill(field:body(m[1]),text:body(m[0]),replace:false)
        }
        if let m=QuickPlan.parts(#"(?s)^(?:把|将)(.+?)(?:改成|改为|替换为)[，,：: ]*(.+)$"#,line) {
            return .fill(field:body(m[0]),text:body(m[1]),replace:true)
        }
        if let m=QuickPlan.parts(#"^(?:搜索一下|搜一下|搜索|搜一搜)[，,：: ]*(.+)$"#,t) {return .search(body(m[0]))}
        return nil
    }
}

/// A location or ordinal can disambiguate a visible control without another turn.
struct TargetHint {
    enum Position {case left,right,first,last,number(Int),corner(Double,Double)}
    let position:Position?
    let label:String
    init(_ name:String) {
        let sides:[String:Position]=["左边":.left,"右边":.right,"最左边":.left,"最右边":.right,"最上面":.first,"最下面":.last,"最后一个":.last,"上面":.first,"下面":.last]
        if let piece=QuickPlan.parts(#"^(?:窗口|页面|屏幕)?(左上|右上|左下|右下)(?:角|方)?(?:那个|的)?(.+)$"#,name),
           let symbol=ControlSymbol(piece[1]) {
            position = .corner(piece[0].hasPrefix("左") ? 0:1000,piece[0].hasSuffix("上") ? 0:1000)
            label=symbol.label
        } else if let piece=QuickPlan.parts(#"^(左边|右边|最左边|最右边|最上面|最下面|最后一个|上面|下面)(?:那个|的)?(.+)$"#,name) {
            position=sides[piece[0]];label=DirectMessage.unquote(piece[1])
        } else if let piece=QuickPlan.parts(#"^(第[零〇一二两三四五六七八九十百0-9]+(?:个|项|行|条))(?:的)?(.*)$"#,name),
                  let n=SpokenChoice.index(piece[0]) {
            position = .number(n);label=DirectMessage.unquote(piece[1])
        } else {position=nil;label=name}
    }
    func select(_ rows:[LocalOption])->LocalOption? {
        switch position {
        case .corner(let x,let y):
            return rows.min{hypot($0.x-x,$0.y-y)<hypot($1.x-x,$1.y-y)}
        case .left:return rows.min{$0.x<$1.x}
        case .right:return rows.max{$0.x<$1.x}
        case .first:return rows.min{$0.y<$1.y}
        case .last:return rows.max{$0.y<$1.y}
        case .number(let n):let list=LocalOption.ordered(rows);return list.indices.contains(n) ? list[n]:nil
        case nil:return nil
        }
    }
}


/// Match a requested destination against this window rather than treating
/// every request to "go to …" as the name of an installed application.
enum ScreenGoal {
    static func target(_ text:String)->String? {
        let line=Local.phrase(Intent.clean(text))
        guard let result=QuickPlan.parts(#"^(?:带我去|帮我去|去到|去|进入|前往|转到|切换到|切到|切换至|跳到|跳转到|帮我选|选|点开|我想去|我要去|我想看|查看|显示|展开|收起)(?:这个|那个|这里的|页面上的)?(.+?)(?:页面|界面|那一栏|选项卡|选项|按钮|一下)?$"#,line) else {return nil}
        return DirectMessage.unquote(result[0])
    }
    static func matches(_ text:String,in labels:[LocalOption])->[LocalOption] {
        let match=SpokenMatch(text)
        let exact=labels.filter{match.score($0.label)==1}
        if !exact.isEmpty {return exact}
        let near=match.ranked(labels,phonetic:true,title:{$0.label}).map{$0.row}
        if !near.isEmpty {return near}
        guard match.key.count>=2 else {return []}
        return labels.filter { label in
            let key=SpokenMatch.normalized(label.label)
            return key.hasSuffix(match.key) && key.count<=match.key.count*2
        }
    }
}

/// A user's choice is useful again when the same app offers the same labels.
/// Never persist screen text, learn coordinates, or learn a model prediction.
struct DestinationChoices {
    private struct Context:Hashable {
        let bundle:String
        let goal:String
        let labels:[String]
        init(_ name:String,_ app:String,_ choices:[LocalOption]) {
            bundle=app;goal=SpokenMatch.normalized(name);labels=choices.map{$0.label}.sorted()
        }
    }
    private var selections=[Context:String]()
    mutating func remember(_ name:String,bundle:String,choices:[LocalOption],label:String) {
        guard !bundle.isEmpty,choices.count>1,choices.filter({$0.label==label}).count==1 else {return}
        selections[Context(name,bundle,choices)]=label
    }
    func preferred(_ name:String,bundle:String,in choices:[LocalOption])->[LocalOption] {
        guard choices.count>1,let label=selections[Context(name,bundle,choices)] else {return choices}
        let live=choices.filter{$0.label==label}
        return live.count==1 ? live:choices
    }
}
