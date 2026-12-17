import Foundation

/// Rank candidates only. All hit tests and delivery checks use the selected,
/// verbatim label, never the lossy comparison key.
struct SpokenMatch {
    static let minimum=0.8
    let raw:String
    let key:String
    let numbers:[String]
    init(_ value:String) {
        raw=value.trim
        key=Self.normalized(value)
        numbers=Self.numberRuns(key)
    }
    static func normalized(_ value:String)->String {
        let s=value.folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"zh_CN"))
        let text=NameSearch(s).key
        return String(text.filter{ c in
            if c.unicodeScalars.contains(where:{$0.properties.isEmojiPresentation || $0.value==0xfe0f || $0.value==0x20e3}) {return false}
            return c.isLetter || c.isNumber
        })
    }
    static func numberRuns(_ text:String)->[String] {
        text.split(whereSeparator:{!$0.isNumber}).map(String.init)
    }
    static func similarity(_ a:String,_ b:String)->Double {
        guard !a.isEmpty,!b.isEmpty else {return 0}
        if a==b {return 1}
        let length=max(a.count,b.count)
        if abs(a.count-b.count)*5>length {return 0}
        let y=Array(b)
        var prev=Array(0...y.count)
        for (i,c) in a.enumerated() {
            var cur=[i+1]
            for (j,d) in y.enumerated() {
                cur.append(min(prev[j+1]+1,cur[j]+1,prev[j]+(c==d ? 0:1)))
            }
            prev=cur
        }
        return Double(length-prev[y.count])/Double(length)
    }
    func score(_ title:String,phonetic:Bool=false)->Double {
        if !raw.isEmpty && title.trim.localizedCaseInsensitiveCompare(raw) == .orderedSame {return 1}
        let candidate=Self.normalized(title)
        guard !key.isEmpty,!candidate.isEmpty,numbers==Self.numberRuns(candidate) else {return 0}
        if key==candidate {return 1}
        if phonetic && NameSearch.soundsLike(key,candidate) {return 0.95}
        return Self.similarity(key,candidate)
    }
    func ranked<T>(_ rows:[T],phonetic:Bool=false,title:(T)->String)->[(row:T,score:Double)] {
        ranking(rows,phonetic:phonetic,title:title).hits
    }
    func ranking<T>(_ rows:[T],phonetic:Bool=false,title:(T)->String)->(hits:[(row:T,score:Double)],best:Double) {
        var pairs=[(row:T,score:Double,index:Int)]()
        var best=0.0
        for (i,row) in rows.enumerated() {
            let probability=score(title(row),phonetic:phonetic)
            best=max(best,probability)
            if probability>=Self.minimum {pairs.append((row,probability,i))}
        }
        let hits=pairs.sorted{$0.score==$1.score ? $0.index<$1.index : $0.score>$1.score}.map{(row:$0.row,score:$0.score)}
        return (hits,best)
    }
}
