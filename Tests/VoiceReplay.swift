import AVFoundation

enum Replay {
    // Real streaming engine, synthetic audio only. No microphone, UI, or networking.
    @MainActor static func run(_ paths:[String]) async throws {
        var recognized=[String]()
        guard let location=SpeechPack.location else {throw Problem("Missing local model")}
        let seconds=ProcessInfo.processInfo.environment["LIGHTDIVE_REPLAY_PAUSE"].flatMap(Double.init) ?? EndpointPacing.defaultSeconds
        let start=tick()
        let corrections=ProcessInfo.processInfo.environment["LIGHTDIVE_REPLAY_APPLICATION"].map {
            [AppAlias(heard:"",name:$0,bundle:"fixture.app")]
        } ?? []
        let contacts=ProcessInfo.processInfo.environment["LIGHTDIVE_REPLAY_CONTACT"].flatMap(ContactVocabulary.spokenName).map{[$0]} ?? []
        let vocabulary=SpeechWords.make(personal:[],aliases:corrections,installed:Desktop.installedNames,contacts:contacts)
        let decoder=try LocalDecoder(location,words:vocabulary)
        try expect(decoder.enhanced,"native hotwords enabled")
        print("Offline decoder ready in \(millis(start)) ms")
        for path in paths {
            try decoder.newSession(words:vocabulary)
            let f=try AVAudioFile(forReading:URL(fileURLWithPath:path))
            let buf=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length))!
            try f.read(into:buf)
            let encoder=try PCMEncoder(buf.format,rate:16000)
            guard var pcm=encoder.encode(buf) else {throw Problem("No samples")}
            let duration=pcm.count/32
            pcm.append(Data(count:128000))
            let began=tick()
            var finals=[String]()
            for offset in stride(from:0,to:pcm.count,by:1280) {
                let piece=pcm.subdata(in:offset..<min(offset+1280,pcm.count))
                for update in decoder.push(piece,seconds:seconds) where update.final {
                    print("\(URL(fileURLWithPath:path).lastPathComponent) · \(update.text) · audio=\(duration) ms endpoint=\((offset+piece.count)/32) ms cpu+wall=\(millis(began)) ms")
                    finals.append(update.text)
                }
            }
            try expect(!finals.isEmpty,"no final transcript")
            recognized.append(contentsOf:finals)
        }
        #if !TRANSPORT_FIXTURES
        if paths.count==4,URL(fileURLWithPath:paths[0]).lastPathComponent=="symbol1.wav" {
            try expect(recognized.count==4,"expected four intact symbol commands")
            let sample=ProcessInfo.processInfo.environment["LIGHTCUE_ICON_SAMPLE"]
            try await symbolChecks(sample,spoken:recognized)
            if let sample,ProcessInfo.processInfo.environment["LIGHTCUE_ICON_PRACTICE"]=="1" {
                try await SymbolPractice.run(sample,recognized[0])
            }
        }
        if paths.count==7 {try await intentChecks(Array(recognized.prefix(6)))}
        if paths.count==6 {
            try expect(recognized.count==6 && SpokenChoice.index(recognized[5])==1,"recognize spoken choice")
            try await transitions(recognized[5])
        }
        #endif
        if paths.count==5 || paths.count==6 {
            try expect(recognized.count==paths.count,"expected five commands")
            try await chatReplay("",phrases:Array(recognized.prefix(3)))
            try await chatReplay("",phrases:[recognized[3]])
            try expect(Local.match(recognized[4],scene:nil)?.dy==550,"spoken scroll")
        }
    }
}

#if LOCAL_TESTS
extension Replay {
    /// Inject synthetic PCM at microphone cadence. A private preference suite
    /// and a fake device keep this test away from real apps and cloud accounts.
    @MainActor static func speed(focus:String,file:String,marks:String) async throws {
        let ends=try JSONDecoder().decode([Double].self,from:Data(contentsOf:URL(fileURLWithPath:marks)))
        let folder=URL(fileURLWithPath:focus)
        try expect(!ends.isEmpty && VoiceFocus(folder:folder) != nil,"fixture marks and speaker models")
        let audio=try AVAudioFile(forReading:URL(fileURLWithPath:file))
        let buf=AVAudioPCMBuffer(pcmFormat:audio.processingFormat,frameCapacity:AVAudioFrameCount(audio.length))!
        try audio.read(into:buf)
        let encoder=try PCMEncoder(buf.format,rate:16000)
        guard var pcm=encoder.encode(buf) else {throw Problem("No samples")}
        pcm.append(Data(count:80000))
        let name="lightdive.replay."+UUID().uuidString
        let prefs=UserDefaults(suiteName:name)!
        defer {prefs.removePersistentDomain(forName:name)}
        let d=FakeDevice(),v=OfflineSpeech()
        let p=Pilot(device:d,prefs:prefs,voice:v)
        defer {p.dismiss()}
        p.online.enabled=true
        p.online.behavior.intent=true
        d.options=[LocalOption(label:"加号",x:256,y:320)]
        let (chunks,writer)=AsyncStream<Data>.makeStream()
        var start=0.0,finals=0
        func report(_ label:String) {
            let time=(tick()-start)*1000
            let n=ends.lastIndex(where:{$0<=time}) ?? -1
            print(label,"index",n,"atMs",Int(time),"sinceEndMs",Int(time-(n<0 ? 0:ends[n])))
        }
        v.replay=(chunks,folder,{text in finals+=1;report("final "+text)})
        d.onAction={action in report("action "+action.action.rawValue)}
        p.startListening()
        let begin=tick()
        while !v.decoderReady,tick()-begin<60 {try await Task.sleep(for:.milliseconds(10))}
        try expect(v.decoderReady,"replay stream ready")
        start=tick()
        for offset in stride(from:0,to:pcm.count,by:1280) {
            let end=min(offset+1280,pcm.count)
            let data=pcm.subdata(in:offset..<end)
            let samples=data.withUnsafeBytes{$0.bindMemory(to:Int16.self).map{Float($0)/32768}}
            let gap=start+Double(end)/32000-tick()
            if gap>0 {try await Task.sleep(for:.seconds(gap))}
            v.sample(Meter.amplitude(samples,samples.count),at:tick())
            writer.yield(data)
        }
        writer.finish()
        await v.drainReplay()
        try await Task.sleep(for:.milliseconds(500))
        print("Finals",finals,"actions",d.events.count,"credential reads",d.secretReads)
        try expect(finals==ends.count && d.secretReads==0,"one final per utterance, no credentials")
    }
}
#endif
