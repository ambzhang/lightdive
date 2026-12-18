import Vision
import Foundation
import CoreGraphics

enum Reader {
    static func query(_ command:String) -> String? {
        if command == "本机读屏" || command == "本机提取文字" {return ""}
        if command.hasPrefix("本机查找") {
            return String(command.dropFirst(4)).trim.trimmingCharacters(in:CharacterSet(charactersIn:"「」“”\""))
        }
        return nil
    }
    struct Result {
        var text:String
        var mark:Action?
        var options=[LocalOption]()
        var contactTitles=[String]()
    }
    struct Scan:@unchecked Sendable {
        let observations:[VNRecognizedTextObservation]
    }
    static func scan(_ image:Data)throws->Scan {
        try Task.checkCancellation()
        let reader=VNRecognizeTextRequest()
        reader.recognitionLevel = .accurate
        reader.recognitionLanguages=["zh-Hans","en-US"]
        reader.usesLanguageCorrection=false
        try VNImageRequestHandler(data:image,options:[:]).perform([reader])
        try Task.checkCancellation()
        return Scan(observations:reader.results ?? [])
    }
    static func searchLabels(_ image:Data)throws->[LocalOption] {
        searchLabels(try scan(image))
    }
    static func searchLabels(_ scan:Scan)->[LocalOption] {
        let labels=scan.observations.compactMap { item -> LocalOption? in
            guard let text=item.topCandidates(1).first?.string.trim,SearchUI.launcher(text) else {return nil}
            return LocalOption(label:text,x:(item.boundingBox.midX*1000).clamped,y:((1-item.boundingBox.midY)*1000).clamped)
        }
        return LocalOption.ordered(labels)
    }
    static func recognize(_ image:Data,_ term:String,exact:Bool=false,rosterFrame:CGRect?=nil) throws -> Result {
        try recognize(scan(image),term,exact:exact,rosterFrame:rosterFrame)
    }
    static func recognize(_ scan:Scan,_ term:String,exact:Bool=false,rosterFrame:CGRect?=nil) throws -> Result {
        let lines = scan.observations.compactMap {$0.topCandidates(1).first}
        if lines.isEmpty {throw Problem("本机没有识别到文字。请让目标区域清晰可见。")}
        var result=try match(lines,term,exact:exact)
        if let frame=rosterFrame {
            let labels=ChatVision.project(scan.observations,onto:frame)
            result.contactTitles=ChatVision.roster(labels,frame:frame)?.rows.map(\.name) ?? []
        }
        return result
    }
    private static func match(_ lines:[VNRecognizedText],_ term:String,exact:Bool)throws->Result {
        if term.isEmpty {
            return Result(text:lines.map{$0.string}.joined(separator:"\n").clipped(12000),mark:nil)
        }
        let found = lines.compactMap { line -> CGRect? in
            if exact && line.string.trim.localizedCaseInsensitiveCompare(term) != .orderedSame {return nil}
            guard let range = line.string.range(of:term,options:[.caseInsensitive,.widthInsensitive]) else {return nil}
            return (try? line.boundingBox(for:range))?.boundingBox
        }
        if found.isEmpty {
            let candidates=lines.compactMap{line->LocalOption? in
                let str=line.string.trim
                guard let r=try? line.boundingBox(for:line.string.startIndex..<line.string.endIndex)?.boundingBox else {return nil}
                return LocalOption(label:str,x:(r.midX*1000).clamped,y:((1-r.midY)*1000).clamped)
            }
            let ranked=SpokenMatch(term).ranked(LocalOption.ordered(candidates),title:{$0.label}).map{$0.row}
            if let first=ranked.first {
                let dot=Action(action:.point,text:first.label,x:first.x,y:first.y)
                return Result(text:"找到 \(ranked.count) 处相近文字",mark:dot,options:ranked)
            }
        }
        let options=LocalOption.ordered(found.map{ LocalOption(label:term,x:($0.midX*1000).clamped,y:((1-$0.midY)*1000).clamped) })
        if exact && found.count>1 {return Result(text:"",mark:nil,options:options)}
        guard let r = found.first else {throw Problem("本机没有找到「\(term)」。")}
        let dx = (Double(r.midX)*1000).clamped
        let dy = ((1-Double(r.midY))*1000).clamped
        let title = "找到 \(found.count) 处「\(term)」"
        let mark = Action(action:.point,text:term,x:dx,y:dy)
        return Result(text:title,mark:mark,options:options)
    }
}
private extension Double {
    var clamped:Double {min(1000,max(0,self))}
}
