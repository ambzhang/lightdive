import Foundation
import ScreenCaptureKit
import CoreMedia
import VideoToolbox

/// Scope includes position as well as size. Moving a window changes the
/// coordinate transform even if it is still showing the same pixels.
struct WindowScope:Equatable {
    let id:CGWindowID?,pid:pid_t,bundle:String,frame:CGRect,background:Bool
    init(_ s:Scene) {
        id=s.id;pid=s.pid;bundle=s.bundle;frame=s.frame;background=s.background
    }
}

/// A single slot between the capture queue and the consumer. Slow OCR drops
/// intermediate frames. Never let the capture queue wait for Vision or AX.
final class VideoSink:NSObject,SCStreamOutput,SCStreamDelegate,@unchecked Sendable {
    struct Frame:@unchecked Sendable {
        let buffer:CVPixelBuffer
        let time:Double
        func image()->CGImage? {
            var out:CGImage?
            guard VTCreateCGImageFromCVPixelBuffer(buffer,options:nil,imageOut:&out)==noErr else {return nil}
            return out
        }
    }
    let (frames,writer)=AsyncStream<Frame>.makeStream(bufferingPolicy:.bufferingNewest(1))
    private let lock=NSLock()
    private var count=0
    var revision:Int {lock.withLock{count}}
    func stream(_ stream:SCStream,didStopWithError error:Error) {writer.finish()}
    func stream(_ stream:SCStream,didOutputSampleBuffer sampleBuffer:CMSampleBuffer,of type:SCStreamOutputType) {
        guard type == .screen,sampleBuffer.isValid,
              let metadata=CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
              let status=metadata.first?[.status] as? Int,status==SCFrameStatus.complete.rawValue,
              let buffer=sampleBuffer.imageBuffer else {return}
        push(buffer)
    }
    func push(_ buffer:CVPixelBuffer) {
        lock.withLock{count &+= 1}
        writer.yield(Frame(buffer:buffer,time:tick()))
    }
}

/// An OCR result has no authority to trigger an action. For a command, join
/// speculative work only after an independent capture has identical bytes.
@MainActor final class TextFlights {
    private struct Flight {
        let id=UUID()
        let scope:WindowScope
        let data:Data
        let task:Task<Reader.Scan,Error>
    }
    private var next:Flight?
    private var requested:Flight?
    private var expiry:Task<Void,Never>?
    private(set) var scans=0,reused=0
    func primed(_ scene:Scene)->Bool {
        let scope=WindowScope(scene)
        return next?.scope==scope || requested?.scope==scope
    }
    func clear() {
        expiry?.cancel();expiry=nil
        if let next,next.id != requested?.id {next.task.cancel()}
        next=nil;requested=nil
    }
    func read(_ data:Data,scene:Scene,anticipating:Bool=false) async throws->Reader.Scan {
        try Task.checkCancellation()
        let scope=WindowScope(scene)
        let match=[requested,next].compactMap{$0}.first{$0.scope==scope && $0.data==data}
        let job:Flight
        if let match {
            job=match
            if !anticipating {reused+=1}
        } else {
            scans+=1
            job=Flight(scope:scope,data:data,task:Task.detached(priority:anticipating ? .utility:.userInitiated) {
                try Reader.scan(data)
            })
        }
        if anticipating {if requested?.id != job.id {next=job}}
        else {
            requested=job
            if next?.id==job.id {next=nil}
            expiry?.cancel()
            expiry=Task { [weak self] in
                do {try await Task.sleep(for:.seconds(2))} catch {return}
                self?.requested=nil
            }
        }
        do {
            let result=try await job.task.value
            try Task.checkCancellation()
            return result
        } catch {
            if next?.id==job.id {next=nil}
            if requested?.id==job.id {requested=nil}
            throw error
        }
    }
}

/// A window stream exists only while a local command is being prepared or
/// executed. It has no audio input, disk writer, or network transport.
@MainActor final class WindowFeed {
    enum Purpose:Equatable {
        case text(Int),feedback,tracking
        var edge:Int {if case .text(let edge)=self {return edge};return 640}
        var fps:Int32 {switch self {case .tracking:return 30;case .feedback:return 15;case .text:return 8}}
    }
    private let capture:Capture
    #if LOCAL_TESTS
    var simulated:((VideoSink)->Void)?
    #endif
    let text=TextFlights()
    var maxFPS:Int32=30
    weak var archive:ScreenMemory?
    private var archivedAt=0.0
    func recentFrame(in scene:Scene)->VideoSink.Frame? {scope==WindowScope(scene) ? latest:nil}
    private var generation=UUID()
    private var worker:Task<Void,Never>?,watchdog:Task<Void,Never>?
    private var sink:VideoSink?
    private var scope:WindowScope?
    private var purpose:Purpose?
    private var latest:VideoSink.Frame?
    private(set) var frames=0
    var revision:Int {sink?.revision ?? 0}
    var running:Bool {sink != nil}
    init(_ capture:Capture) {self.capture=capture}
    func stop() {
        generation=UUID()
        sink?.writer.finish()
        worker?.cancel();watchdog?.cancel()
        sink=nil;worker=nil;watchdog=nil;scope=nil;purpose=nil;latest=nil
        text.clear()
    }
    func start(_ scene:Scene,_ use:Purpose,valid:@escaping @MainActor ()->Bool) {
        guard scene.id != nil,!scene.frame.isEmpty,valid() else {stop();return}
        let key=WindowScope(scene)
        if scope==key,purpose==use,worker != nil {return}
        stop()
        let token=generation,output=VideoSink(),source=capture
        scope=key;purpose=use;sink=output;frames=0
        watchdog=Task { [weak self] in
            while !Task.isCancelled {
                do {try await Task.sleep(for:.milliseconds(180))} catch {return}
                guard self?.generation==token else {return}
                if !valid() {self?.stop();return}
            }
        }
        worker=Task { [weak self] in
            do {
                try Task.checkCancellation()
                var stream:SCStream?
                #if LOCAL_TESTS
                let simulator=self?.simulated
                #else
                let simulator:((VideoSink)->Void)?=nil
                #endif
                if let simulator {simulator(output)}
                else {
                    let (filter,config)=try await source.source(scene,maxEdge:use.edge)
                    try Task.checkCancellation()
                    guard self?.generation==token,valid() else {throw CancellationError()}
                    config.minimumFrameInterval=CMTime(value:1,timescale:min(max(1,self?.maxFPS ?? 30),use.fps))
                    config.queueDepth=4
                    config.capturesAudio=false
                    let active=SCStream(filter:filter,configuration:config,delegate:output)
                    try active.addStreamOutput(output,type:.screen,sampleHandlerQueue:DispatchQueue(label:"lightdive.window.frames",qos:.userInitiated))
                    try await active.startCapture()
                    stream=active
                }
                for await frame in output.frames {
                    guard !Task.isCancelled,let self,self.generation==token else {break}
                    self.frames+=1
                    self.latest=frame
                    if let archive=self.archive,frame.time-self.archivedAt>=0.14,self.purpose != .tracking {
                        self.archivedAt=frame.time
                        let jpeg=await Task.detached(priority:.utility) {
                            frame.image().flatMap{try? ImageCodec.jpeg($0,quality:0.68)}
                        }.value
                        if let jpeg,!Task.isCancelled,self.generation==token {archive.add(jpeg,in:scene,at:frame.time)}
                    }
                    switch self.purpose {
                    case .tracking:self.latest=frame
                    case .text:
                        guard tick()-frame.time<0.45 else {continue}
                        let jpeg=await Task.detached(priority:.utility) {
                            guard let image=frame.image() else {return Data()}
                            return (try? ImageCodec.jpeg(image,quality:0.73)) ?? Data()
                        }.value
                        guard !jpeg.isEmpty,self.generation==token,!Task.isCancelled else {continue}
                        _=try? await self.text.read(jpeg,scene:scene,anticipating:true)
                        // At most one speculative recognition every 280 ms.
                        try? await Task.sleep(for:.milliseconds(280))
                    default:break
                    }
                }
                try? await stream?.stopCapture()
            } catch {
                // The independent single-window capture remains available.
            }
            if self?.generation==token {self?.stop()}
        }
    }
    func takeFrame(in scene:Scene)->VideoSink.Frame? {
        guard scope==WindowScope(scene),purpose == .tracking,let sample=latest else {return nil}
        latest=nil
        return tick()-sample.time<0.12 ? sample:nil
    }
    func waitForUpdate(in scene:Scene,upTo ms:Int) async throws {
        let until=tick()+Double(ms)/1000,initial=revision
        guard let sink,scope==WindowScope(scene) else {try await Task.sleep(for:.milliseconds(ms));return}
        while self.sink===sink,sink.revision==initial,tick()<until {
            try await Task.sleep(for:.milliseconds(min(8,max(1,Int((until-tick())*1000)))))
        }
    }
}
