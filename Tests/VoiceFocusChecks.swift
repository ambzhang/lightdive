import AppKit
import Foundation

@MainActor func checkHybridVoice() async throws {
    let name="lightdive.hybrid."+UUID().uuidString
    let prefs=UserDefaults(suiteName:name)!
    defer {prefs.removePersistentDomain(forName:name)}
    let d=FakeDevice(),v=FakeVoice()
    let p=Pilot(device:d,prefs:prefs,voice:v)
    defer {p.dismiss()}
    p.online.enabled=true
    // With no credentials, an accidental planner round trip fails this test.
    p.online.ear = .device
    p.online.behavior.intent=false
    d.options=[LocalOption(label:"示例",x:234,y:432)]
    p.startListening()
    func until(_ test:()->Bool) async throws {
        let start=tick()
        while tick()-start<2 && !test() {try await Task.sleep(for:.milliseconds(5))}
        try expect(test(),"hybrid voice timed out")
    }
    try await until {v.end != nil}
    for (n,text) in ["向下滚动","复制","点击示例按钮"].enumerated() {
        v.text?(text)
        try expect(d.actions.count==n,"no action on a partial")
        v.end?(nil)
        try await until {!p.busy && d.actions.count==n+1}
    }
    try expect(d.events==[.scroll,.key,.click] && d.actions.last?.x==234,"local action after final speech")
    try expect(d.shots==0 && d.secretReads==0,"simple commands skip planning and screenshots")
    d.options.append(.init(label:"示例",x:800,y:500))
    v.text?("点击示例按钮");v.end?(nil)
    try await until {!p.busy}
    try expect(d.actions.count==3 && p.error,"duplicate control falls back to the missing planner")
    p.stop(silent:true)
    let fast=FakeDevice(),voice=FakeVoice()
    let pilot=Pilot(device:fast,prefs:prefs,voice:voice)
    defer {pilot.dismiss()}
    pilot.online.enabled=true
    pilot.online.behavior.intent=true
    try expect(pilot.online.judge,"hybrid intent enabled")
    fast.options=[LocalOption(label:"示例",x:345,y:450)]
    pilot.startListening()
    try await until {voice.end != nil}
    for text in ["给第一个对话发消息说","请点击页面上的","打开","打开备忘录然后","复制后粘贴","总结这个页面"] {
        let allowed=await pilot.earlyCommand(text,turn:pilot.speechToken)
        try expect(!allowed,"no early endpoint for "+text)
    }
    for (n,text) in ["向下滚动","复制","关闭当前窗口","请点击页面上的示例按钮","打开备忘录"].enumerated() {
        try await until {voice.end != nil && !pilot.busy}
        let allowed=await pilot.earlyCommand(text,turn:pilot.speechToken)
        try expect(allowed,"short endpoint for "+text)
        voice.text?(text)
        try expect(fast.actions.count==n,"no partial action with hybrid intent")
        voice.end?(nil)
        try await until {fast.actions.count==n+1 && !pilot.busy}
    }
    try expect(fast.events==[.scroll,.key,.key,.click,.open] && fast.secretReads==0,"bypass intent and planner for clear tasks")
    let expired=await pilot.earlyCommand("复制",turn:UUID())
    try expect(!expired,"previous session cannot finalize")
    fast.options.append(.init(label:"示例",x:222,y:303))
    let ambiguous=await pilot.earlyCommand("点击示例按钮",turn:pilot.speechToken)
    try expect(!ambiguous,"ambiguous buttons use normal routing")
    pilot.online.ask=true
    try expect(!pilot.localVoiceCommand("复制"),"ask mode continues to use intent")
    pilot.stop(silent:true)
    var profile=Profile(.responses)
    profile.model="gpt-6.3-astra"
    let query=ContextPacket(instructions:"test",request:"test",image:nil,speechCheck:true)
    let req=try Wire.request(profile,key:"fixture",input:query)
    let json=try JSONSerialization.jsonObject(with:req.httpBody!) as! [String:Any]
    try expect((json["reasoning"] as? [String:String])?["effort"]=="low","bounded intent reasoning")
    try expect(PlanEffort.resolved(PlanEffort.none,for:profile.model,route:.openAI) == .low,"Astra accepts low")
    try expect(PlanEffort.resolved(.high,for:profile.model,route:.openAI) == .high,"keep explicit quality")
    try expect(PlanEffort.resolved(nil,for:profile.model,route:.responses) == PlanEffort.none,"custom endpoint keeps defaults")
    for width:CGFloat in [300,480,860] {
        for reply in [true,false] {
            let sample="中文标注及英文回复 Test the layout on narrow and wide windows"
            let plate=PlateText(sample,reply:reply,width:width)
            let font=plate.attributes[.font] as! NSFont
            let frame=CGRect(origin:.zero,size:plate.size)
            let body=plate.body(in:frame)
            try expect(font.pointSize==(reply ? 21:19),"increased label size")
            try expect(plate.size.width<=width-24 && frame.contains(body),"label fits window")
            let height=(sample as NSString).boundingRect(with:CGSize(width:body.width,height:2000),
                options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:plate.attributes).height
            try expect(height<=body.height+0.1,"multiline label has room")
        }
    }
    var ref=VoiceFocus.Reference()
    try expect(ref.append([Float](repeating:0,count:64000),recognized:true)==nil,"silence cannot train")
    try expect(ref.append([Float](repeating:0.06,count:48000),recognized:false)==nil,"noise without transcript cannot train")
    try expect(ref.append([Float](repeating:0.06,count:8000),recognized:true)?.count==48000,"speech reference is three seconds")
    var short=VoiceFocus.Reference()
    for _ in 0..<2 {
        try expect(short.append(Array(repeating:0.06,count:16000),recognized:false)==nil,"collect short command")
        try expect(short.append(Array(repeating:0,count:64000),recognized:true)==nil,"keep confirmed command over pause")
    }
    try expect(short.append(Array(repeating:0.06,count:16000),recognized:false)?.count==48000,"short commands combine")
    let evidence=SpeechEvidence()
    evidence.heard()
    try expect(evidence.take() && !evidence.take(),"one speech signal per update")
}

// Optional integration fixture. No personal voice, devices, keys or network.
func checkVoiceFocus(models:URL,samples:URL)throws {
    func load(_ suffix:String)throws->[Float] {
        let path=samples.appendingPathComponent("zh-voice-sample-"+suffix+".wav").path
        guard let w=SherpaOnnxReadWave(path) else {throw Problem("No test voice")}
        defer {SherpaOnnxFreeWave(w)}
        guard w.pointee.sample_rate==16000,w.pointee.num_samples>=64000 else {throw Problem("Expected 16 kHz fixture")}
        let a=Array(UnsafeBufferPointer(start:w.pointee.samples,count:Int(w.pointee.num_samples)))
        let scale=0.05/sqrt(a.reduce(Float(0)){$0+$1*$1}/Float(a.count))
        return a.map{$0*scale}
    }
    func rms(_ a:[Float])->Double {sqrt(a.reduce(0.0){$0+Double($1*$1)}/Double(a.count))}
    func corr(_ a:[Float],_ b:[Float])->Double {
        zip(a,b).reduce(0.0){$0+Double($1.0*$1.1)}/Double(a.count)/rms(a)/rms(b)
    }
    let a=try load("f"),b=try load("m")
    for idx in 0..<2 {
        let x=Array((idx==0 ? a:b).prefix(64000)),y=Array((idx==0 ? b:a).prefix(64000))
        let silence=[Float](repeating:0,count:16000)
        let mix=zip(x,y).map{$0+$1}
        let late=Array(silence+y.prefix(48000))
        let interrupted=zip(x,late).map{$0+$1}
        var speech=x+x+silence+y+silence+mix+silence
        speech+=interrupted+silence
        let sample=speech.map{Int16(min(1,max(-1,$0))*32767)}.withUnsafeBytes{Data($0)}
        let time=tick()
        guard let f=VoiceFocus(folder:models) else {throw Problem("No voice model")}
        var result=Data()
        for i in stride(from:0,to:sample.count,by:1280) {
            let end=min(sample.count,i+1280)
            result.append(f.accept(sample.subdata(in:i..<end),recognized:i>32000 && i<120000))
        }
        result.append(f.flush())
        let decoded=result.withUnsafeBytes{$0.bindMemory(to:Int16.self).map{Float($0)/32768}}
        try expect(f.active && decoded.count==speech.count,"locked, no samples lost")
        let other=Array(decoded[144000..<208000])
        let joint=Array(decoded[224000..<288000])
        let level=20*log10(rms(other)/rms(y))
        let tail=Array(decoded[320000..<368000])
        let primary=corr(tail,Array(x.suffix(48000)))
        let secondary=corr(tail,Array(y.prefix(48000)))
        print("Voice",idx,"24s processed in",millis(time),"ms. Other dB",level,"overlap correlations",corr(joint,x),corr(joint,y),"interruption",primary,secondary)
        try expect(primary>0.8 && abs(secondary)<0.2,"preserve the speaker when interrupted")
        try expect(level < -10 && corr(joint,x)>0.8 && abs(corr(joint,y))<0.2,"target speaker preserved during overlap")
    }
}

// Feed fixture speech through the separator and local decoder in order. A
// transcript from the decoder itself must trigger automatic enrollment.
@MainActor func replayFocused(models:URL,files:[String])throws {
    guard let pack=SpeechPack.location else {throw Problem("Missing local decoder")}
    let words=SpeechWords.make(personal:[],aliases:[],installed:Desktop.installedNames,contacts:[])
    let decoder=try LocalDecoder(pack,words:words)
    for file in files {
        guard let f=VoiceFocus(folder:models),let wav=SherpaOnnxReadWave(file) else {throw Problem("Missing model or WAV")}
        defer {SherpaOnnxFreeWave(wav)}
        guard wav.pointee.sample_rate==16000 else {throw Problem("Expected 16 kHz fixture")}
        try decoder.newSession(words:words)
        let data=Array(UnsafeBufferPointer(start:wav.pointee.samples,count:Int(wav.pointee.num_samples)))
        var pcm=data.map{Int16(min(1,max(-1,$0))*32767)}.withUnsafeBytes{Data($0)}
        pcm.append(Data(count:96000))
        let evidence=SpeechEvidence()
        var activated:Int?
        for offset in stride(from:0,to:pcm.count,by:1280) {
            let batch=pcm.subdata(in:offset..<min(offset+1280,pcm.count))
            let output=f.accept(batch,recognized:evidence.take())
            if f.active && activated==nil {activated=offset/32}
            for i in stride(from:0,to:output.count,by:3200) {
                let chunk=output.subdata(in:i..<min(i+3200,output.count))
                for update in decoder.push(chunk) {
                    evidence.heard()
                    if update.final {print(URL(fileURLWithPath:file).lastPathComponent,offset/32,update.text)}
                }
            }
        }
        try expect(activated != nil,"automatic voice reference from a spoken fixture")
        print("Automatic focus after",activated ?? 0,"ms of fixture")
    }
}
