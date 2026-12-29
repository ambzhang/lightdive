import AppKit
import AVFoundation

/// Opt-in diagnostics. This path never constructs a Pilot, a screen capture
/// source or a microphone engine. The remote test can only send this fixture.
@MainActor enum LivePractice {
    static func frame(_ index:Int)throws->Data {
        guard let ctx=CGContext(data:nil,width:640,height:360,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else {throw Problem("No sample canvas")}
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x:0,y:0,width:640,height:360))
        ctx.setFillColor(NSColor.red.cgColor)
        ctx.fillEllipse(in:CGRect(x:210+Int(90*sin(Double(index)/9)),y:70,width:220,height:220))
        guard let image=ctx.makeImage() else {throw Problem("No sample image")}
        return try ImageCodec.jpeg(image,quality:0.85)
    }
    static func sampleAudio()throws->Data {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? FileManager.default.removeItem(at:folder)}
        let file=folder.appendingPathComponent("sample.aiff")
        let synth=Process()
        synth.executableURL=URL(fileURLWithPath:"/usr/bin/say")
        synth.arguments=["-v","Tingting","-o",file.path,"请看一下屏幕，告诉我这个正在移动的圆形是什么颜色？"]
        try synth.run();synth.waitUntilExit()
        guard synth.terminationStatus==0 else {throw Problem("Cannot synthesize sample")}
        let reader=try AVAudioFile(forReading:file)
        guard reader.length>0,reader.length<1_000_000,
              let pcm=AVAudioPCMBuffer(pcmFormat:reader.processingFormat,frameCapacity:AVAudioFrameCount(reader.length)) else {throw Problem("Missing test audio")}
        try reader.read(into:pcm)
        guard let data=try PCMEncoder(pcm.format).encode(pcm),data.count>24000 else {throw Problem("Empty test audio")}
        return data
    }
    static func run(port:Int?) async throws {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        if !app.isRunning {app.finishLaunching()}
        let media=LiveMedia()
        var failure:String?,heard="",said="",decisions=0,pong=false,task=false
        var options=LiveOptions()
        options.video=true
        let audio=try sampleAudio()
        media.onError={failure=$0}
        media.onEvent={event in
            let kind=event["type"] as? String
            if kind=="pong" {pong=true}
            if kind=="session.input_transcript.delta" {heard+=event["delta"] as? String ?? ""}
            if kind=="session.output_transcript.delta" {said+=event["delta"] as? String ?? ""}
            if let verdict=VoiceVerdict.decision(event) {
                decisions+=1
                if verdict.evaluate(options,engaged:false,held:false) == .ready {task=true}
            }
            if kind=="error" || kind=="session.closed" {failure="Service returned an error or closed the session"}
        }
        var attempts=0
        if let port {
            guard (1...65535).contains(port) else {throw Problem("Invalid test port")}
            media.start(loopback:true) {offer in
                var request=URLRequest(url:URL(string:"http://127.0.0.1:\(port)/test")!)
                request.httpMethod="POST";request.httpBody=Data(offer.utf8);request.timeoutInterval=12
                let (d,_)=try await Transport.shared.session.data(for:request)
                return String(decoding:d,as:UTF8.self)
            }
        } else {
            let prefs=UserDefaults(suiteName:"app.lightcue.mac") ?? .standard
            let config=OnlineSettings.load(prefs)
            let candidates=config.profiles.filter{$0.openAITranscription}
            guard let provider=candidates.first(where:{$0.id==config.selected}) ?? candidates.first else {throw Problem("没有已保存的 OpenAI API 连接。")}
            let key=try Vault.read(provider.id)
            guard !key.trim.isEmpty else {throw Problem("所选连接没有已保存的密钥。")}
            try UsageBook.load(prefs).check(config)
            media.start {offer in
                guard attempts==0 else {throw CancellationError()}
                attempts+=1
                print("Synthetic session request",attempts)
                return try await LiveSignal.negotiate(offer,key:key,options:options)
            }
        }
        let start=tick()
        let cutoff=Task {
            do {try await Task.sleep(for:.seconds(42))} catch {return}
            media.close()
        }
        defer {cutoff.cancel();media.close()}
        while !media.ready && failure==nil && tick()-start<25 {try await Task.sleep(for:.milliseconds(50))}
        guard media.ready else {throw Problem(failure ?? "Session did not start")}
        if port != nil {media.send("ping")}
        let began=tick()
        var offset=0,i=0
        while tick()-start<41,failure==nil {
            if i%5==0 {media.pushVideo(try LiveEncoder.sample(frame(i/5)))}
            if i>=30 && offset<audio.count {
                let end=min(audio.count,offset+960)
                media.pushAudio(audio.subdata(in:offset..<end));offset=end
            } else {media.pushAudio(Data(count:960))}
            try await Task.sleep(for:.milliseconds(20))
            i+=1
            if offset==audio.count,tick()-began>Double(audio.count)/48000+2.4 {
                if port != nil || (task && (said.contains("红") || said.lowercased().contains("red"))) {break}
                if tick()-began>16 {break}
            }
        }
        let color=said.contains("红") || said.lowercased().contains("red")
        print("Session elapsed ms",millis(start),"video submitted",media.submitted,"audio bytes",offset,
              "heard characters",heard.count,"decisions",decisions,"actionable",task,"red",color,"loopback pong",pong)
        if let failure {throw Problem(failure)}
        guard media.submitted>5,offset==audio.count else {throw Problem("Incomplete media")}
        if port != nil {guard pong else {throw Problem("No data channel echo")}}
        else {
            guard !heard.isEmpty,decisions>0,task else {throw Problem("No complete transcript/decision pair")}
            guard color else {throw Problem("No confirmed color in the spoken reply")}
        }
        media.close()
        try await Task.sleep(for:.milliseconds(220))
        guard !media.active,!media.ready else {throw Problem("Session did not close")}
        print("PASS synthetic media session")
    }
}
