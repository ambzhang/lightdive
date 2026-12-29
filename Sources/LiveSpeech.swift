import Foundation
import AVFoundation

extension Profile {
    var openAITranscription:Bool {
        guard provider == .responses || provider == .chat,let url=try? endpoint() else {return false}
        return url.scheme=="https" && url.host?.lowercased()=="api.openai.com"
    }
}

enum LiveWire {
    static let endpoint=URL(string:"wss://api.openai.com/v1/realtime?intent=transcription")!
    static let model="gpt-live-transcribe"
    static func request(key:String) throws -> URLRequest {
        guard !key.trim.isEmpty,!key.contains(where:{$0.isNewline}) else {throw Problem("请在模型连接中填写 OpenAI API 密钥。")}
        var r=URLRequest(url:endpoint)
        r.setValue("Bearer "+key.trim,forHTTPHeaderField:"Authorization")
        return r
    }
    static func json(_ event:[String:Any]) throws -> String {
        String(decoding:try JSONSerialization.data(withJSONObject:event),as:UTF8.self)
    }
    static func setup(locale:String,terms:String,delay:String="low")throws->String {
        let language=["zh-CN":"zh-cn","zh-HK":"yue","en-US":"en"][locale] ?? "zh-cn"
        var words=["轻指","钉钉","微信","飞书","访达","备忘录","系统设置","隐私与安全性","文件传输助手","发消息","群聊","聊天框","聊天列表","会话列表"]
        for s in terms.components(separatedBy:CharacterSet(charactersIn:"，,、\n;；")).map(\.trim)
            where !s.isEmpty && !words.contains(s) {
            guard !s.contains(where:{"<>\r\n".contains($0)}) else {throw Problem("请去掉热词中的尖括号或换行。")}
            words.append(s)
        }
        let hint:[String:Any]=["model":model,"languages":[language],"delay":delay,"keywords":words,
            "prompt":"Live dictation of short macOS commands. App names, contact names and corrections such as 康熙的熙 may occur. Transcribe the speaker's words faithfully."]
        let input:[String:Any]=["format":["type":"audio/pcm","rate":24000] as [String:Any],"transcription":hint,"turn_detection":NSNull()]
        return try json(["type":"session.update","session":["type":"transcription","audio":["input":input]] as [String:Any]])
    }
    static func continuousSetup(_ options:LiveOptions=LiveOptions(),apps:[String]=[])throws->String {
        try json(["type":"session.start","session":LiveSignal.session(options,apps:apps)])
    }
    static func append(_ audio:Data)->String {
        #"{"type":"input_audio_buffer.append","audio":""# + audio.base64EncodedString() + #""}"#
    }
    static let commit = #"{"type":"input_audio_buffer.commit"}"#
}

// 24 kHz mono PCM16. Keep a short local pre-roll so the first consonant survives.
struct SpeechGate {
    var pause=0.7
    var hasAudio:Bool {voiced}
    private var prefix=Data()
    private var voiced=false
    private var quietSamples=0
    private var baseline=0.09
    private var samples=0
    private var peak=0.0
    private var lastPartial=0.0
    init(pause:Double=0.7) {self.pause=pause}
    mutating func progress(at now:Double) {if voiced {lastPartial=now}}
    mutating func consume(_ pcm:Data,power:Double,now:Double)->[String] {
        guard !pcm.isEmpty else {return []}
        let level=max(0,min(1,power))
        if !voiced {
            prefix.append(pcm)
            if prefix.count>14400 {prefix.removeFirst(prefix.count-14400)}
            guard level > max(0.27,baseline+0.14) else {
                baseline=baseline*0.93+level*0.07
                return []
            }
            voiced=true;quietSamples=0;peak=level;lastPartial=0;samples=prefix.count/2
            let buffered=prefix;prefix=Data()
            return [LiveWire.append(buffered)]
        }
        var frames=[LiveWire.append(pcm)]
        samples+=pcm.count/2
        peak=max(peak*0.995,level)
        if level < max(0.22,baseline+0.09,peak-0.29) {quietSamples+=pcm.count/2}
        else {quietSamples=0}
        if quietSamples>=Int(24000*pause) || samples>24000*90 {
            frames.append(LiveWire.commit)
            self=SpeechGate(pause:pause)
        }
        return frames
    }
}

struct TranscriptOrder {
    private var order=[String]()
    private var partials=[String:String]()
    private var completed=[String:String]()
    var preview:String? {order.first.flatMap{partials[$0]} ?? (order.isEmpty ? partials.values.first : nil)}
    mutating func receive(_ message:[String:Any])throws {
        let type=message["type"] as? String ?? ""
        if type=="error" || type.hasSuffix(".failed") {
            let info=message["error"] as? [String:Any]
            let code=(info?["code"] as? String) ?? "transcription_error"
            throw Problem("GPT 转写失败（"+code.clipped(64)+"）。请检查 OpenAI 的模型权限、额度和网络。")
        }
        guard let id=message["item_id"] as? String,!id.isEmpty else {return}
        switch type {
        case "input_audio_buffer.committed":
            if !order.contains(id) {order.append(id)}
        case "conversation.item.input_audio_transcription.delta":
            if let delta=message["delta"] as? String {partials[id,default:""]+=delta}
        case "conversation.item.input_audio_transcription.completed":
            guard let text=message["transcript"] as? String else {throw Problem("GPT 转写没有返回完整文字。")}
            completed[id]=text.trim
        default:break
        }
    }
    mutating func take()->String? {
        guard let id=order.first,let final=completed.removeValue(forKey:id) else {return nil}
        order.removeFirst();partials[id]=nil
        return final
    }
}

// Windowed-sinc resampling with a persistent fractional phase. Handles changes in
// buffer size and 44.1/48 kHz input without resetting at each microphone tap.
@MainActor final class LiveSocket {
    private var session:URLSession?
    private var socket:URLSessionWebSocketTask?
    private var incoming:Task<Void,Never>?
    private var outgoing:Task<Void,Never>?
    private var deadline:Task<Void,Never>?
    private var output:AsyncStream<String>.Continuation?
    private var ready=false
    var onEvent:([String:Any])->Void={_ in}
    var onError:(String)->Void={_ in}
    func start(_ request:URLRequest,setup:String) {
        close()
        let cfg=URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary=Transport.proxy(Transport.selected)
        cfg.httpCookieStorage=nil;cfg.urlCredentialStorage=nil;cfg.urlCache=nil
        let network=URLSession(configuration:cfg,delegate:NoRedirect(),delegateQueue:nil)
        let ws=network.webSocketTask(with:request)
        session=network;socket=ws
        let (stream,continuation)=AsyncStream<String>.makeStream()
        output=continuation
        ws.resume()
        deadline=Task { [weak self] in
            try? await Task.sleep(for:.seconds(15))
            if !Task.isCancelled,self?.ready==false {self?.fail("GPT 转写连接超时，请检查网络。")}
        }
        incoming=Task { [weak self] in
            do {
                try await ws.send(.string(setup))
                while !Task.isCancelled {
                    let frame=try await ws.receive()
                    let bytes:Data
                    switch frame {
                    case .data(let d):bytes=d
                    case .string(let s):bytes=Data(s.utf8)
                    @unknown default:continue
                    }
                    guard let self,self.socket===ws,let obj=try JSONSerialization.jsonObject(with:bytes) as? [String:Any] else {return}
                    if ["session.updated","session.started"].contains(obj["type"] as? String ?? ""),!self.ready {
                        self.ready=true;self.deadline?.cancel()
                        self.outgoing=Task { [weak self] in
                            do {
                                for await value in stream {
                                    guard !Task.isCancelled else {return}
                                    try await ws.send(.string(value))
                                }
                            } catch {if !Task.isCancelled,self?.socket===ws {self?.fail("GPT 转写上传中断，请点击声波重试。")}}
                        }
                    }
                    self.onEvent(obj)
                }
            } catch {
                guard let self,self.socket===ws,!Task.isCancelled else {return}
                let code=(ws.response as? HTTPURLResponse)?.statusCode ?? (error as NSError).code
                self.fail("GPT 转写连接中断（\(code)）。请检查网络及 OpenAI 连接。")
            }
        }
    }
    func send(_ event:String) {output?.yield(event)}
    private func fail(_ message:String) {close();onError(message)}
    func close() {
        ready=false
        deadline?.cancel();outgoing?.cancel();incoming?.cancel()
        output?.finish();output=nil
        socket?.cancel(with:.goingAway,reason:nil);socket=nil
        session?.invalidateAndCancel();session=nil
    }
}

@MainActor final class LiveSpeech:SpeechInput {
    var suppliesEndpoint:Bool {true}
    private let transport=LiveSocket()
    private let speaker=Voice()
    private let key:String
    private let terms:String
    private var engine:AVAudioEngine?
    private var generation=UUID()
    var duplex=false
    var options=LiveOptions()
    var apps=[String]()
    var verdict:VoiceVerdict?
    var onVideo:((Bool)->Void)?
    var onSaid:((String)->Void)?
    var onCost:((Double,Bool)->Bool)?
    var onDecision:((String,VoiceVerdict)->Void)?
    private let media=LiveMedia()
    private let broadcast=DisplayBroadcast()
    private var usageTimer:Task<Void,Never>?
    private var lastBill:Double?
    private var receivedAt=0.0
    private var delegatedID:String?
    private var sayTimer:Task<Void,Never>?
    private var spoken=""
    private var heldReleased=false
    private var latestEnd=0
    private var endSeen=0
    func signal(_ text:String) {
        guard ready,duplex,options.shareResult,let json=try? LiveWire.json(["type":"session.thinking.append","delegation_id":NSNull(),"content":text.clipped(350)]) else {return}
        if options.video {media.send(json)} else {transport.send(json)}
    }
    private func charge()->Bool {
        guard let lastBill else {return true}
        let now=tick();self.lastBill=now
        return onCost?(now-lastBill,options.video) ?? true
    }
    private func started() {
        if ready {return}
        ready=true
        guard duplex else {return}
        lastBill=tick();receivedAt=tick()
        usageTimer=Task { [weak self] in
            while !Task.isCancelled {
                do {try await Task.sleep(for:.seconds(5))} catch {return}
                guard let self,self.ready else {return}
                if !self.charge() {self.end?("已达到你设定的模型预算。");return}
                if self.options.onSilence>0,tick()-self.receivedAt>Double(self.options.onSilence) {
                    self.end?("长时间没有语音，已断开在线聆听。");return
                }
            }
        }
        guard options.video,!heldReleased else {return}
        onVideo?(true)
        broadcast.start(options:options,media:media){ [weak self] s in self?.end?(s) }
    }
    private var speechEnd:Task<Void,Never>?
    private var phrase=""
    var pause=EndpointPacing.defaultSeconds
    private var gate=SpeechGate()
    private var order=TranscriptOrder()
    private var onLevel:((Double)->Void)?
    private var onText:((String)->Void)?
    private var end:((String?)->Void)?
    private var currentText=""
    private var ready=false
    var speaking:Bool {speaker.speaking}
    init(key:String,terms:String) {self.key=key;self.terms=terms}
    func commitHeld() {
        if let engine {engine.stop();engine.inputNode.removeTap(onBus:0)}
        engine=nil;heldReleased=true
        broadcast.stop();onVideo?(false)
        if duplex {scheduleFinal(0.35)}
        else if gate.hasAudio {transport.send(LiveWire.commit);gate=SpeechGate(pause:pause)}
    }
    func say(_ text:String) {stop();speaker.say(text)}
    func stop() {
        generation=UUID();ready=false;speechEnd?.cancel();phrase=""
        usageTimer?.cancel();usageTimer=nil;_=charge();lastBill=nil
        sayTimer?.cancel();spoken="";delegatedID=nil;verdict=nil
        broadcast.stop();media.close();onVideo?(false);latestEnd=0;endSeen=0;heldReleased=false
        if let engine {engine.stop();engine.inputNode.removeTap(onBus:0)}
        engine=nil;transport.close();speaker.stop()
        gate=SpeechGate();order=TranscriptOrder();currentText=""
        onLevel=nil;onText=nil;end=nil
    }
    func listen(locale:String,onLevel:@escaping(Double)->Void,onText:@escaping(String)->Void,finish:@escaping(String?)->Void) async throws {
        self.onLevel=onLevel;self.onText=onText;end=finish;currentText=""
        if engine != nil {deliver();return}
        gate.pause=pause;heldReleased=false
        let token=generation
        var req=try LiveWire.request(key:key)
        if duplex {req.url=URL(string:"wss://api.openai.com/v1/live/sessions")}
        let setup=try duplex ? LiveWire.continuousSetup(options,apps:apps):LiveWire.setup(locale:locale,terms:terms,delay:options.inputDelay)
        guard await AVCaptureDevice.requestAccess(for:.audio) else {throw Problem("请在系统设置中允许轻指使用麦克风。")}
        guard token==generation else {throw CancellationError()}
        let engine=AVAudioEngine()
        let node=try AudioInput.node(engine),format=node.outputFormat(forBus:0)
        let encoder=try PCMEncoder(format)
        transport.onEvent={ [weak self] obj in
            guard let self,self.generation==token else {return}
            if ["session.started","session.updated"].contains(obj["type"] as? String ?? "") {self.started()}
            if self.duplex {self.liveEvent(obj);return}
            do {
                try self.order.receive(obj)
                if obj["type"] as? String=="conversation.item.input_audio_transcription.delta" {self.gate.progress(at:tick())}
                self.deliver()
            } catch {self.end?(error.localizedDescription)}
        }
        transport.onError={ [weak self] message in
            guard let self,self.generation==token else {return}
            self.end?(message)
        }
        node.installTap(onBus:0,bufferSize:2048,format:format){[weak self] buffer,_ in
            guard let floats=buffer.floatChannelData?[0],let pcm=encoder.encode(buffer) else {return}
            let level=Meter.amplitude(floats,Int(buffer.frameLength))
            Task { @MainActor [weak self] in
                guard let self,self.generation==token else {return}
                if self.ready {self.onLevel?(level)}
                if self.duplex {
                    guard !self.heldReleased else {return}
                    if self.options.video {self.media.pushAudio(pcm)}
                    else if let packet=try? LiveWire.json(["type":"session.input_audio.append","audio":pcm.base64EncodedString()]) {self.transport.send(packet)}
                } else {
                    for event in self.gate.consume(pcm,power:level,now:tick()) {self.transport.send(event)}
                }
            }
        }
        self.engine=engine
        engine.prepare();try engine.start()
        if duplex && options.video {
            let cfg=options,names=apps,accessKey=key
            media.onEvent=transport.onEvent;media.onError=transport.onError
            media.start{ sdp in try await LiveSignal.negotiate(sdp,key:accessKey,options:cfg,apps:names) }
        } else {transport.start(req,setup:setup)}
    }
    private func scheduleFinal(_ seconds:Double) {
        speechEnd?.cancel()
        let token=generation
        speechEnd=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(seconds))} catch {return}
            guard let self,token==self.generation,!self.phrase.trim.isEmpty else {return}
            let complete=self.end
            self.end=nil;self.phrase="";self.endSeen=self.latestEnd
            self.delegatedID=nil;complete?(nil);self.verdict=nil
        }
    }
    func liveEvent(_ event:[String:Any]) {
        typealias Object=[String:Any]
        switch event["type"] as? String {
        case "session.input_transcript.delta":
            if let stamp=event["end_ms"] as? Int,stamp>0 {
                guard stamp>=latestEnd,stamp>endSeen else {return}
                latestEnd=stamp
            }
            guard let fragment=event["delta"] as? String,!fragment.isEmpty else {return}
            receivedAt=tick();phrase+=fragment;verdict=nil;onText?(phrase)
            scheduleFinal(SpeechBoundary.isStop(phrase) ? 0.18:heldReleased ? 0.35:pause)
        case "decision.event":
            guard !phrase.isEmpty else {return}
            if let id=event["delegation_id"] as? String {
                guard id==delegatedID,let think=VoiceVerdict.delegated(event) else {return}
                delegatedID=nil
                if verdict==nil {verdict=VoiceVerdict(addressed:1,actionable:1,think:think)}
                else {verdict?.think=think}
            } else if let value=VoiceVerdict.decision(event) {
                if let t=event["end_ms"] as? Int,t<latestEnd {return}
                verdict=value
            }
            if let verdict {onDecision?(phrase,verdict)}
        case "session.output_transcript.delta":
            guard options.video,options.showSpeech,let delta=event["delta"] as? String else {return}
            spoken=(spoken+delta).clipped(500);sayTimer?.cancel()
            sayTimer=Task { [weak self] in
                do {try await Task.sleep(for:.milliseconds(430))}catch{return}
                guard let self,!self.spoken.trim.isEmpty else {return}
                self.onSaid?(self.spoken);self.spoken=""
            }
        case "session.delegation.created":
            guard let d=event["delegation"] as? Object,let id=d["id"] as? String else {return}
            if options.video {delegatedID=id;return}
            if let ack=try? LiveWire.json(["type":"session.thinking.append","delegation_id":id,"content":"Client is handling this turn."]) {transport.send(ack)}
        case "error","session.closed":end?("GPT Live 连接已结束，请检查模型权限或选择本机语音。")
        default:break
        }
    }
    private func deliver() {
        guard let finish=end else {return}
        while let text=order.take() {
            if text.isEmpty {currentText="";onText?("");continue}
            onText?(text)
            end=nil
            finish(nil)
            return
        }
        if let partial=order.preview,!partial.isEmpty,partial != currentText {
            currentText=partial
            onText?(partial)
        }
    }
}
