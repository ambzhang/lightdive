import Foundation

/// Derived only from structured chat rows, never from a transcript, a draft or
/// the plain text returned by the screen reader. Keep this cache per user.
struct ContactVocabulary:Equatable {
    static let limit=128
    private static let storage="speech.chatTitles.v1"
    private static let preference="speech.learnChatTitles"
    private(set) var enabled:Bool
    private(set) var names:[String]
    // Order changes should not rebuild the decoder graph.
    var active:[String] {enabled ? names.sorted():[]}

    init(_ prefs:UserDefaults) {
        enabled=prefs.object(forKey:Self.preference) as? Bool ?? true
        names=Array((prefs.stringArray(forKey:Self.storage) ?? []).prefix(Self.limit))
    }
    mutating func setEnabled(_ value:Bool,in prefs:UserDefaults) {
        enabled=value
        prefs.set(value,forKey:Self.preference)
    }
    mutating func remove(_ word:String?,in prefs:UserDefaults) {
        if let word {names.removeAll{$0==word}} else {names=[]}
        save(prefs)
    }
    private func save(_ prefs:UserDefaults) {
        if names.isEmpty {prefs.removeObject(forKey:Self.storage)}
        else {prefs.set(names,forKey:Self.storage)}
    }
    static func spokenName(_ title:String)->String? {
        guard title.utf8.count<=256,!title.contains(where:\.isNewline) else {return nil}
        let raw=NameSearch.groupTitle(title.precomposedStringWithCompatibilityMapping)
        guard !raw.contains("..."),raw.rangeOfCharacter(from:CharacterSet(charactersIn:":/@\\!?。！？,，;；"))==nil,
              !ChatVision.Line(text:raw,rect:.zero).clock else {return nil}
        let word=raw.split(whereSeparator:{!$0.isLetter && !$0.isNumber}).joined(separator:" ")
        guard word.count<=32,word.contains(where:\.isLetter) else {return nil}
        return word
    }
    mutating func learn(_ titles:[String],table:HotwordTable,in prefs:UserDefaults) {
        guard enabled else {return}
        var seen=Set<String>(),recent=[String]()
        let existing=Set(names)
        for title in titles {
            guard let word=Self.spokenName(title),
                  existing.contains(word) || table.tokens(word) != nil,
                  seen.insert(word.lowercased()).inserted else {continue}
            recent.append(word)
            if recent.count==Self.limit {break}
        }
        guard !recent.isEmpty else {return}
        let updated=recent+names.filter{!seen.contains($0.lowercased())}.prefix(Self.limit-recent.count)
        guard updated != names else {return}
        names=updated
        save(prefs)
    }
}
