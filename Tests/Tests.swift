import AVFoundation
import AppKit
import Foundation

private var checks = 0
func expect(_ truth:Bool,_ label:String) throws {
    if !truth {throw Problem("FAILED · "+label)}
    checks+=1
}
private func rejecting(_ run:()throws->Void,_ label:String) throws {
    do {try run()} catch {checks+=1;return}
    throw Problem("Unexpectedly accepted · "+label)
}
private func report(_ name:String,_ items:[Double]) {
    let ordered=items.sorted()
    let median=ordered[(ordered.count-1)/2],p95=ordered[Int(ceil(0.95*Double(ordered.count)))-1]
    print(String(format:"%@  n=%d median=%.3f ms p95=%.3f ms",name,ordered.count,median,p95))
}
@main struct Checks {
    @MainActor static func main() async {
        do {
            if CommandLine.arguments.contains("--replay") {try await Replay.run(Array(CommandLine.arguments.dropFirst(2)));return}
            if CommandLine.arguments.contains("--speed") {try await speedTrial();return}
            if CommandLine.arguments.contains("--windows") {try await windowChecks();return}
            if CommandLine.arguments.contains("--quick") {try quickChecks();return}
            try await run()
        } catch {print(error.localizedDescription);exit(1)}
    }
    @MainActor static func run() async throws {
        try quickChecks()
        try messageChecks()
        try hitChecks()
        var config=Profile(.responses);config.model="fixture"
        try expect(config.openAITranscription,"official OpenAI endpoint")
        config.base="https://gateway.example/v1"
        try expect(!config.openAITranscription,"voice never takes third-party keys")
        let inputFormat=AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!
        let sample=AVAudioPCMBuffer(pcmFormat:inputFormat,frameCapacity:12000)!
        sample.frameLength=12000
        for i in 0..<12000 {sample.floatChannelData![0][i]=0.6*sin(Float(i)*0.04)}
        let audioEncoder=try PCMEncoder(inputFormat)
        let pcm=audioEncoder.encode(sample)!
        for _ in 0..<3 {try expect(audioEncoder.encode(sample)?.count==12000,"continuous 24k PCM length")}
        try expect(pcm.count>11000 && pcm.count<=12128,"convert mono PCM16 at half sample rate")
        var gate=SpeechGate()
        let silent=Data(count:4800)
        for _ in 0..<15 {try expect(gate.consume(silent,power:0,now:1).isEmpty,"silence kept local")}
        let frames=gate.consume(pcm,power:0.9,now:2)
        try expect(frames.count==1 && frames[0].contains("append"),"audio start")
        var commits=0
        for _ in 0..<10 {commits+=gate.consume(silent,power:0,now:3).filter{$0==LiveWire.commit}.count}
        try expect(commits==1,"exactly one silence commit")
        var ordered=TranscriptOrder()
        try rejecting({try ordered.receive(["type":"error","error":["code":"test"]])},"failed transcription")
        let client=LiveSocket()
        var temp="",complete=[String](),failure=""
        client.onEvent={ event in
            do {
                try ordered.receive(event)
                if let seen=ordered.preview {temp=seen}
                while let final=ordered.take() {complete.append(final)}
            } catch {failure=error.localizedDescription}
        }
        client.onError={failure=$0}
        var request=try LiveWire.request(key:"fixture-key")
        request.url=URL(string:"ws://127.0.0.1:"+CommandLine.arguments[1]+"/realtime?intent=transcription")!
        client.start(request,setup:try LiveWire.setup(locale:"zh-CN",terms:"测试词，另一个测试"))
        for _ in 0..<2 {client.send(LiveWire.append(pcm));client.send(LiveWire.commit)}
        let began=tick()
        while tick()-began<6 && complete.count<2 && failure.isEmpty {try await Task.sleep(for:.milliseconds(25))}
        client.close()
        try expect(temp=="打开" && complete==["打开系统设置","下一页"] && failure.isEmpty,"local WebSocket turns "+failure)
        print("OK  GPT live transcription · PCM, silence, partial and ordered finals over local WebSocket")
        let good = #"{"action":"click","x":500,"y":250,"text":"Done"}"#
        let a = try Action.parse("```json\n"+good+"\n```")
        let r = CGRect(x:-1920,y:-400,width:1920,height:1080)
        try expect(a.point(r) == CGPoint(x:-960,y:-130),"negative origin screen")
        try expect(Action(action:.point,x:1000,y:1000).point(r) == CGPoint(x:-1,y:679),"edge inside")
        let silence=[Float](repeating:0,count:512)
        let signal=(0..<1024).map{Float(sin(Double($0)*0.1))*0.28}
        try expect(Meter.amplitude(silence,silence.count)==0,"silence")
        try expect(Meter.amplitude(signal,signal.count)>0.9,"wave amplitude")
        for item in [Action(action:.click,x:1),Action(action:.point,x:-5,y:2),Action(action:.drag,x:1,y:1),
                     Action(action:.arrow,x:1,y:2,x2:1,y2:1100),Action(action:.type,value:""),
                     Action(action:.key,value:"cmd+no-such-key"),Action(action:.open,value:""),
                     Action(action:.scroll,x:50,y:50,dy:0)] {
            try rejecting({try item.validate()},item.action.rawValue)
        }
        try rejecting({_ = try Action.parse(good+good)},"two actions")
        try rejecting({_ = try Action.parse(#"{"action":"shell"}"#)},"unknown")
        try expect(try Action.parse("here "+good).action == .answer,"prose")
        try expect(try Action.parse("["+good+"]").action == .answer,"array")
        try expect(Local.match("向下滚动",scene:nil)?.dy == 550,"scroll")
        try expect(Local.match("告诉我怎么向上滚动",scene:nil)==nil,"strict local grammar")
        try expect(Local.match("按下回车",scene:nil)?.value == "return","return")
        try expect(Local.match("输入 测试",scene:nil)?.value == "测试","type")
        for base in ["http://example.org","file:///private","https://test@host","http://localhost.fake","https://a/b?key=x","https://a/b#c"] {
            var invalid=Profile(.chat);invalid.base=base;invalid.model="demo"
            try rejecting({_ = try invalid.endpoint()},base)
        }
        for body in [#"{"status":"incomplete"}"#,#"{"candidates":[{"finishReason":"MAX_TOKENS"}]}"#,#"{"delta":{"stop_reason":"max_tokens"}}"#] {
            try rejecting({_ = try Wire.extract(Data(body.utf8))},"unfinished response")
        }
        let packet=ContextPacket(instructions:"Unit test",request:"Color?",image:try ImageCodec.sample(),test:true)
        let plain=Brain.context(task:"test",instructions:"",memory:[],steps:[],scene:"",image:packet.image)
        try expect(plain.image == nil,"text-only request")
        let origin = "http://127.0.0.1:"+CommandLine.arguments[1]+"/"
        func fixture(_ provider:Provider,_ name:String,stream:Bool = true) -> Profile {
            var p=Profile(provider);p.base=origin+name+"/v1";p.model="unit";p.stream=stream;return p
        }
        for provider in Provider.allCases {
            for stream in [true,false] {
                let p=fixture(provider,provider.rawValue,stream:stream)
                let answer=try await Transport.shared.send(p,key:"unit-test-key",input:packet)
                try expect(answer.text=="红色圆形",provider.rawValue)
            }
            print("OK  \(provider.rawValue) stream + JSON")
        }
        let result = try await Transport.shared.send(fixture(.chat,"text"),key:"",input:plain)
        try expect(result.text=="红色圆形","plain")
        for variant in ["failure","cut","redirect","fenced","partial"] {
            do {
                _ = try await Transport.shared.send(fixture(.chat,variant,stream:variant != "partial"),key:"unit-test-key",input:packet)
            } catch {
                try expect(!error.localizedDescription.contains("unit-test-key"),"redact")
                print("OK  \(variant) · \(error.localizedDescription)")
                continue
            }
            throw Problem("FAILED · "+variant)
        }
        let task=Task {try await Transport.shared.send(fixture(.chat,"slow"),key:"",input:packet)}
        try await Task.sleep(for:.milliseconds(50));task.cancel()
        var cancelled=false
        do {_ = try await task.value} catch {cancelled=true}
        try expect(cancelled,"network cancellation")
        var parsing=[Double](),local=[Double](),encoder=[Double](),route=[Double]()
        for _ in 0..<1000 {
            var t=tick()
            _ = try Action.parse(good)
            parsing.append((tick()-t)*1000)
            t=tick()
            _ = Local.match("向下滚动",scene:nil)
            local.append((tick()-t)*1000)
        }
        report("Parse action",parsing);report("Recognize local scroll (no input)",local)
        let big=try ImageCodec.sample(edge:1280)
        let img=CGImage(jpegDataProviderSource:CGDataProvider(data:big as CFData)!,decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
        var test=packet
        for _ in 0..<30 {
            let time=tick()
            test.image = try ImageCodec.jpeg(img,quality:0.73)
            encoder.append((tick()-time)*1000)
            let p=fixture(.chat,"chat")
            let out=try await Transport.shared.send(p,key:"",input:test)
            try expect(out.text=="红色圆形","mock answer")
            route.append((tick()-time)*1000)
        }
        report("JPEG encode 1280x1280 synthetic image",encoder)
        report("Encode + loopback SSE, no model/screen",route)
        try await scenarios(origin)
        try await chatReplay(origin)
        print("PASS \(checks) checks")
    }
}
