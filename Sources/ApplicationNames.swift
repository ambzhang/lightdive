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
        if let row=aliases.first(where:{$0.id==key}),lookup(row.name)==row.bundle {
            return LaunchRequest(name:row.name,bundle:row.bundle,followUp:"")
        }
        if let id=lookup(word) {return LaunchRequest(name:word,bundle:id,followUp:"")}
        // Only normalize speech inside a recognized app-name slot. "Age"
        // in a message, web query, note or control name stays literal.
        var short=key
        if let suffix=["浏览器","瀏覽器","browser"].first(where:{key.hasSuffix($0) && key.count>$0.count}) {
            short=String(key.dropLast(suffix.count))
        }
        let alternatives:[String]
        let browserH = ["h浏览器","微软h浏览器","hbrowser"].contains(key)
        switch browserH ? "edge":short {
        case "age","edge","microsoftedge","微软edge","艾吉","埃奇":
            alternatives=["Microsoft Edge","Edge"]
        case "chrome","谷歌","googlechrome":alternatives=["Google Chrome","Chrome"]
        case "firefox","火狐":alternatives=["Firefox"]
        case "safari":alternatives=["Safari"]
        default:alternatives=short==key ? []:[short]
        }
        for name in alternatives {
            if let id=lookup(name) {return .init(name:name,bundle:id,followUp:"")}
        }
        return nil
    }

    static func correction(_ text:String)->String? {
        let line=Local.phrase(text)
        guard let fields=QuickPlan.parts(#"^(?:(?:我刚才|刚才我|刚才|我)?(?:说的|要打开的|想打开的)是|不是[^\s，,。]{1,40}[，, ]+是|(?:应用名|应用名称|刚才的应用)(?:改成|改为)|改成|改为)[，,：:\s]*(?:打开|启动)?(.+)$"#,line) else {return nil}
        return DirectMessage.unquote(fields[0]).trim
    }

    static func candidates(_ term:String,names:[String],lookup:(String)->String?)->[LaunchRequest] {
        let query=ApplicationSearch.key(term)
        guard !query.isEmpty else {return []}
        let suffix="浏览器"
        let stem=query.hasSuffix(suffix) && query.count>suffix.count ? String(query.dropLast(suffix.count)):query
        let matcher=SpokenMatch(stem)
        let ranked=matcher.ranked(names,phonetic:true,title:{$0})
        let options=ranked.isEmpty ? names.filter{ApplicationSearch.key($0).contains(stem)}.sorted{$0.localizedStandardCompare($1) == .orderedAscending}
            : ranked.sorted{$0.score != $1.score ? $0.score>$1.score : $0.row.localizedStandardCompare($1.row) == .orderedAscending}.map{$0.row}
        var seen=Set<String>()
        return options.compactMap { name in
            guard let bundle=lookup(name),seen.insert(bundle).inserted else {return nil}
            return LaunchRequest(name:name,bundle:bundle,followUp:"")
        }
    }
}
