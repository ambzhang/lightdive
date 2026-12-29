import AVFoundation
import Foundation

enum SpeechUpload {
    static func wav(_ bytes:Data)->Data {
        var d=Data("RIFF".utf8)
        func add<T:FixedWidthInteger>(_ value:T) {
            withUnsafeBytes(of:value.littleEndian){d.append(contentsOf:$0)}
        }
        add(UInt32(bytes.count+36));d.append(Data("WAVEfmt ".utf8))
        add(UInt32(16));add(UInt16(1));add(UInt16(1));add(UInt32(24000))
        add(UInt32(48000));add(UInt16(2));add(UInt16(16))
        d.append(Data("data".utf8));add(UInt32(bytes.count));d.append(bytes)
        return d
    }
    static func request(_ audio:Data,key:String,openAI:Bool)throws->URLRequest {
        guard !key.trim.isEmpty,!key.contains(where:{$0.isNewline}) else {throw Problem("语音密钥不可用。")}
        let boundary=UUID().uuidString
        let base=openAI ? "https://api.openai.com/v1/audio/transcriptions":"https://api.deepseek.com/v1/tools/asr"
        var r=URLRequest(url:URL(string:base)!)
        r.httpMethod="POST";r.timeoutInterval=30
        r.setValue("Bearer "+key.trim,forHTTPHeaderField:"Authorization")
        r.setValue("multipart/form-data; boundary="+boundary,forHTTPHeaderField:"Content-Type")
        var payload=Data()
        if openAI {payload.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\ngpt-transcribe\r\n".utf8))}
        payload.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        payload.append(wav(audio));payload.append(Data("\r\n--\(boundary)--\r\n".utf8))
        r.httpBody=payload;return r
    }
    static func send(_ audio:Data,key:String,openAI:Bool)async throws->String {
        let (data,response)=try await Transport.shared.session.data(for:request(audio,key:key,openAI:openAI))
        guard let http=response as? HTTPURLResponse,(200..<300).contains(http.statusCode),
              let json=try JSONSerialization.jsonObject(with:data) as? [String:Any],let text=json["text"] as? String else {
            throw Problem("语音服务未返回有效文字，请检查服务权限。")
        }
        return text.trim
    }
}

@MainActor final class UtteranceSpeech:SpeechInput {
    let key:String,pause:Double
    let openAI:Bool
    private var engine:AVAudioEngine?
    private var gate:SpeechGate
    private var packet=Data()
    private var work:Task<Void,Never>?
    private var queue=[Data]()
    private var level:((Double)->Void)?,text:((String)->Void)?,end:((String?)->Void)?
    private var token=UUID()
    private let speaker=Voice()
    var suppliesEndpoint:Bool {true}
    var speaking:Bool {speaker.speaking}
    init(key:String,pause:Double,openAI:Bool=false) {
        self.key=key;self.pause=pause;self.openAI=openAI;gate=SpeechGate(pause:pause)
    }
    func say(_ s:String) {stop();speaker.say(s)}
    func stop() {
        token=UUID()
        if let engine {engine.stop();engine.inputNode.removeTap(onBus:0)}
        engine=nil;gate=SpeechGate(pause:pause);queue=[];packet=Data()
        work?.cancel();work=nil;level=nil;text=nil;end=nil;speaker.stop()
    }
    func commitHeld() {
        if let engine {engine.stop();engine.inputNode.removeTap(onBus:0)}
        engine=nil
        if gate.hasAudio {enqueue()}
    }
    private func enqueue() {
        guard !packet.isEmpty else {return}
        queue.append(packet);packet=Data()
        if work != nil {return}
        let id=token
        work=Task { [weak self] in
            guard let self else {return}
            while !queue.isEmpty,id==token {
                let d=queue.removeFirst()
                do {
                    let result=try await SpeechUpload.send(d,key:key,openAI:openAI)
                    guard id==token else {return}
                    text?(result);end?(nil)
                } catch {
                    guard id==token else {return}
                    end?(error.localizedDescription);return
                }
            }
            if id==token {work=nil}
        }
    }
    func listen(locale:String,onLevel:@escaping(Double)->Void,onText:@escaping(String)->Void,finish:@escaping(String?)->Void) async throws {
        level=onLevel;text=onText;end=finish
        if engine != nil {return}
        let id=token
        guard await AVCaptureDevice.requestAccess(for:.audio),id==token else {throw Problem("麦克风不可用。")}
        let source=AVAudioEngine(),node=try AudioInput.node(source)
        let fmt=node.outputFormat(forBus:0),encoder=try PCMEncoder(fmt)
        node.installTap(onBus:0,bufferSize:2048,format:fmt){[weak self] audio,_ in
            guard let pcm=encoder.encode(audio),let floats=audio.floatChannelData?[0] else {return}
            let power=Meter.amplitude(floats,Int(audio.frameLength))
            Task { @MainActor [weak self] in
                guard let self,id==self.token else {return}
                self.level?(power)
                self.packet.append(pcm)
                let spoken=self.gate.hasAudio
                let commit=self.gate.consume(pcm,power:power,now:tick()).contains(LiveWire.commit)
                if commit {self.enqueue()}
                else if !spoken && !self.gate.hasAudio && self.packet.count>14400 {self.packet=Data(self.packet.suffix(14400))}
            }
        }
        engine=source;source.prepare();try source.start()
    }
}
