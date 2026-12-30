import Foundation

/// Signal that the local recognizer found speech without copying any text.
final class SpeechEvidence: @unchecked Sendable {
    private let lock=NSLock()
    private var value=false
    func heard(){lock.withLock{value=true}}
    func take()->Bool {lock.withLock{defer {value=false};return value}}
}

/// One listening session, one anonymous reference. Nothing is written to disk.
/// Keep decoding the original stream while the reference is being built.
final class VoiceFocus {
    static let setting="lightdive.focusSpeaker"
    static let files=["voxlock_enroll.onnx","voxlock_chunk_int8_full.onnx",SpeakerMatch.file]
    static var location:URL? {
        guard let folder=Bundle.main.resourceURL?.appendingPathComponent("VoxLock"),
              files.allSatisfy({FileManager.default.isReadableFile(atPath:folder.appendingPathComponent($0).path)}) else {return nil}
        return folder
    }

    // A 10 ms noise estimate prevents long pauses from taking up the reference.
    // Enrollment needs both voiced audio and evidence that X-ASR heard speech.
    struct Reference {
        private var samples=[Float]()
        private var frame=[Float]()
        private var floor:Float=0.001
        private var silent=0
        private var speech=false
        static let count=48000
        mutating func append(_ input:[Float],recognized:Bool)->[Float]? {
            // A late transcript from before this reference must not qualify silence.
            if recognized && !samples.isEmpty {speech=true}
            for x in input {
                frame.append(x)
                if frame.count<160 {continue}
                let rms=sqrt(frame.reduce(Float(0)){$0+$1*$1}/160)
                if rms>max(0.004,floor*3.2) {
                    samples.append(contentsOf:frame)
                    silent=0
                } else {
                    floor+=0.035*(rms-floor)
                    silent+=1
                    if silent >= (speech ? 1200:300) {samples.removeAll(keepingCapacity:true);speech=false}
                }
                frame.removeAll(keepingCapacity:true)
                if samples.count>=Self.count {
                    if speech {return Array(samples.suffix(Self.count))}
                    samples.removeFirst(8000)
                }
            }
            return nil
        }
    }

    private let handle:OpaquePointer
    private let match:SpeakerMatch?
    private var reference=Reference()
    private(set) var active=false
    private var pending=[Float]()
    private var original=[Float]()
    private var silence=0
    private var block=2560
    private var finished=false

    init?(folder:URL) {
        var config=SherpaOnnxOnlineSpeechDenoiserConfig()
        config.model.num_threads=2
        let model=folder.appendingPathComponent(Self.files[0]).path.withCString { enroll in
            folder.appendingPathComponent(Self.files[1]).path.withCString { chunk in
                "cpu".withCString { provider in
                    config.model.provider=provider
                    config.model.voxlock.enroll_model=enroll
                    config.model.voxlock.chunk_model=chunk
                    return SherpaOnnxCreateOnlineSpeechDenoiser(&config)
                }
            }
        }
        guard let model else {return nil}
        handle=model
        match=SpeakerMatch(folder:folder)
    }
    deinit {SherpaOnnxDestroyOnlineSpeechDenoiser(handle)}

    // Run on a single, non-main worker. Never call ONNX from the audio tap.
    func accept(_ pcm:Data,recognized:Bool)->Data {
        guard !finished else {return Data()}
        let input=pcm.withUnsafeBytes{$0.bindMemory(to:Int16.self).map{Float($0)/32768}}
        if !active {
            if let voice=reference.append(input,recognized:recognized) {
                reference=Reference()
                match?.learn(voice)
                active=SherpaOnnxOnlineSpeechDenoiserSetVoiceSample(handle,voice,Int32(voice.count),16000)==0
            }
            return pcm
        }
        pending.append(contentsOf:input)
        // Flush a quiet tail promptly even when sustained speech uses large blocks.
        let ending=input.allSatisfy{abs($0)<0.008}
        guard pending.count>=block || (ending && pending.count>=1536) else {return Data()}
        let count=pending.count/128*128
        let batch=Array(pending.prefix(count))
        pending.removeFirst(count)
        original.append(contentsOf:batch)
        let quiet=batch.allSatisfy{abs($0)<0.002}
        silence=quiet ? min(32000,silence+count):0
        if silence>=16000 {return submit([Float](repeating:0,count:count))}
        let start=tick()
        let output=Self.copy(SherpaOnnxOnlineSpeechDenoiserRun(handle,batch,Int32(count),16000))
        // Larger blocks reduce inference overhead on older Intel processors.
        let ratio=(tick()-start)*16000/Double(count)
        if !ending && ratio>0.80 {block=min(8192,block+1024)}
        else if !ending && ratio<0.55 {block=max(2048,block-512)}
        return submit(output)
    }
    func flush()->Data {
        guard !finished else {return Data()}
        finished=true
        guard active else {return Data()}
        var out=[Float]()
        original.append(contentsOf:pending)
        if !pending.isEmpty {out=Self.copy(SherpaOnnxOnlineSpeechDenoiserRun(handle,pending,Int32(pending.count),16000))}
        out.append(contentsOf:Self.copy(SherpaOnnxOnlineSpeechDenoiserFlush(handle)))
        return submit(out,last:true)
    }
    private static func copy(_ audio:UnsafePointer<SherpaOnnxDenoisedAudio>?)->[Float] {
        guard let audio else {return []}
        defer {SherpaOnnxDestroyDenoisedAudio(audio)}
        guard let samples=audio.pointee.samples,audio.pointee.n>0 else {return []}
        return Array(UnsafeBufferPointer(start:samples,count:Int(audio.pointee.n)))
    }
    private func submit(_ input:[Float],last:Bool=false)->Data {
        // The separator can return fewer frames than it consumes. Compare an
        // aligned, unprocessed onset before competing speech distorts it.
        let count=min(original.count,input.count)
        let raw=Array(original.prefix(count))
        original.removeFirst(count)
        let values=(match?.process(input,raw:raw,last:last) ?? input).map{ sample in
            Int16((max(-1,min(1,sample.isFinite ? sample:0))*32767).rounded())
        }
        return values.withUnsafeBytes{Data($0)}
    }
}


// Compare the beginning of each new speech segment to this session's voice.
// An uncertain short word stays with the separator. This isn't authentication.
private final class SpeakerMatch {
    static let file="3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx"
    private let model:OpaquePointer
    private var target=[Float]()
    private var cutoff:Float=0.30
    private var pending=[Float]()
    private var onset=[Float]()
    private var gap=0
    private var accepting:Bool?=true
    init?(folder:URL) {
        var c=SherpaOnnxSpeakerEmbeddingExtractorConfig()
        c.num_threads=2
        let m=folder.appendingPathComponent(Self.file).path.withCString { path in
            "cpu".withCString { provider in
                c.model=path;c.provider=provider
                return SherpaOnnxCreateSpeakerEmbeddingExtractor(&c)
            }
        }
        guard let m else {return nil}
        model=m
    }
    deinit {SherpaOnnxDestroySpeakerEmbeddingExtractor(model)}
    private func features(_ audio:[Float])->[Float]? {
        guard let stream=SherpaOnnxSpeakerEmbeddingExtractorCreateStream(model) else {return nil}
        defer {SherpaOnnxDestroyOnlineStream(stream)}
        SherpaOnnxOnlineStreamAcceptWaveform(stream,16000,audio,Int32(audio.count))
        SherpaOnnxOnlineStreamInputFinished(stream)
        guard SherpaOnnxSpeakerEmbeddingExtractorIsReady(model,stream) != 0,
              let embedding=SherpaOnnxSpeakerEmbeddingExtractorComputeEmbedding(model,stream) else {return nil}
        defer {SherpaOnnxSpeakerEmbeddingExtractorDestroyEmbedding(embedding)}
        let v=Array(UnsafeBufferPointer(start:embedding,count:Int(SherpaOnnxSpeakerEmbeddingExtractorDim(model))))
        let norm=sqrt(v.reduce(Float(0)){$0+$1*$1})
        guard norm.isFinite,norm>0 else {return nil}
        return v.map{$0/norm}
    }
    private func similarity(_ a:[Float],_ b:[Float])->Float {
        zip(a,b).reduce(Float(0)){$0+$1.0*$1.1}
    }
    func learn(_ voice:[Float]) {
        guard let v=features(voice) else {return}
        target=v
        if let a=features(Array(voice.prefix(24000))),let b=features(Array(voice.suffix(24000))) {
            // Less consistent references need a wider margin for natural variation.
            cutoff=max(0.25,min(0.64,similarity(a,b)*0.84))
        }
    }
    private func decide()->Bool {
        let n=pending.count-gap
        guard n>=11200,let v=features(Array(pending.prefix(n))) else {return true}
        let score=similarity(target,v)
        return score >= cutoff*min(1,Float(n)/24000)
    }
    func process(_ pcm:[Float],raw:[Float],last:Bool)->[Float] {
        guard !target.isEmpty else {return pcm}
        var output=[Float]()
        func drain(_ keep:Bool) {
            if keep {output.append(contentsOf:pending)}
            else {output.append(contentsOf:repeatElement(Float(0),count:pending.count))}
            pending.removeAll(keepingCapacity:true)
            onset.removeAll(keepingCapacity:true)
        }
        for offset in stride(from:0,to:pcm.count,by:160) {
            let slice=pcm[offset..<min(offset+160,pcm.count)]
            let quiet=slice.reduce(Float(0)){$0+$1*$1}<Float(slice.count)*0.000009
            gap=quiet ? min(16000,gap+slice.count):0
            if let accepting {
                if accepting {output.append(contentsOf:slice)}
                else {output.append(contentsOf:repeatElement(Float(0),count:slice.count))}
            } else if pending.isEmpty && quiet {
                output.append(contentsOf:slice)
            } else {
                pending.append(contentsOf:slice)
                if slice.endIndex<=raw.count {onset.append(contentsOf:raw[slice.indices])}
                if onset.count>=14400, onset.count-slice.count<14400, gap<1600,
                   let v=features(onset),similarity(target,v)>=max(0.50,cutoff+0.04) {
                    drain(true)
                    accepting=true
                } else if pending.count>=25600 || gap>=4800 {
                    let keep=decide()
                    drain(keep)
                    accepting=keep
                }
            }
            if gap>=4800 {accepting=nil}
        }
        if last && !pending.isEmpty {drain(decide())}
        return output
    }
}
