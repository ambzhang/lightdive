import AVFoundation
import Foundation


enum SpeechPack {
    static let option="local.sherpa.x-asr"
    static let model="sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05"
    static let files=["encoder.int8.onnx","decoder.onnx","joiner.int8.onnx","tokens.txt"]
    static let root=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/LightCue/Speech")
    static var location:URL? {
        let shared=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/open-skydive")
        if let builtIn=Bundle.main.resourceURL?.appendingPathComponent("X-ASR"),complete(builtIn) {return builtIn}
        #if LOCAL_TESTS || TRANSPORT_FIXTURES
        if let folder=ProcessInfo.processInfo.environment["LIGHTCUE_SPEECH_DIR"] {
            let url=URL(fileURLWithPath:folder)
            if complete(url) {return url}
        }
        #endif
        return [root,shared].map{$0.appendingPathComponent(model)}.first(where:complete)
    }
    static func complete(_ folder:URL)->Bool {
        files.allSatisfy {
            let info=try? folder.appendingPathComponent($0).resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            return info?.isRegularFile == true && (info?.fileSize ?? 0)>0
        }
    }
}

/// Count quiet input in 10 ms windows at 16 kHz. This is only evidence of
/// elapsed silence. It cannot commit an utterance without a decoder endpoint.
struct QuietTail {
    private var energy:Float=0
    private var count=0,quiet=0
    private var heard=false
    var seconds:Double {heard ? Double(quiet)/100:0}
    mutating func accept(_ samples:[Float]) {
        for sample in samples {
            energy+=sample*sample
            count+=1
            if count==160 {
                // -50 dBFS. If the room is louder, normal decoder pacing applies.
                if energy < 0.0016 {quiet=min(400,quiet+1)}
                else {heard=true;quiet=0}
                energy=0;count=0
            }
        }
    }
}

/// X-ASR reports one endpoint observation per 160 ms acoustic chunk.
/// Let the decoder keep the same stream across a short hesitation. Timings
/// depend on audio progression, not CPU speed or UI scheduling.
struct EndpointPacing {
    private var frames=0
    private var lastText=""
    static let defaultSeconds=1.5
    static let range=0.6...3.0
    static func extraFrames(_ text:String,seconds:Double)->Int {
        if text.isEmpty || SpeechBoundary.isStop(text) {return 0}
        let duration=range.contains(seconds) ? seconds:defaultSeconds
        // The first syllable can briefly look final while the next one is
        // being decoded. At the shortest setting, allow two more chunks.
        let minimum=SpeechBoundary.key(text).count==1 ? 3:0
        return max(minimum,Int(((duration-0.4)/0.16).rounded()))
    }
    mutating func finish(_ text:String,endpoint:Bool,seconds:Double,quiet:Double=0)->Bool {
        if !endpoint {frames=0;lastText="";return false}
        if text != lastText {lastText=text;frames=0}
        // The transducer has lookahead. Avoid counting the same quiet audio
        // again once a stable, multi-character transcript has reached an endpoint.
        let elapsed=frames>0 && Self.range.contains(seconds) && quiet>=seconds && SpeechBoundary.key(text).count>1
        if !elapsed && frames<Self.extraFrames(text,seconds:seconds) {frames+=1;return false}
        frames=0
        return true
    }
}

// The decoder pool serializes the streaming C API across microphone sessions.
final class LocalDecoder {
    struct Transcript {let text:String;let final:Bool}
    private let recognizer:OpaquePointer
    private var stream:OpaquePointer
    private var partial=""
    private var pacing=EndpointPacing()
    private var tail=QuietTail()
    private let table:HotwordTable?
    private let beam:Bool
    private var words:SpeechWords
    private(set) var enhanced=false
    private var queued:SpeechWords?
    private static func makeStream(_ decoder:OpaquePointer,_ graph:String)->(OpaquePointer,Bool)? {
        if !graph.isEmpty,let stream=graph.withCString({SherpaOnnxCreateOnlineStreamWithHotwords(decoder,$0)}) {
            return (stream,true)
        }
        guard let stream=SherpaOnnxCreateOnlineStream(decoder) else {return nil}
        return (stream,false)
    }
    init(_ folder:URL,words:SpeechWords=SpeechWords(),useBeam:Bool=true)throws {
        guard SpeechPack.complete(folder) else {throw Problem("找不到离线语音包，请检查轻指安装目录。")}
        let tokens=try? HotwordTable(folder:folder)
        self.table=tokens
        self.words=words
        let names=SpeechPack.files.map{folder.appendingPathComponent($0).path}+["cpu","modified_beam_search","cjkchar","greedy_search"]
        let strings=names.map{strdup($0)}
        defer {strings.forEach{free($0)}}
        var config=SherpaOnnxOnlineRecognizerConfig()
        config.feat_config.sample_rate=16000
        config.feat_config.feature_dim=80
        config.model_config.transducer.encoder=UnsafePointer(strings[0])
        config.model_config.transducer.decoder=UnsafePointer(strings[1])
        config.model_config.transducer.joiner=UnsafePointer(strings[2])
        config.model_config.tokens=UnsafePointer(strings[3])
        config.model_config.provider=UnsafePointer(strings[4])
        config.model_config.num_threads=2
        config.decoding_method=UnsafePointer(strings[useBeam ? 5:7])
        config.model_config.modeling_unit=UnsafePointer(strings[6])
        config.max_active_paths=5
        config.hotwords_score=1.5
        config.enable_endpoint=1
        config.rule1_min_trailing_silence=1.5
        config.rule2_min_trailing_silence=0.40
        config.rule3_min_utterance_length=18
        var created=SherpaOnnxCreateOnlineRecognizer(&config)
        beam=useBeam && created != nil
        if created==nil && useBeam {
            config.decoding_method=UnsafePointer(strings[7])
            created=SherpaOnnxCreateOnlineRecognizer(&config)
        }
        guard let decoder=created else {throw Problem("本地识别引擎初始化失败。")}
        let graph=beam ? tokens?.graph(words) ?? "":""
        guard let (input,active)=Self.makeStream(decoder,graph) else {
            SherpaOnnxDestroyOnlineRecognizer(decoder)
            throw Problem("无法建立本地语音流。")
        }
        recognizer=decoder;stream=input;enhanced=active
    }
    deinit {
        SherpaOnnxDestroyOnlineStream(stream)
        SherpaOnnxDestroyOnlineRecognizer(recognizer)
    }
    func newSession(words next:SpeechWords) throws {
        let graph=beam ? table?.graph(next) ?? "":""
        guard let (fresh,active)=Self.makeStream(recognizer,graph) else {throw Problem("无法建立本地语音流。")}
        SherpaOnnxDestroyOnlineStream(stream)
        stream=fresh;partial="";pacing=EndpointPacing();tail=QuietTail();enhanced=active;words=next;queued=nil
    }
    func update(_ next:SpeechWords) {
        guard next != words else {queued=nil;return}
        // The stream may contain undecoded speech before the first text appears.
        // Switch only at an endpoint, including a silent one between commands.
        queued=next
    }
    func push(_ pcm:Data,seconds:Double=EndpointPacing.defaultSeconds)->[Transcript] {
        let samples=pcm.withUnsafeBytes{$0.bindMemory(to:Int16.self).map{Float($0)/32768}}
        tail.accept(samples)
        // Long offline batches could contain another utterance beyond the
        // current decoded frame. Only use measured silence for live-sized chunks.
        let quiet=samples.count<=3200 ? tail.seconds:0
        SherpaOnnxOnlineStreamAcceptWaveform(stream,16000,samples,Int32(samples.count))
        var updates=[Transcript]()
        var ended=false
        while SherpaOnnxIsOnlineStreamReady(recognizer,stream) != 0 {
            SherpaOnnxDecodeOnlineStream(recognizer,stream)
            if let result=SherpaOnnxGetOnlineStreamResult(recognizer,stream) {
                defer {SherpaOnnxDestroyOnlineRecognizerResult(result)}
                if let text=result.pointee.text {
                    let next=String(cString:text).trim
                    if !next.isEmpty && next != partial {
                        partial=next;updates.append(Transcript(text:next,final:false))
                    }
                }
            }
            if pacing.finish(partial,endpoint:SherpaOnnxOnlineStreamIsEndpoint(recognizer,stream) != 0,seconds:seconds,quiet:quiet) {
                if !partial.isEmpty {updates.append(Transcript(text:partial,final:true))}
                SherpaOnnxOnlineStreamReset(recognizer,stream)
                partial="";tail=QuietTail();ended=true
            }
        }
        if ended,let next=queued,partial.isEmpty {try? newSession(words:next)}
        return updates
    }
}

// Reuse the large acoustic model. Streams belong to one microphone generation only.
actor DecoderPool {
    static let shared=DecoderPool()
    private var decoder:LocalDecoder?
    private var owner:UUID?
    func begin(_ token:UUID,at path:URL,words:SpeechWords)throws {
        try Task.checkCancellation()
        if let decoder {try decoder.newSession(words:words)} else {decoder=try LocalDecoder(path,words:words)}
        try Task.checkCancellation()
        owner=token
    }
    func push(_ data:Data,token:UUID,words:SpeechWords,seconds:Double)->[LocalDecoder.Transcript] {
        guard owner==token,!Task.isCancelled else {return []}
        decoder?.update(words)
        return decoder?.push(data,seconds:seconds) ?? []
    }
}

@MainActor final class OfflineSpeech:SpeechInput {
    let suppliesEndpoint=true
    let vocabulary=SpeechWordSource()
    private let speaker=Voice()
    private var engine:AVAudioEngine?
    private var worker:Task<Void,Never>?
    private var generation=UUID()
    private var level:((Double)->Void)?
    private var text:((String)->Void)?
    private var end:((String?)->Void)?
    private var backlog=[LocalDecoder.Transcript]()
    var speaking:Bool {speaker.speaking}
    func say(_ words:String){stop();speaker.say(words)}
    func stop() {
        generation=UUID()
        if let engine {engine.stop();engine.inputNode.removeTap(onBus:0)}
        worker?.cancel();worker=nil;engine=nil
        level=nil;text=nil;end=nil;backlog.removeAll();speaker.stop()
    }
    private func deliver(_ updates:[LocalDecoder.Transcript]) {
        backlog.append(contentsOf:updates)
        while let finish=end,!backlog.isEmpty {
            let update=backlog.removeFirst()
            text?(update.text)
            if update.final {end=nil;finish(nil);return}
        }
    }
    func listen(locale:String,onLevel:@escaping(Double)->Void,onText:@escaping(String)->Void,finish:@escaping(String?)->Void) async throws {
        level=onLevel;text=onText;end=finish
        if engine != nil {deliver([]);return}
        guard let folder=SpeechPack.location else {throw Problem("找不到离线语音包，请检查轻指安装目录。")}
        let token=generation
        guard await AVCaptureDevice.requestAccess(for:.audio) else {throw Problem("请允许轻指使用麦克风。")}
        guard token==generation else {throw CancellationError()}
        let audio=AVAudioEngine(),node=try AudioInput.node(audio),format=node.outputFormat(forBus:0)
        let encoder=try PCMEncoder(format,rate:16000)
        let (chunks,writer)=AsyncStream<Data>.makeStream()
        node.installTap(onBus:0,bufferSize:2048,format:format){[weak self] buffer,_ in
            guard let floats=buffer.floatChannelData?[0],let pcm=encoder.encode(buffer) else {return}
            let value=Meter.amplitude(floats,Int(buffer.frameLength))
            writer.yield(pcm)
            Task { @MainActor [weak self] in if self?.generation==token {self?.level?(value)} }
        }
        engine=audio
        audio.prepare();try audio.start()
        let source=vocabulary
        let focusPath=(UserDefaults.standard.object(forKey:VoiceFocus.setting) as? Bool) == false ? nil:VoiceFocus.location
        worker=Task.detached(priority:.userInitiated){[weak self] in
            // Filtering and decoding run in parallel, each with one serial consumer.
            // The separator only exists for this engine, never across stop/start.
            let evidence=SpeechEvidence()
            let (filtered,sink)=AsyncStream<Data>.makeStream()
            let preprocessing=Task.detached(priority:.userInitiated) {
                defer {sink.finish()}
                let focus=focusPath.flatMap{VoiceFocus(folder:$0)}
                for await pcm in chunks {
                    if Task.isCancelled {return}
                    let data=focus?.accept(pcm,recognized:evidence.take()) ?? pcm
                    if data.isEmpty {continue}
                    // Keep each call small enough for QuietTail's endpoint clock.
                    if data.count<=6400 {sink.yield(data);continue}
                    for offset in stride(from:0,to:data.count,by:3200) {
                        sink.yield(data.subdata(in:offset..<min(data.count,offset+3200)))
                    }
                }
            }
            defer {preprocessing.cancel()}
            do {
                try await DecoderPool.shared.begin(token,at:folder,words:source.get())
                for await data in filtered {
                    if Task.isCancelled {return}
                    let updates=await DecoderPool.shared.push(data,token:token,words:source.get(),seconds:source.pause)
                    if !updates.isEmpty {
                        evidence.heard()
                        await self?.receive(updates,token:token)
                    }
                }
            } catch {await self?.fail(error.localizedDescription,token:token)}
        }
    }
    private func receive(_ updates:[LocalDecoder.Transcript],token:UUID) {
        if generation==token {deliver(updates)}
    }
    private func fail(_ message:String,token:UUID) {
        if generation==token {end?(message)}
    }
}
