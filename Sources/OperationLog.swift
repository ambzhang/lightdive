import Foundation
import Darwin
import OSLog

/// Events are constructed from control flow, never from raw commands, error
/// descriptions, OCR text, UI labels, recipient names or action payloads.
final class OperationLog: @unchecked Sendable {
    static let standard:OperationLog = {
        let days=UserDefaults.standard.integer(forKey:"logRetentionDays")
        let size=UserDefaults.standard.integer(forKey:"logBudgetMB")
        return OperationLog(directory:FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/LightCue",isDirectory:true),
            limit:min(100,max(1,size/2))*1024*1024,days:days)
    }()
    enum Event:String,Codable {
        case checkpoint,launch,permissions,voiceIssue,start,step,activate,delivery,picker,choice,selected
        case lookup,observe,miss,action,applied,receipt,summary,finish,failed,cancelled
    }
    struct Entry:Codable {
        let time:Date
        let version:String
        let task:UUID
        let event:Event
        let fields:[String:String]
    }
    private let queue=DispatchQueue(label:"app.lightcue.operations",qos:.utility)
    private let directory:URL
    private let active,previous:URL
    private let limit:Int
    private let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "test"
    private let logger=Logger(subsystem:"app.lightcue.mac",category:"operations")
    init(directory:URL,limit:Int=1024*1024,days:Int=0) {
        self.directory=directory;self.limit=limit
        active=directory.appendingPathComponent("operations.jsonl")
        previous=directory.appendingPathComponent("operations.1.jsonl")
        if days>0 {
            let cutoff=Date().addingTimeInterval(-86400*Double(days))
            let decoder=JSONDecoder();decoder.dateDecodingStrategy = .iso8601
            for path in [previous,active] {
                guard let info=try? path.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
                      info.isRegularFile==true,info.isSymbolicLink==false,let bytes=try? Data(contentsOf:path) else {continue}
                var filtered=Data()
                for row in bytes.split(separator:10) {
                    if let entry=try? decoder.decode(Entry.self,from:Data(row)),entry.time<cutoff {continue}
                    filtered.append(row);filtered.append(10)
                }
                if filtered.count<bytes.count {try? filtered.write(to:path,options:.atomic)}
            }
        }
    }
    func write(_ task:UUID,_ event:Event,_ fields:[String:String]=[:]) {
        let entry=Entry(time:Date(),version:version,task:task,event:event,fields:fields)
        queue.async { [self] in
            do {
                let encoder=JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
                var bytes=try encoder.encode(entry)
                bytes.append(10)
                try append(bytes)
            } catch {
                // Logging must never change the outcome of an operation.
                logger.error("lightdive operation log unavailable, error code \((error as NSError).code)")
            }
        }
    }
    private func append(_ bytes:Data) throws {
        let files=FileManager.default
        try files.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let size=(try? files.attributesOfItem(atPath:active.path)[.size] as? NSNumber)?.intValue ?? 0
        if size>0 && size+bytes.count>limit {
            guard rename(active.path,previous.path)==0 else {throw POSIXError(.EIO)}
        }
        let fd=open(active.path,O_WRONLY|O_APPEND|O_CREAT|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard fd>=0 else {throw POSIXError(.EIO)}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer {try? file.close()}
        try file.write(contentsOf:bytes)
    }
    func flush(){queue.sync{}}
    func lastProgress()->TaskProgress? {
        queue.sync {
            let decoder=JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            for file in [active,previous] {
                guard let data=try? Data(contentsOf:file,options:.mappedIfSafe) else {continue}
                for line in data.split(separator:10).reversed() {
                    if let e=try? decoder.decode(Entry.self,from:Data(line)),
                       e.event == .checkpoint,let progress=TaskProgress(e.fields) {return progress}
                }
            }
            return nil
        }
    }
    func recent() -> [Timing] {
        queue.sync {
            let decoder=JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var list=[Timing]()
            for file in [active,previous] {
                guard let data=try? Data(contentsOf:file,options:.mappedIfSafe) else {continue}
                for line in data.split(separator:10).reversed() {
                    guard let e=try? decoder.decode(Entry.self,from:Data(line)),e.event == .summary,
                          let title=e.fields["route"],let total=Int(e.fields["ms"] ?? "") else {continue}
                    list.append(Timing(date:e.time,route:title,total:total))
                    if list.count==50 {return list}
                }
            }
            return list
        }
    }
    static func failure(_ error:Error)->[String:String] {
        if let problem=error as? Problem {return ["reason":"operation","site":problem.site]}
        if let target=error as? UnconfirmedTarget {return ["reason":"unconfirmed","site":target.site]}
        if error is CancellationError {return ["reason":"cancelled"]}
        return ["reason":String(describing:type(of:error)),"code":String((error as NSError).code)]
    }
}
