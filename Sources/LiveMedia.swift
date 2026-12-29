import AppKit

/// Bounded media pipeline. The helper never receives a credential, an API
/// endpoint, filesystem paths, a microphone handle or screen capture access.
@MainActor final class LiveMedia {
    typealias JSON=[String:Any]
    private var process:Process?
    private var writer:FileHandle?
    private let io=DispatchQueue(label:"lightdive.media.pipe")
    private var deadline:Task<Void,Never>?,signaling:Task<Void,Never>?
    private var encoder=LiveEncoder()
    private var videoBusy=false,forceKey=true
    private var audio=Data()
    private var token=UUID()
    private var offer:((String)async throws->String)?
    private(set) var ready=false
    private(set) var submitted=0
    var active:Bool {process != nil}
    var onEvent:(JSON)->Void={_ in}
    var onError:(String)->Void={_ in}

    func start(loopback:Bool=false,offer:@escaping(String)async throws->String) {
        close()
        submitted=0;encoder=LiveEncoder();self.offer=offer
        let proc=Process(),input=Pipe(),output=Pipe()
        #if RTC_TEST
        proc.executableURL=URL(fileURLWithPath:".build/LightdivePeer")
        #else
        proc.executableURL=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/LightdivePeer")
        #endif
        proc.arguments=loopback ? ["--loopback"]:[]
        proc.environment=[:]
        proc.standardInput=input;proc.standardOutput=output;proc.standardError=FileHandle.nullDevice
        let generation=token
        do {try proc.run()} catch {self.offer=nil;onError("无法启动视频传输组件。");return}
        process=proc
        writer=input.fileHandleForWriting
        _=fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        let reader=output.fileHandleForReading
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            var bytes=Data()
            while true {
                let chunk=reader.availableData
                if chunk.isEmpty {break}
                bytes.append(chunk)
                if bytes.count>4*1024*1024 {break}
                while let end=bytes.firstIndex(of:10) {
                    let line=Data(bytes[..<end]);bytes.removeSubrange(...end)
                    DispatchQueue.main.async { [weak self] in
                        guard let self,self.token==generation else {return}
                        self.receive(line)
                    }
                }
            }
            Task { @MainActor [weak self] in
                if let self,self.token==generation {self.fail("视频传输已结束。")}
            }
        }
        deadline=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(24))}catch{return}
            if let self,self.token==generation,!self.ready {self.fail("视频会话建立超时。")}
        }
    }
    private func receive(_ line:Data) {
        guard let packet=try? JSONSerialization.jsonObject(with:line) as? JSON,
              let kind=packet["Kind"] as? String else {return}
        let data=(packet["Data"] as? String).flatMap{Data(base64Encoded:$0)} ?? Data()
        switch kind {
        case "offer":
            guard let sdp=String(data:data,encoding:.utf8),sdp.contains("m=video "),sdp.contains("H264/90000"),
                  sdp.contains("m=audio "),sdp.lowercased().contains("opus/48000"),let signal=offer,signaling==nil else {
                fail("无法协商 H.264 视频和 Opus 音频。");return
            }
            let generation=token
            signaling=Task { [weak self] in
                do {
                    let answer=try await signal(sdp)
                    guard let self,self.token==generation else {return}
                    guard Self.acceptsVideo(answer) else {fail("在线服务没有接收视频轨道。");return}
                    write("answer",Data(answer.utf8))
                } catch {
                    guard let self,self.token==generation else {return}
                    fail(error.localizedDescription)
                }
            }
        case "event":
            guard let event=try? JSONSerialization.jsonObject(with:data) as? JSON else {return}
            if event["type"] as? String=="session.started" {
                ready=true;deadline?.cancel()
                if !audio.isEmpty {write("audio",audio);audio=Data()}
            }
            onEvent(event)
        case "keyframe":forceKey=true
        case "error":fail("视频连接已断开。")
        default:break
        }
    }
    static func acceptsVideo(_ sdp:String)->Bool {
        let lines=sdp.replacingOccurrences(of:"\r",with:"").components(separatedBy:"\nm=")
        return lines.contains {part in
            let t=part.hasPrefix("m=") ? String(part.dropFirst(2)):part
            return t.hasPrefix("video ") && !t.hasPrefix("video 0 ") && !t.contains("a=inactive")
                && !t.contains("a=sendonly") && t.uppercased().contains("H264/90000")
        }
    }
    private nonisolated static func packet(_ kind:String,_ data:Data)->Data {
        Data("{\"Kind\":\"\(kind)\",\"Data\":\"\(data.base64EncodedString())\"}\n".utf8)
    }
    private func write(_ kind:String,_ data:Data) {
        guard let writer else {return}
        io.async {try? writer.write(contentsOf:Self.packet(kind,data))}
    }
    func pushVideo(_ frame:VideoSink.Frame) {
        guard ready,!videoBusy else {return}
        videoBusy=true
        let codec=encoder,key=forceKey,generation=token
        forceKey=false
        Task { [weak self] in
            let bytes=await Task.detached(priority:.userInitiated){try? codec.encode(frame,key:key)}.value
            guard let self,self.token==generation else {return}
            self.videoBusy=false
            guard let bytes else {self.fail("视频编码失败。");return}
            if !bytes.isEmpty {self.write("video",bytes);self.submitted+=1}
        }
    }
    func pushAudio(_ pcm:Data) {
        guard active else {return}
        if ready {write("audio",pcm);return}
        audio.append(pcm)
        if audio.count>96000 {audio=Data(audio.suffix(96000))}
    }
    func send(_ text:String) {if ready {write("message",Data(text.utf8))}}
    private func fail(_ message:String) {guard active else {return};close();onError(message)}
    func close() {
        token=UUID();ready=false;videoBusy=false;forceKey=true;audio=Data()
        deadline?.cancel();deadline=nil;signaling?.cancel();signaling=nil;offer=nil
        if let proc=process,let writer {
            write("close",Data())
            io.async {try? writer.close()}
            DispatchQueue.global().asyncAfter(deadline:.now()+0.65) {if proc.isRunning {proc.terminate()}}
        }
        process=nil;writer=nil
    }
    deinit {try? writer?.close()}
}
