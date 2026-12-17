import Foundation

/// X-ASR uses SentencePiece word starts (including before Chinese characters).
/// Validate every piece locally: one unknown token can invalidate an entire
/// sherpa-onnx context graph. Never pass user text as hotword syntax.
struct HotwordTable {
    private let pieces:Set<String>
    init(text:String) {
        pieces=Set(text.split(whereSeparator:\.isNewline).compactMap { line in
            guard let i=line.lastIndex(of:" "),Int(line[line.index(after:i)...]) != nil else {return nil}
            return String(line[..<i])
        })
    }
    init(folder:URL) throws {
        self.init(text:try String(contentsOf:folder.appendingPathComponent("tokens.txt"),encoding:.utf8))
    }
    private func encodeWord(_ word:String)->[String]? {
        let letters=Array("▁"+word)
        // Prefer the shortest valid segmentation, with longer leading pieces
        // on ties. Backtrack when a suffix has no entry in this vocabulary.
        var best=[[String]?](repeating:nil,count:letters.count+1)
        best[letters.count]=[]
        for i in letters.indices.reversed() {
            for end in stride(from:letters.count,through:i+1,by:-1) {
                guard let rest=best[end],rest.count+1 < (best[i]?.count ?? Int.max) else {continue}
                let token=String(letters[i..<end])
                if pieces.contains(token) {best[i]=[token]+rest}
            }
        }
        return best[0]
    }
    func tokens(_ phrase:String)->String? {
        let clean=phrase.trim.precomposedStringWithCompatibilityMapping
        guard !clean.isEmpty,clean.count<=48 else {return nil}
        var groups=[String](),latin=""
        for c in clean {
            if c.isASCII && (c.isLetter || c.isNumber) {latin.append(c);continue}
            if !latin.isEmpty {groups.append(latin);latin=""}
            if c.isWhitespace || "-.·_".contains(c) {continue}
            guard c.isLetter || c.isNumber else {return nil}
            groups.append(String(c))
        }
        if !latin.isEmpty {groups.append(latin)}
        var result=[String]()
        for group in groups {
            guard let sequence=encodeWord(group) else {return nil}
            result+=sequence
        }
        guard result.first?.hasPrefix("▁")==true else {return nil}
        return result.joined(separator:" ")
    }

    func graph(_ words:SpeechWords)->String {
        var seen=Set<String>(),lines=[String]()
        func add(_ phrase:String,_ score:String) {
            guard let token=tokens(phrase),seen.insert(token).inserted else {return}
            lines.append(token+" :"+score)
        }
        for name in words.personal {
            add(name,"2.0")
            if name != name.lowercased() {add(name.lowercased(),"2.0")}
            if name.lowercased()=="edge" {
                add("打开 Edge","1.9")
                add("打开 edge","1.9")
            }
        }
        for name in words.automatic {add(name,"1.1")}
        return lines.joined(separator:"/")
    }
}

struct SpeechWords:Equatable {
    static let storage="speech.personalWords.v1"
    var personal:[String]=[]
    var automatic:[String]=[]
    static func make(personal:[String],aliases:[AppAlias],installed:[String])->Self {
        let apps=Set(installed.map(ApplicationSearch.key))
        var preferred=personal+aliases.map{$0.name}
        var common=["轻指"]
        if apps.contains("microsoftedge") || apps.contains("edge") {preferred.append("Edge")}
        for (name,local) in [("wechat","微信"),("dingtalk","钉钉"),("lark","飞书"),("feishu","飞书"),
                             ("wework","企业微信"),("googlechrome","Chrome"),("safari","Safari"),
                             ("notes","备忘录"),("systemsettings","系统设置"),("textedit","文本编辑")] {
            if apps.contains(name) {common.append(local)}
        }
        // Keep long, generic system component labels out of the acoustic bias.
        let shortNames=installed.filter { (2...16).contains($0.count) && !$0.contains(" ") }
        return Self(personal:preferred,automatic:common+shortNames.sorted())
    }
}

/// Pass immutable snapshots to the serial decode worker. Never read preferences
/// or build graphs on the microphone callback thread.
final class SpeechWordSource:@unchecked Sendable {
    private let lock=NSLock()
    private var words=SpeechWords()
    private var seconds=EndpointPacing.defaultSeconds
    var pause:Double {
        get {lock.withLock {seconds}}
        set {lock.withLock {seconds=newValue}}
    }
    func set(_ value:SpeechWords) {lock.withLock {words=value}}
    func get()->SpeechWords {lock.withLock {words}}
}
