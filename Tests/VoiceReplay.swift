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
