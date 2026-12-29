import AVFoundation
import Combine

@MainActor final class Meter:ObservableObject {
    @Published private(set) var samples = Array(repeating:0.0,count:25)
    private var last:Double=0
    private var smoothed:Double=0
    func update(_ power:Double) {
        let t=tick()
        guard t-last>=0.032 else {return}
        last=t
        smoothed=max(power,smoothed*0.66)
        samples=Array(samples.dropFirst())+[smoothed]
    }
    func reset(){samples=Array(repeating:0.0,count:25);smoothed=0}
    nonisolated static func amplitude(_ channel:UnsafePointer<Float>,_ count:Int)->Double {
        guard count>0 else {return 0}
        var sum:Float=0
        for i in 0..<count {let x=channel[i];sum += x*x}
        let rms=sqrt(Double(sum)/Double(count))
        return min(1,max(0,(20*log10(max(rms,0.00001))+57)/43))
    }
}

// Ignore changes limited to spacing and final punctuation when measuring stability.
// A sustained level from a fan, music or input gain must never block submission.
struct SpeechBoundary {
    private var signature = ""
    private var changedAt = 0.0
    private var loudAt = -Double.infinity
    static func key(_ text:String) -> String {
        text.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"，,。！？.!?、：:；;")))
            .filter{!$0.isWhitespace}.lowercased()
    }
    static func isStop(_ text:String) -> Bool {
        ["停","停止","停下","停一下","停止操作","停止执行","停止任务","取消任务","取消操作","别执行了","stop"].contains(key(text))
    }
    mutating func level(_ value:Double,at now:Double) {
        if value>0.42 {loudAt=now}
    }
    mutating func revise(_ text:String,at now:Double) -> Bool {
        let key=Self.key(text)
        guard !key.isEmpty,key != signature else {return false}
        signature=key;changedAt=now
        return true
    }
    func delay(at now:Double) -> Double {
        if Self.isStop(signature) {return max(0,changedAt+0.18-now)}
        let quiet=max(changedAt+0.90,loudAt+0.45)
        return max(0,min(quiet,changedAt+1.40)-now)
    }
}

@MainActor protocol SpeechInput:AnyObject {
    var suppliesEndpoint:Bool {get}
    var speaking:Bool {get}
    func listen(locale:String, onLevel:@escaping (Double)->Void, onText:@escaping (String)->Void, finish:@escaping (String?)->Void) async throws
    func stop()
    func say(_ text:String)
}

extension SpeechInput {
    var suppliesEndpoint:Bool {false}
}

@MainActor final class Voice {
    private lazy var player = AVSpeechSynthesizer()
    private var spoken=false
    static var mic:Bool {AVCaptureDevice.authorizationStatus(for:.audio) == .authorized}
    var speaking:Bool {spoken && player.isSpeaking}
    func stop() {
        if spoken {player.stopSpeaking(at:.immediate);spoken=false}
    }
    func say(_ text:String) {
        stop()
        let u=AVSpeechUtterance(string:text.clipped(650))
        u.voice=AVSpeechSynthesisVoice(language:"zh-CN")
        u.rate=0.52;spoken=true
        player.speak(u)
    }
}
