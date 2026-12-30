import Foundation
import CoreGraphics

/// Deterministic plans consume the entire utterance. Unresolved tasks go to the existing planner.
enum QuickPlan {
    struct Scroll {
        let pid:pid_t
        let window:CGWindowID?
        let direction:Int
        let time:Double
        init?(_ a:Action,_ scene:Scene,now:Double=tick()) {
            guard a.action == .scroll,let dy=a.dy,dy != 0 else {return nil}
            pid=scene.pid;window=scene.id;direction=dy>0 ? 1 : -1;time=now
        }
    }
    static func parts(_ pattern:String,_ line:String)->[String]? {
        guard let re=try? NSRegularExpression(pattern:pattern,options:.caseInsensitive),
              let m=re.firstMatch(in:line,range:NSRange(line.startIndex...,in:line)) else {return nil}
        return (1..<m.numberOfRanges).map{n in
            guard let range=Range(m.range(at:n),in:line) else {return ""}
            return String(line[range]).trim
        }
    }
    static func plan(_ input:String,scene:Scene?,last:Scroll?,now:Double=tick())->[Action]? {
        let line=Local.phrase(input)
        let cmd=line.lowercased()
        if ["再多一点","再滚一点","再滚动一点","再来一点","a little more","scroll a little more"].contains(input.trim.trimmingCharacters(in:.punctuationCharacters).lowercased()),
           let last,let scene,last.pid==scene.pid,last.window==scene.id,(0..<15).contains(now-last.time) {
            return [Action(action:.scroll,x:500,y:500,dy:last.direction*200)]
        }
        if let m=parts(#"^(?:在(?:本页|页面|网页)(?:内)?)?(?:查找|搜索本页|find)(?:[，,]?\s*然后输入)?\s*(?:「([^「」]+)」|“([^“”]+)”|"([^"]+)")$"#,line),
           let query=m.first(where:{!$0.isEmpty}) {
            return [Action(action:.key,value:"cmd+f"),Action(action:.type,value:query)]
        }
        if let m=parts(#"^(?:输入|键入|type)\s*(?:「([^「」]+)」|“([^“”]+)”|"([^"]+)")$"#,line),
           let body=m.first(where:{!$0.isEmpty}) {return [Action(action:.type,value:body)]}
        if let m=parts(#"^(点击|单击|双击|右击|右键点击|移动到|移到|移动|圈出|标注|指向|click|move|circle|mark)\s*([0-9]{1,4})\s*[,，]\s*([0-9]{1,4})$"#,cmd),
           let x=Double(m[1]),let y=Double(m[2]),x<=1000,y<=1000 {
            let kind:Kind
            switch m[0] {
            case "单击","点击","click":kind = .click
            case "双击":kind = .doubleClick
            case "右击","右键点击":kind = .rightClick
            case "移动","移动到","移到","move":kind = .move
            default:kind = .point
            }
            return [Action(action:kind,x:x,y:y)]
        }
        if let m=parts(#"^(?:把页面)?(?:向|往)?(上|下)(?:滚动?|滑动?)\s*([0-9０-９一二三四五六七八九〇零两十百千]+|一点点?|一小段)\s*(?:像素|px)?$"#,cmd),
           let distance=["一点","一点点","一小段"].contains(m[1]) ? 200 : Int(NameSearch.digits(m[1]) ?? "") {
            return [Action(action:.scroll,x:500,y:500,dy:m[0]=="下" ? distance : -distance)]
        }
        if let m=parts(#"^scroll (?:the page )?(up|down)(?:\s+([0-9]+)(?:px| pixels?)?)?$"#,cmd) {
            let distance=Int(m[1]) ?? 550
            return [Action(action:.scroll,x:500,y:500,dy:m[0]=="down" ? distance : -distance)]
        }
        if let key=keys[cmd] {return [Action(action:.key,value:key)]}
        return nil
    }
    static func single(_ line:String,scene:Scene?,last:Scroll?)->Action? {
        let steps=plan(line,scene:scene,last:last)
        guard (steps?.count ?? 1)==1,let a=steps?.first ?? Local.match(line,scene:nil),
              [.scroll,.key,.move,.point].contains(a.action) else {return nil}
        return a
    }
    static func button(_ line:String)->String? {
        guard let (kind,label)=Local.namedControl(line),kind == .click else {return nil}
        var name=label
        if let prefix=["页面上的","窗口中的","屏幕上的"].first(where:label.hasPrefix) {
            name=String(label.dropFirst(prefix.count)).trim
        }
        guard !name.isEmpty,!SearchUI.requested(name) else {return nil}
        return name
    }
    static let keys=["回车":"return","按回车":"return","确认输入":"return","换行":"return","切换到下一个输入框":"tab","下一个输入框":"tab",
                  "关闭窗口":"cmd+w","关闭当前窗口":"cmd+w","关掉这个窗口":"cmd+w","关闭标签页":"cmd+w","关闭当前标签页":"cmd+w","退出当前应用":"cmd+q",
                  "最小化窗口":"cmd+m","最小化":"cmd+m","切换全屏":"ctrl+cmd+f","刷新":"cmd+r","刷新页面":"cmd+r","重新加载":"cmd+r",
                  "返回上一页":"cmd+[","回到上一页":"cmd+[","前进一页":"cmd+]","打开偏好设置":"cmd+,","打开设置面板":"cmd+,",
                  "粘贴":"cmd+v","剪切":"cmd+x","保存":"cmd+s","全选":"cmd+a","复制":"cmd+c","撤销":"cmd+z","重做":"cmd+shift+z","查找":"cmd+f",
                  "本页查找":"cmd+f","新建标签页":"cmd+t","打开新标签页":"cmd+t","恢复标签页":"cmd+shift+t",
                  "上一个标签页":"ctrl+shift+tab","下一个标签页":"ctrl+tab",
                  "加粗":"cmd+b","斜体":"cmd+i","下划线":"cmd+u","回到顶部":"home","滚到顶部":"home",
                  "滚动到顶部":"home","滚到底部":"end","滚动到底部":"end","放大":"cmd+plus","缩小":"cmd+minus",
                  "select all":"cmd+a","undo":"cmd+z","redo":"cmd+shift+z","new tab":"cmd+t","find":"cmd+f",
                  "page up":"pageup","page down":"pagedown","bold":"cmd+b","italic":"cmd+i","underline":"cmd+u"]
}
