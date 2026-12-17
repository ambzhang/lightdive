import Foundation

/// Search can use a short text fragment. Selection always compares the entire
/// requested name, including every number, before looking at an editor.
struct NameSearch {
    private static let numbers=try! NSRegularExpression(pattern:"[0-9０-９〇零一二两三四五六七八九十百千万亿]+")
    let queries:[String]
    let key:String
    let hasNumber:Bool

    init(_ name:String,fragmentsForVoice:Bool=false) {
        var fragments=[String]()
        let result=Self.parts(name,fragments:&fragments)
        key=result.digits
        hasNumber=result.numeric
        var terms=[String]()
        if hasNumber,let longest=fragments.max(by:{$0.count<$1.count}),longest.count>=2 {
            terms.append(longest)
        }
        for value in [name,key,result.spelled] where !value.isEmpty && !terms.contains(value) {
            terms.append(value)
        }
        if fragmentsForVoice {
            let compact=name.filter{$0.isLetter || $0.isNumber}
            for term in [compact,String(compact.prefix(2)),String(compact.suffix(2)),String(compact.prefix(1))] {
                if !term.isEmpty,!terms.contains(term) {terms.append(term)}
            }
        }
        queries=terms.isEmpty ? [name] : terms
    }

    func matches(_ text:String?,group:Bool)->Bool {
        guard let raw=text?.trim,!raw.isEmpty else {return false}
        func same(_ candidate:String)->Bool {
            var unused=[String]()
            return Self.parts(candidate,fragments:&unused,format:false).digits==key
        }
        if same(raw) {return true}
        // WeChat can append the current member count to group titles.
        return group && same(Self.groupTitle(raw))
    }

    static func groupTitle(_ text:String)->String {
        let raw=text.trim
        guard let range=raw.range(of:#"\s*(?:\(\s*[0-9]+\s*人?\s*\)|（\s*[0-9]+\s*人?\s*）)$"#,options:.regularExpression) else {return raw}
        return String(raw[..<range.lowerBound]).trim
    }

    private static func parts(_ name:String,fragments:inout [String],format:Bool=true)->(digits:String,spelled:String,numeric:Bool) {
        var cursor=name.startIndex,key="",words="",numeric=false
        func appendText(_ s:String) {
            key+=s;words+=s
            if !s.trim.isEmpty {fragments.append(s.trim)}
        }
        for m in numbers.matches(in:name,range:NSRange(name.startIndex...,in:name)) {
            guard let range=Range(m.range,in:name) else {continue}
            appendText(String(name[cursor..<range.lowerBound]))
            let raw=String(name[range])
            if let value=digits(raw) {
                numeric=true;key+=value
                if format,let n=Int(value),String(n)==value,n<=999_999_999 {
                    let f=NumberFormatter();f.locale=Locale(identifier:"zh_CN");f.numberStyle = .spellOut
                    words+=f.string(from:NSNumber(value:n)) ?? raw
                } else {words+=raw}
            } else {appendText(raw)}
            cursor=range.upperBound
        }
        appendText(String(name[cursor...]))
        // Dictation may insert spacing only at a Chinese/Arabic digit boundary.
        if numeric {
            key=key.replacingOccurrences(of:#"(?<=\p{Han})\s+(?=[0-9])|(?<=[0-9])\s+(?=\p{Han})"#,with:"",options:.regularExpression)
        }
        return (key,words,numeric)
    }

    static func digits(_ raw:String)->String? {
        let units:[Character:Int]=["十":10,"百":100,"千":1000,"万":10000,"亿":100000000]
        func digit(_ c:Character)->Int? {
            if c=="两" {return 2}
            guard let n=c.wholeNumberValue,(0...9).contains(n) else {return nil}
            return n
        }
        if !raw.contains(where:{units[$0] != nil}) {
            let digits=raw.compactMap(digit)
            return digits.count==raw.count ? digits.map(String.init).joined() : nil
        }
        var total=0,section=0,previous=10000,big=1_000_000_000,pending:Int?
        for c in raw {
            if let d=digit(c) {
                if let pending,pending != 0 {return nil}
                pending=d
            } else if let unit=units[c] {
                if unit>=10000 {
                    let amount=section+(pending ?? 0)
                    guard unit<big,amount>0 else {return nil}
                    total+=amount*unit;big=unit;section=0;previous=10000
                } else {
                    guard unit<previous else {return nil}
                    guard let n=pending ?? (unit==10 && section==0 ? 1:nil),n>0 else {return nil}
                    section+=n*unit;previous=unit
                }
                pending=nil
            }
        }
        return String(total+section+(pending ?? 0))
    }
}

extension NameSearch {
    // Compare Chinese syllables, not loose substring matches. Digits and Latin
    // account names keep their normal identity rules.
    static func soundsLike(_ a:String,_ b:String)->Bool {
        let lhs=Array(a.filter{!$0.isWhitespace}),rhs=Array(b.filter{!$0.isWhitespace})
        guard lhs.count==rhs.count,(2...8).contains(lhs.count),
              (lhs+rhs).allSatisfy({ c in c.unicodeScalars.allSatisfy{(0x3400...0x9fff).contains($0.value)} }) else {return false}
        var near=0
        for (x,y) in zip(lhs,rhs) where x != y {
            let l=Dialogue.reading(x),r=Dialogue.reading(y)
            if l==r {continue}
            func loose(_ p:String)->String {
                p.replacingOccurrences(of:"zh",with:"z").replacingOccurrences(of:"ch",with:"c")
                    .replacingOccurrences(of:"sh",with:"s").replacingOccurrences(of:"ng",with:"n")
            }
            let xSound=loose(l),ySound=loose(r)
            let nasal=min(xSound.count,ySound.count)>=2 && (xSound+"n"==ySound || ySound+"n"==xSound)
            guard (xSound==ySound || nasal),near==0 else {return false}
            near+=1
        }
        return true
    }
    static func suggestions(_ who:String,_ rows:[ChatSurface.Row])->[ChatSurface.Row] {
        let ordered=rows.sorted{$0.rect.minY<$1.rect.minY}
        return SpokenMatch(who).ranked(ordered,phonetic:true,title:{$0.name}).map{$0.row}
    }
}
