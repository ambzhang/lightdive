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
        }
        for name in words.contacts {
            add(name,"1.8")
            if name != name.lowercased() {add(name.lowercased(),"1.8")}
        }
        for name in words.automatic {
            // Short Latin names have few acoustic cues in mixed-language speech.
            let score=(name.count<=6 && name.allSatisfy{$0.isASCII && $0.isLetter}) ? "2.0":"1.1"
            add(name,score)
            if name != name.lowercased() {add(name.lowercased(),score)}
        }
        // Keep command phrases separate from installed apps and personal words.
        for phrase in QuickPlan.keys.keys.sorted() where phrase.count>=4 && phrase.first?.isASCII==false {
            add(phrase,"1.1")
        }
        // Spoken choices and list positions share the same ordinal grammar.
        // Bias the decoder without rewriting a name or dictated message.
        for number in "一二三四五六七八九十" {add("第"+String(number)+"个","1.8")}
        // Condition recognition on the launch grammar for all products. A
        // personal term alone is never assumed to be an application.
        for name in words.applications {
            for verb in LaunchRequest.launchWords {
                add(verb+" "+name,"1.9")
                if name != name.lowercased() {add(verb+" "+name.lowercased(),"1.9")}
            }
        }
        return lines.joined(separator:"/")
    }
}

struct SpeechWords:Equatable {
    static let storage="speech.personalWords.v1"
    var personal:[String]=[]
    var contacts:[String]=[]
    var automatic:[String]=[]
    var applications:[String]=[]
    static func make(personal:[String],aliases:[AppAlias],installed:[String],contacts:[String]=[])->Self {
        func forms(_ name:String)->[String] {
            guard !name.contains("/") else {return []}
            // Spoken product names often omit a vendor prefix. Give the same
            // treatment to every name regardless of vendor, script or product.
            let parts=ApplicationSpelling.parts(name)
            var forms=[name]
            if parts.count>1,let last=parts.last,last.count>=3,last.contains(where:{$0.isLetter}) {
                forms.append(last)
            }
            return forms
        }
        let preferred=personal+aliases.flatMap{forms($0.name)}
        let common=installed.flatMap(forms).filter{(2...32).contains($0.count)}
        let automatic=Set(common).sorted()
        let products=Set(automatic+aliases.flatMap{forms($0.name)})
        return Self(personal:preferred,contacts:contacts,automatic:automatic,applications:products.sorted())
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
