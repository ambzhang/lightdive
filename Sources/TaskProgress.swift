import Foundation

/// A choice refers to the list the user heard. Reuse the index only for the
/// original list, otherwise follow a unique identity to its new coordinates.
enum ChoiceBinding {
    static func resolve<T:Equatable,Identity:Equatable>(_ picked:T,from old:[T],in fresh:[T],
                                                        by identity:(T)->Identity)->T? {
        guard old.contains(picked) else {return nil}
        if old==fresh {return picked}
        let key=identity(picked)
        guard old.filter({identity($0)==key}).count==1 else {return nil}
        let matches=fresh.filter{identity($0)==key}
        return matches.count==1 ? matches.first:nil
    }
    static func control(_ item:LocalOption,_ old:[LocalOption],_ fresh:[LocalOption])->LocalOption? {
        if old != fresh && item.label.trim.isEmpty {return nil}
        return resolve(item,from:old,in:fresh,by:{$0.label})
    }
}

/// Evidence is scoped to a single delivery and never persisted. Compare counts
/// of outgoing copies, not view coordinates, which can shift on any repaint.
struct OutgoingEvidence:Equatable {
    enum Source { case native, table, labelled }
    let source:Source
    let copies:Int
    let lastMatches:Bool
    func hasNewCopy(after old:Self?)->Bool {
        guard lastMatches,copies>0 else {return false}
        guard let old else {return true}
        if old.copies==0 {return true}
        return source==old.source && copies>old.copies
    }
}

/// Only these numeric fields and fixed state names are written to the journal.
/// Instructions, locations, accessibility objects and chat data stay in memory.
struct TaskProgress:Equatable {
    enum Phase:String {case working,waiting,attemptingSend,verifiedSend,finished,failed,uncertain,cancelled}
    let index:Int
    let count:Int
    var phase:Phase
    var unverifiedPointer=false
    init(_ index:Int,_ count:Int,_ phase:Phase) {
        self.index=index;self.count=count;self.phase=phase
    }
    init?(_ fields:[String:String]) {
        guard let i=Int(fields["index"] ?? ""),let n=Int(fields["count"] ?? ""),i>0,i<=n,
              let p=Phase(rawValue:fields["phase"] ?? "") else {return nil}
        self.init(i,n,p)
        unverifiedPointer=fields["pointer"]=="unverified"
    }
    var fields:[String:String] {
        var data=["index":String(index),"count":String(count),"phase":phase.rawValue]
        if unverifiedPointer {data["pointer"]="unverified"}
        return data
    }
    var summary:String {
        let step="第 \(index)/\(count) 步"
        switch phase {
        case .working:return step+"没有完成记录。"
        case .waiting:return step+"停在等待补充信息时。"
        case .attemptingSend,.uncertain:return step+"已尝试发送，结果未核实。"
        case .verifiedSend:return step+"已核实发送。"
        case .finished:
            let state=index==count ? "已执行完全部 \(count) 步。":step+"已执行。"
            return unverifiedPointer ? state+"部分后台操作未核实界面变化。":state
        case .failed:return step+"未完成。"
        case .cancelled:return step+"已停止。"
        }
    }
}
