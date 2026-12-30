import Foundation

/// Supply the streaming recognizer's right context once. The microphone,
/// not this lookahead, owns the clock for joining an unfinished sentence.
struct SpeechProbe {
    private var voiced=false
    private var elapsed=0
    private var tried=false
    private var remaining=0
    private(set) var candidate:String?

    mutating func padding(for samples:[Float],quiet:Double)->Int {
        guard !tried else {return 0}
        if !voiced {voiced=samples.contains{abs($0)>0.012}}
        guard voiced else {return 0}
        elapsed+=samples.count
        guard elapsed<=64000,quiet>=0.22,Double(elapsed)/16000-quiet>=0.18 else {return 0}
        tried=true
        remaining=max(0,Int((1.55-quiet)*16000))
        return remaining
    }

    mutating func hold(_ text:String?) {candidate=text}

    // Do not decode silence twice. A mixed block, even one that has only a
    // single voiced frame, goes into the recognizer in full on resumption.
    mutating func covered(_ samples:[Float],quiet:Double)->Bool {
        guard remaining>0 else {return false}
        guard quiet>=Double(samples.count)/16000,
              samples.allSatisfy({abs($0)<0.008}) else {
            remaining=0;candidate=nil
            return false
        }
        remaining=max(0,remaining-samples.count)
        return true
    }
}
