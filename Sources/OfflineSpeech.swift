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

// The decoder pool serializes the streaming C API across microphone sessions.
final class LocalDecoder {
    struct Transcript {let text:String;let final:Bool}
    private let recognizer:OpaquePointer
    private var stream:OpaquePointer
    private var partial=""
    private var buttonTailFrames=0
    init(_ folder:URL)throws {
        guard SpeechPack.complete(folder) else {throw Problem("找不到离线语音包，请检查轻指安装目录。")}
        let names=SpeechPack.files.map{folder.appendingPathComponent($0).path}+["cpu","greedy_search"]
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
        config.decoding_method=UnsafePointer(strings[5])
        config.enable_endpoint=1
        config.rule1_min_trailing_silence=1.5
        config.rule2_min_trailing_silence=0.40
        config.rule3_min_utterance_length=18
        guard let decoder=SherpaOnnxCreateOnlineRecognizer(&config) else {throw Problem("本地识别引擎初始化失败。")}
        guard let input=SherpaOnnxCreateOnlineStream(decoder) else {
            SherpaOnnxDestroyOnlineRecognizer(decoder)
            throw Problem("无法建立本地语音流。")
        }
        recognizer=decoder;stream=input
    }
    deinit {
        SherpaOnnxDestroyOnlineStream(stream)
        SherpaOnnxDestroyOnlineRecognizer(recognizer)
    }
    func newSession() throws {
        guard let fresh=SherpaOnnxCreateOnlineStream(recognizer) else {throw Problem("无法建立本地语音流。")}
        SherpaOnnxDestroyOnlineStream(stream)
        stream=fresh;partial="";buttonTailFrames=0
    }
    func push(_ pcm:Data)->[Transcript] {
        let samples=pcm.withUnsafeBytes{$0.bindMemory(to:Int16.self).map{Float($0)/32768}}
        SherpaOnnxOnlineStreamAcceptWaveform(stream,16000,samples,Int32(samples.count))
        var updates=[Transcript]()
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
            if SherpaOnnxOnlineStreamIsEndpoint(recognizer,stream) != 0 {
                // A brief endpoint can split 按钮 between syllables. Keep decoding only
                // these incomplete icon commands, without delaying a complete 加号.
                if buttonTailFrames<4,partial.hasSuffix("号按"),let (_,target)=Local.namedControl(partial),
                   ControlSymbol(TargetHint(target).label) != nil {
                    buttonTailFrames+=1
                    continue
                }
                buttonTailFrames=0
                if !partial.isEmpty {updates.append(Transcript(text:partial,final:true))}
                SherpaOnnxOnlineStreamReset(recognizer,stream)
                partial=""
            }
        }
        return updates
    }
}

// Reuse the large acoustic model. Streams belong to one microphone generation only.
actor DecoderPool {
    static let shared=DecoderPool()
    private var decoder:LocalDecoder?
    private var owner:UUID?
    func begin(_ token:UUID,at path:URL)throws {
        try Task.checkCancellation()
        if let decoder {try decoder.newSession()} else {decoder=try LocalDecoder(path)}
        try Task.checkCancellation()
        owner=token
    }
    func push(_ data:Data,token:UUID)->[LocalDecoder.Transcript] {
        guard owner==token,!Task.isCancelled else {return []}
        return decoder?.push(data) ?? []
    }
}

@MainActor final class OfflineSpeech:SpeechInput {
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
        let audio=AVAudioEngine(),node=audio.inputNode,format=node.outputFormat(forBus:0)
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
        worker=Task.detached(priority:.userInitiated){[weak self] in
            do {
                try await DecoderPool.shared.begin(token,at:folder)
                for await data in chunks {
                    if Task.isCancelled {return}
                    let updates=await DecoderPool.shared.push(data,token:token)
                    if !updates.isEmpty {await self?.receive(updates,token:token)}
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
