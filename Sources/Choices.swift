import Foundation
import CoreGraphics

enum SpokenChoice {
    static func resolve(_ text:String,labels:[String])->Int? {
        if let n=index(text) {return n}
        var word=SpeechBoundary.key(text)
        if let prefix=["就选","选择","我要","选"].first(where:word.hasPrefix) {word.removeFirst(prefix.count)}
        let normalized=labels.map { $0.components(separatedBy:" · ").map(SpeechBoundary.key) }
        let matches=normalized.indices.filter {normalized[$0].first==word}
        if matches.count==1 {return matches[0]}
        if ["最后一个","最后一项"].contains(word) {return labels.indices.last}
        let position=word.hasSuffix("那个") ? String(word.dropLast(2)):word
        if let direction=["左边":"左","右边":"右","上面":"上","下面":"下","上边":"上","下边":"下","中间":"中间","左上":"左上","右上":"右上","左下":"左下","右下":"右下"][position] {
            let options=normalized.indices.filter{normalized[$0].last?.contains(direction)==true}
            if options.count==1 {return options[0]}
        }
        return nil
    }
    // Parse only a whole answer, never a number from a message or app name.
    static func index(_ text:String)->Int? {
        let answer=SpeechBoundary.key(text).folding(options:.widthInsensitive,locale:nil)
        if let n=["one","two","three","four","five","six","seven","eight","nine","ten"].firstIndex(of:answer) {return n}
        if let n=["first","second","third","fourth","fifth","sixth","seventh","eighth","ninth","tenth"].firstIndex(of:answer) {return n}
        if let word=QuickPlan.parts(#"^(?:option|number|choose)(.+)$"#,answer)?.first,
           let n=["one","two","three","four","five","six","seven","eight","nine","ten"].firstIndex(of:word) {return n}
        guard let raw=QuickPlan.parts(#"^(?:请)?(?:帮我)?(?:选一下|选择|就选|我要|要|点击|点|选|就|option|number|choose)?第?([零〇一二两三四五六七八九十百0-9]+)(?:个|项|条|行|位|号|个选项)?(?:吧|那个)?$"#,answer)?.first,
              let number=Int(raw) ?? NameSearch.digits(raw).flatMap(Int.init),number>0 else {return nil}
        return number-1
    }
}
struct LocalOption:Equatable {
    let label:String
    let x:Double
    let y:Double
    var caption:String {
        let side=x<333 ? "左" : x>667 ? "右" : "中"
        let height=y<333 ? "上" : y>667 ? "下" : "中"
        return label+" · "+(side+height=="中中" ? "中间" : side+height)
    }
    // Keep the indices tied to the original results. Adjacent controls can occupy
    // the same third of the window, so describe their positions within the group.
    static func captions(_ items:[Self])->[String] {
        var labels=items.map(\.caption)
        for indices in Dictionary(grouping:items.indices,by:{items[$0].label}).values where indices.count>1 {
            guard Set(indices.map{labels[$0]}).count<indices.count else {continue}
            let xs=indices.map{items[$0].x},ys=indices.map{items[$0].y}
            guard let left=xs.min(),let right=xs.max(),let top=ys.min(),let bottom=ys.max() else {continue}
            let width=right-left,height=bottom-top
            guard max(width,height)>0 else {continue}
            for i in indices {
                let item=items[i]
                let dx=width>height*0.20 ? (item.x-left)/width:0.5
                let dy=height>width*0.20 ? (item.y-top)/height:0.5
                let x=dx<0.33 ? "左" : dx>0.67 ? "右" : ""
                let y=dy<0.33 ? "上" : dy>0.67 ? "下" : ""
                let detail=x.isEmpty ? (y.isEmpty ? "中间":y+"面") : (y.isEmpty ? x+"边":x+y)
                labels[i]=item.label+" · "+detail
            }
        }
        return labels
    }
    static func ordered(_ items:[Self])->[Self] {
        items.sorted{ $0.y == $1.y ? $0.x<$1.x : $0.y<$1.y }
    }
}
