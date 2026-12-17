import Foundation

/// Read Spotlight's application index, never a shell expression or a simulated
/// ⌘Space / Return sequence. No dictated text is passed to the child process.
struct ApplicationSearch {
    struct Entry {
        let url:URL
        let id:String
    }
    private var hits=[String:[Entry]]()
    private(set) var names=Set<String>()
    static func key(_ name:String)->String {
        var s=name.trim.folding(options:[.widthInsensitive,.caseInsensitive],locale:Locale(identifier:"en_US_POSIX")).lowercased()
        if s.hasSuffix(".app") {s=String(s.dropLast(4))}
        return s.filter{!$0.isWhitespace}
    }
    mutating func append(_ entry:Entry,names:[String]) {
        self.names.formUnion(names.filter{!$0.trim.isEmpty})
        for key in Set(names.map(Self.key)) where !key.isEmpty {
            if hits[key]?.contains(where:{$0.url==entry.url}) != true {hits[key,default:[]].append(entry)}
        }
    }
    func match(_ name:String) -> Entry? {
        guard let entries=hits[Self.key(name)] else {return nil}
        if entries.count==1 {return entries.first}
        // Prefer the system or user Applications directory over duplicate copies.
        return entries.first { Desktop.appDirectories.contains($0.url.deletingLastPathComponent().path) }
    }
    static func read() throws -> ApplicationSearch {
        let task=Process(),pipe=Pipe()
        task.executableURL=URL(fileURLWithPath:"/usr/bin/mdfind")
        task.arguments=["-0",#"kMDItemContentType == "com.apple.application-bundle""#]
        task.standardOutput=pipe
        task.standardError=FileHandle.nullDevice
        try task.run()
        let data=pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        var result=ApplicationSearch()
        for item in data.split(separator:0) {
            try Task.checkCancellation()
            let path=String(decoding:item,as:UTF8.self)
            let url=URL(fileURLWithPath:path,isDirectory:true)
            guard url.pathExtension.lowercased()=="app",!path.contains(".app/Contents/"),
                  let bundle=Bundle(url:url),let id=bundle.bundleIdentifier,bundle.executableURL != nil else {continue}
            let file=url.deletingPathExtension().lastPathComponent
            let localized=FileManager.default.displayName(atPath:path)
            let display=bundle.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String
            let indexed=NSMetadataItem(url:url)?.value(forAttribute:NSMetadataItemDisplayNameKey) as? String
            result.append(Entry(url:url,id:id),names:[file,localized,display,indexed].compactMap{$0})
        }
        return result
    }
}
