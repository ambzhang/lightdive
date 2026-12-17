import Foundation

/// An explicit correction points to an installed bundle, never to a free-form
/// command. Recheck its identity before using a name saved on a previous run.
struct AppAlias:Codable,Equatable,Identifiable {
    let heard:String
    let name:String
    let bundle:String
    var id:String {ApplicationSearch.key(heard)}
    static let storage="localApplicationAliases.v1"

    static func read(_ defaults:UserDefaults)->[Self] {
        guard let data=defaults.data(forKey:storage),
              let rows=try? JSONDecoder().decode([Self].self,from:data) else {return []}
        return rows
    }

    static func application(_ word:String,aliases:[Self],lookup:(String)->String?)->LaunchRequest? {
        let key=ApplicationSearch.key(word)
        let stem=ApplicationSpelling.stem(word)
        let row=aliases.first(where:{$0.id==key})
        if let row,lookup(row.name)==row.bundle {
            return LaunchRequest(name:row.name,bundle:row.bundle,followUp:"")
        }
        if let id=lookup(word) {return LaunchRequest(name:word,bundle:id,followUp:"")}
        // Reuse a correction across optional category words only if unambiguous.
        let related=aliases.filter{ApplicationSpelling.stem($0.heard)==stem}
        if !stem.isEmpty,Set(related.map{$0.bundle}).count==1,let prior=related.first,
           lookup(prior.name)==prior.bundle {
            return LaunchRequest(name:prior.name,bundle:prior.bundle,followUp:"")
        }
        return nil
    }

    static func correction(_ text:String)->String? {
        let line=Local.phrase(text)
        guard let fields=QuickPlan.parts(#"^(?:不对[，,。\s]*)?(?:(?:我刚才|刚才我|刚才|我)?(?:说的|要打开的|想打开的)是|不是[^\s，,。]{1,40}[，, ]+是|(?:应用名|应用名称|刚才的应用)(?:改成|改为)|改成|改为)[，,：:\s]*(?:打开|启动)?(.+)$"#,line) else {return nil}
        return DirectMessage.unquote(fields[0]).trim
    }

    static func candidates(_ term:String,names:[String],browsers:[String]=[],learned:[Self]=[],lookup:(String)->String?)->[LaunchRequest] {
        let match=ApplicationSpelling(term)
        guard !match.key.isEmpty else {return []}
        let scoped=match.browser && !browsers.isEmpty
        let available=scoped ? browsers:names
        var ranked=[(String,Int)]()
        for name in Set(available) {
            let score=match.rank(name)
            if score>0 {ranked.append((name,score))}
        }
        // Let pronunciations learned from explicit corrections compete with
        // installed names. Never promote an implicit guess to a saved choice.
        for prior in learned where match.rank(prior.heard)>=83 {
            if lookup(prior.name)==prior.bundle && (!scoped || browsers.contains(prior.name)) {
                ranked.append((prior.name,88))
            }
        }
        // An unclear product name can still identify a class of applications.
        if ranked.isEmpty && scoped {ranked=browsers.map{($0,1)}}
        ranked.sort{$0.1 != $1.1 ? $0.1>$1.1 : $0.0.localizedStandardCompare($1.0) == .orderedAscending}
        var seen=Set<String>()
        return ranked.compactMap { (name,score) in
            if let first=ranked.first,first.1>=90,score<first.1 {return nil}
            guard let bundle=lookup(name),seen.insert(bundle).inserted else {return nil}
            return .init(name:name,bundle:bundle,followUp:"")
        }
    }
}

/// Compare only the application slot with names supplied by the OS. The
/// original spelling is retained for launch and for numbered choices.
struct ApplicationSpelling {
    private static let browserWords=["浏览器","瀏覽器","browser"]
    private static let categories=browserWords+["应用程序","应用","软件","客户端","编辑器","播放器","app"]
    static func stem(_ text:String)->String {
        let key=ApplicationSearch.key(text)
        guard let kind=categories.first(where:{key.count>$0.count && key.hasSuffix($0)}) else {return key}
        return String(key.dropLast(kind.count))
    }
    static func parts(_ name:String)->[String] {
        var parts=[String](),word=""
        for c in name {
            let separator = !c.isLetter && !c.isNumber
            if separator || (c.isUppercase && word.last?.isLowercase==true) {
                if !word.isEmpty {parts.append(word);word=""}
            }
            if !separator {word.append(c)}
        }
        if !word.isEmpty {parts.append(word)}
        return parts
    }
    private static func compact(_ text:String)->String {
        ApplicationSearch.key(text).filter{$0.isLetter || $0.isNumber}
    }

    // A lightweight spelling-to-sound key for Latin product names. Compare
    // vowel groups and common graphemes without a per-product pronunciation list.
    static func sound(_ word:String)->String? {
        guard word.count>=3,word.allSatisfy({$0.isASCII && $0.isLetter}) else {return nil}
        var s=word.lowercased()
        for (cluster,phone) in [("ph","f"),("ck","k"),("qu","kw"),("dg","g")] {
            s=s.replacingOccurrences(of:cluster,with:phone)
        }
        let chars=Array(s)
        var result=""
        for (i,c) in chars.enumerated() {
            let soft=i+1<chars.count && "eiy".contains(chars[i+1])
            let phone:Character
            switch c {
            case "g" where soft:phone="j"
            case "c":phone=soft ? "s":"k"
            case "a","e","i","o","u","y":phone="_"
            default:phone=c
            }
            if result.last != phone {result.append(phone)}
        }
        return result.count>=3 ? result:nil
    }

    let key:String
    let browser:Bool
    private let phone:String?
    init(_ phrase:String) {
        let full=ApplicationSearch.key(phrase)
        browser=Self.browserWords.contains(where:{full.hasSuffix($0) && full != $0})
        key=Self.compact(Self.stem(phrase))
        phone=Self.sound(key)
    }
    func rank(_ label:String)->Int {
        let full=Self.compact(label)
        guard !key.isEmpty,!full.isEmpty else {return 0}
        if key==full {return 100}
        let numbers=SpokenMatch.numberRuns(key)
        guard numbers.isEmpty || numbers==SpokenMatch.numberRuns(full) else {return 0}
        let parts=Self.parts(label).map{$0.lowercased()}
        if parts.contains(key) && (key.count>1 || full.count<=2) {return 95}
        let stem=Self.stem(full)
        if key==stem {return 94}
        if key.count<2 {return 0}
        var best=full.contains(key) ? 80:0
        for candidate in Set([full,stem]+parts) where candidate.count>=2 {
            if NameSearch.soundsLike(key,candidate) {return 90}
            if let phone,phone==Self.sound(candidate) {return 90}
            if SpokenMatch.similarity(key,candidate)>=SpokenMatch.minimum {best=85}
        }
        return best
    }
}
