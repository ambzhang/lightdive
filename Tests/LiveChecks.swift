import AppKit
import CoreVideo
import AVFoundation

@MainActor func liveChecks() async throws {
    var tail=QuietTail(),pace=EndpointPacing()
    tail.accept([Float](repeating:0,count:32000))
    try expect(tail.seconds==0,"leading silence is not a completed pause")
    tail.accept([Float](repeating:0.2,count:1600))
    tail.accept([Float](repeating:0,count:19200))
    try expect(tail.seconds==1.2 && !pace.finish("测试",endpoint:true,seconds:1.5,quiet:tail.seconds),"retain brief hesitation")
    tail.accept([Float](repeating:0,count:4800))
    try expect(tail.seconds==1.5 && pace.finish("测试",endpoint:true,seconds:1.5,quiet:tail.seconds),"count quiet audio already decoded")
    try expect(!pace.finish("测试",endpoint:false,seconds:1.5,quiet:2),"no early commit without model endpoint")
    try expect(!pace.finish("测",endpoint:true,seconds:0.6,quiet:2),"protect one syllable")
    try expect(!pace.finish("测试",endpoint:true,seconds:1.5,quiet:2),"revised words need stability")
    tail.accept([Float](repeating:0.1,count:160))
    try expect(tail.seconds==0,"resumed audio clears silence")
    let suite="app.lightdive.live."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer {prefs.removePersistentDomain(forName:suite)}
    let d=FakeDevice(),v=FakeVoice()
    let p=Pilot(device:d,prefs:prefs,voice:v)
    defer {p.dismiss()}
    func until(_ name:String,_ ok:()->Bool) async throws {
        let start=tick()
        while !ok() && tick()-start<3 {try await Task.sleep(for:.milliseconds(5))}
        try expect(ok(),name+" "+p.status+" "+p.reply)
    }
    let feed=WindowFeed(Capture())
    d.feed=feed
    var stream:VideoSink?
    feed.simulated={stream=$0}
    d.options=[LocalOption(label:"完成",x:180,y:190)]
    let lookup=d.bundleID(for:)
    let phrase="打开备忘录然后点击完成"
    try expect(VoiceLead.parse("打开备忘录， 然后",lookup:lookup)?.bundle=="fixture.notes","early connector")
    try expect(VoiceLead.parse(phrase,lookup:lookup)?.bundle=="fixture.notes","explicit first clause")
    try expect(VoiceLead.parse("打开钉钉给测试甲发消息说你好",lookup:lookup)?.bundle=="fixture.ding","message lead")
    for text in ["打开备忘录","打开未知窗口然后点击完成","输入打开备忘录然后点击完成","给测试甲发消息说打开日历然后点击完成","点击完成","不要打开日历然后点击完成"] {
        try expect(VoiceLead.parse(text,lookup:lookup)==nil,"no speculative input or launch for "+text)
    }
    p.startListening()
    try await until("voice armed"){v.end != nil}
    v.text?("打开日历然后点击完成")
    try await Task.sleep(for:.milliseconds(55))
    v.text?("打开备忘录然后点击")
    let started=tick()
    try await Task.sleep(for:.milliseconds(110))
    v.text?(phrase)
    try await until("launch while speaking"){d.events==[.open] && d.launchDelay==0 && stream != nil}
    let first=millis(started)
    try expect(d.launches==["备忘录"] && p.listening && feed.running,"stable prefix, latest revision and live view")
    try expect(!p.busy && d.typed.isEmpty,"second step waits for final text")
    let final=tick()
    v.end?(nil)
    try await until("complete"){!p.busy && v.end != nil}
    try expect(d.events==[.open,.click] && d.launches.count==1 && !p.error,"one open followed by exactly one click "+p.reply)
    try expect(!feed.running && p.listening,"view released, microphone stays active")
    print("PASS partial → activated and observing",first,"ms · final → finished",millis(final),"ms")
    d.reset()
    v.text?("打开日历然后点击完成")
    p.pauseDictation()
    try await Task.sleep(for:.milliseconds(275))
    try expect(d.events.isEmpty && !feed.running,"pause cancels speculative launch")
    p.startListening()
    try await until("voice armed"){v.end != nil}
    v.text?("点击完成")
    try await until("preview"){feed.running}
    try expect(d.events.isEmpty,"partial click cannot dispatch")
    d.stable=false
    try await until("stale target"){!feed.running}
    p.stop(silent:true)
    d.reset()
    let scene=try d.scene()
    d.watch(scene,.tracking)
    try await Task.sleep(for:.milliseconds(25))
    guard let stream else {throw Problem("Missing video sink")}
    for i in 1...40 {
        var buffer:CVPixelBuffer?
        CVPixelBufferCreate(nil,8+i,16,kCVPixelFormatType_32BGRA,nil,&buffer)
        guard let buffer else {throw Problem("Missing video buffer")}
        stream.push(buffer)
    }
    try await until("frame ready"){feed.frames>0}
    try await Task.sleep(for:.milliseconds(12))
    var other=scene
    other.frame.origin.x+=20
    try expect(feed.takeFrame(in:other)==nil,"no pixels from another window frame")
    guard let newest=feed.takeFrame(in:scene) else {throw Problem("Missing latest frame")}
    try expect(CVPixelBufferGetWidth(newest.buffer)==48 && feed.takeFrame(in:scene)==nil,"newest-only mailbox")
    let start=tick()
    let signal=Task {try await feed.waitForUpdate(in:scene,upTo:550)}
    try await Task.sleep(for:.milliseconds(20))
    stream.push(newest.buffer)
    try await signal.value
    try expect(millis(start)<380,"a changed frame wakes the action loop early")
    feed.stop()
    stream.push(newest.buffer)
    try expect(!feed.running && feed.takeFrame(in:scene)==nil,"late frames discarded on stop")
    print("PASS live frames, target change, superseded speech, pause, bounded backlog and event wakeup")
}

@MainActor func liveOCRChecks() async throws {
    let d=FakeDevice(),v=FakeVoice(),feed=WindowFeed(Capture())
    let suite="app.lightdive.vision."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer {prefs.removePersistentDomain(forName:suite)}
    d.feed=feed
    let scene=try d.scene()
    let data=try OCRCheck.rosterImage()
    let start=tick()
    async let partial=feed.text.read(data,scene:scene,anticipating:true)
    async let command=feed.text.read(data,scene:scene)
    let (a,b)=try await (partial,command)
    let cold=millis(start)
    try expect(feed.text.scans==1 && !a.observations.isEmpty && a.observations.count==b.observations.count,"coalesce Vision")
    let hotStart=tick()
    let warm=try await d.scan(data,in:scene)
    let hot=millis(hotStart)
    try expect(feed.text.scans==1 && warm.observations.count==a.observations.count,"exact frame reuse")
    var shifted=scene;shifted.frame.origin.x+=30
    _=try await d.scan(data,in:shifted)
    try expect(feed.text.scans==2,"moving a window invalidates scan")
    _=try await d.scan(try ImageCodec.sample(),in:shifted)
    try expect(feed.text.scans==3,"changed pixels invalidate scan")
    feed.stop()
    try expect(!feed.text.primed(shifted),"stop drops retained data")
    print("PASS OCR cold",cold,"ms · same-frame lookup",hot,"ms · changed data recomputed")
    var raw:CVPixelBuffer?
    CVPixelBufferCreate(nil,2000,1400,kCVPixelFormatType_32BGRA,
        [kCVPixelBufferCGImageCompatibilityKey:true,kCVPixelBufferCGBitmapContextCompatibilityKey:true] as CFDictionary,&raw)
    guard let buffer=raw,let source=NSImage(data:data)?.cgImage(forProposedRect:nil,context:nil,hints:nil) else {throw Problem("Missing synthetic frame")}
    CVPixelBufferLockBaseAddress(buffer,[])
    let ctx=CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:2000,height:1400,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue|CGImageAlphaInfo.premultipliedFirst.rawValue)
    ctx?.draw(source,in:CGRect(x:0,y:0,width:2000,height:1400))
    CVPixelBufferUnlockBaseAddress(buffer,[])
    guard let rendered=VideoSink.Frame(buffer:buffer,time:tick()).image() else {throw Problem("Frame conversion")}
    d.controlImage=try ImageCodec.jpeg(rendered,quality:0.73)
    feed.simulated={$0.push(buffer)}
    let p=Pilot(device:d,prefs:prefs,voice:v)
    defer {p.dismiss()}
    let before=feed.text.reused
    p.startListening()
    let t=tick()
    while v.end==nil && tick()-t<2 {try await Task.sleep(for:.milliseconds(10))}
    v.text?("本机查找测试甲")
    while !feed.text.primed(scene) && tick()-t<2 {try await Task.sleep(for:.milliseconds(10))}
    try expect(feed.text.primed(scene) && d.shots==0 && d.events.isEmpty,"visual work starts on a partial")
    v.end?(nil)
    while p.busy && tick()-t<8 {try await Task.sleep(for:.milliseconds(20))}
    try expect(!p.busy && !p.error && d.shots==1 && feed.text.reused>before && !feed.running,"independent confirmation and reuse "+p.reply)
    print("PASS synthetic video → speech partial → concurrent OCR → final frame verification")
}

/// Replay generated PCM at microphone cadence through the production decoder.
/// Only a FakeDevice receives actions. No real application gets opened.
@MainActor func replayDuplex(_ paths:[String]) async throws {
    guard !paths.isEmpty,let url=SpeechPack.location else {throw Problem("Expected a speech pack and fixture WAV files")}
    let suite="app.lightdive.replay."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer {prefs.removePersistentDomain(forName:suite)}
    let words=SpeechWords.make(personal:[],aliases:[],installed:Desktop.installedNames)
    for path in paths {
        let token=UUID(),d=FakeDevice(),voice=FakeVoice()
        voice.suppliesEndpoint=true
        d.options=[LocalOption(label:"完成",x:230,y:150)]
        let feed=WindowFeed(Capture())
        feed.simulated={_ in}
        d.feed=feed
        let p=Pilot(device:d,prefs:prefs,voice:voice)
        defer {p.dismiss()}
        let audio=try AVAudioFile(forReading:URL(fileURLWithPath:path))
        let buffer=AVAudioPCMBuffer(pcmFormat:audio.processingFormat,frameCapacity:AVAudioFrameCount(audio.length))!
        try audio.read(into:buffer)
        guard var pcm=try PCMEncoder(buffer.format,rate:16000).encode(buffer) else {throw Problem("No PCM")}
        let duration=pcm.count/32
        pcm.append(Data(count:128000))
        try await DecoderPool.shared.begin(token,at:url,words:words)
        p.startListening()
        let start=tick()
        while voice.end==nil && tick()-start<2 {try await Task.sleep(for:.milliseconds(5))}
        var opened=0,final=0,partials=0,complete=""
        d.onAction={action in if action.action == .open {opened=millis(start)}}
        for offset in stride(from:0,to:pcm.count,by:1280) {
            let chunk=pcm.subdata(in:offset..<min(pcm.count,offset+1280))
            let due=(offset+chunk.count)/32-millis(start)
            if due>0 {try await Task.sleep(for:.milliseconds(due))}
            let changes=await DecoderPool.shared.push(chunk,token:token,words:words,seconds:EndpointPacing.defaultSeconds)
            for update in changes {
                voice.text?(update.text)
                if update.final {
                    final=millis(start);complete=update.text;voice.end?(nil)
                } else {partials+=1}
            }
            if final>0 {break}
        }
        while p.busy && tick()-start<14 {try await Task.sleep(for:.milliseconds(8))}
        print("audio",duration,"ms · partials",partials,"· open",opened,"ms · endpoint",final,"ms · finished",millis(start),"ms")
        try expect(!complete.isEmpty && opened>0 && opened<final && d.launches.count==1 && !p.error && !p.busy && p.listening,"open once before speech endpoint")
        try expect(d.events==[.open,.scroll] || d.events==[.open,.click],"one final action")
    }
    print("PASS paced offline speech and mock actions")
}
