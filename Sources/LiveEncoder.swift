import VideoToolbox
import CoreGraphics
import ImageIO
import Foundation

/// One serial encoder per shared display. ScreenCaptureKit buffers go directly
/// into VideoToolbox. The test generator uses the same encoder.
final class LiveEncoder:@unchecked Sendable {
    private var session:VTCompressionSession?
    private var size=CGSize.zero
    private var number:Int64=0
    deinit {if let session {VTCompressionSessionInvalidate(session)}}
    private func configure(_ width:Int,_ height:Int)throws {
        if let session {VTCompressionSessionInvalidate(session)}
        session=nil
        let result=VTCompressionSessionCreate(allocator:kCFAllocatorDefault,width:Int32(width),height:Int32(height),
            codecType:kCMVideoCodecType_H264,encoderSpecification:nil,imageBufferAttributes:nil,
            compressedDataAllocator:nil,outputCallback:nil,refcon:nil,compressionSessionOut:&session)
        guard result==noErr,let session else {throw Problem("无法创建 H.264 编码器。")}
        let settings:[CFString:Any]=[
            kVTCompressionPropertyKey_RealTime:true,
            kVTCompressionPropertyKey_AllowFrameReordering:false,
            kVTCompressionPropertyKey_ProfileLevel:kVTProfileLevel_H264_Baseline_AutoLevel,
            kVTCompressionPropertyKey_AverageBitRate:2_500_000,
            kVTCompressionPropertyKey_MaxKeyFrameInterval:18,
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration:2
        ]
        guard VTSessionSetProperties(session,propertyDictionary:settings as CFDictionary)==noErr,
              VTCompressionSessionPrepareToEncodeFrames(session)==noErr else {throw Problem("无法设置 H.264 编码器。")}
        size=CGSize(width:width,height:height)
    }
    func encode(_ frame:VideoSink.Frame,key:Bool)throws->Data {
        let buffer=frame.buffer,w=CVPixelBufferGetWidth(buffer),h=CVPixelBufferGetHeight(buffer)
        if size != CGSize(width:w,height:h) {try configure(w,h)}
        guard let session else {throw Problem("编码器未准备好。")}
        let time=CMTime(seconds:ProcessInfo.processInfo.systemUptime,preferredTimescale:90000)
        let props=key || number==0 ? [kVTEncodeFrameOptionKey_ForceKeyFrame:true] as CFDictionary:nil
        number+=1
        final class Output:@unchecked Sendable {var data:Data?}
        let result=Output()
        let status=VTCompressionSessionEncodeFrame(session,imageBuffer:buffer,presentationTimeStamp:time,duration:.invalid,
            frameProperties:props,infoFlagsOut:nil) { status,_,sample in
            if status==noErr,let sample {result.data=Self.annexB(sample)}
        }
        guard status==noErr,VTCompressionSessionCompleteFrames(session,untilPresentationTimeStamp:.invalid)==noErr else {
            throw Problem("屏幕视频编码失败。")
        }
        return result.data ?? Data()
    }
    private static func annexB(_ sample:CMSampleBuffer)->Data? {
        guard let format=sample.formatDescription,let block=sample.dataBuffer else {return nil}
        let start=Data([0,0,0,1])
        var output=Data(),prefix:Int32=0,count=0
        guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,parameterSetIndex:0,parameterSetPointerOut:nil,
            parameterSetSizeOut:nil,parameterSetCountOut:&count,nalUnitHeaderLengthOut:&prefix)==noErr,
            (1...4).contains(prefix) else {return nil}
        let flags=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[CFString:Any]]
        if flags?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true {
            for i in 0..<count {
                var buf:UnsafePointer<UInt8>?,length=0
                guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,parameterSetIndex:i,parameterSetPointerOut:&buf,
                    parameterSetSizeOut:&length,parameterSetCountOut:nil,nalUnitHeaderLengthOut:nil)==noErr,let buf else {return nil}
                output.append(start);output.append(buf,count:length)
            }
        }
        let n=CMBlockBufferGetDataLength(block)
        var data=Data(count:n)
        guard n>0,data.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:n,destination:$0.baseAddress!) })==noErr else {return nil}
        var offset=0
        while offset+Int(prefix)<=n {
            var length=0
            for _ in 0..<prefix {length=(length<<8)+Int(data[offset]);offset+=1}
            guard length>0,offset+length<=n else {return nil}
            output.append(start);output.append(data[offset..<(offset+length)])
            offset+=length
        }
        return offset==n ? output:nil
    }
    static func sample(_ jpeg:Data)throws->VideoSink.Frame {
        var buffer:CVPixelBuffer?
        guard let source=CGImageSourceCreateWithData(jpeg as CFData,nil),let img=CGImageSourceCreateImageAtIndex(source,0,nil),
              CVPixelBufferCreate(nil,img.width,img.height,kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey:[:] as NSDictionary] as CFDictionary,&buffer)==noErr,let buffer else {throw Problem("Test frame missing")}
        CVPixelBufferLockBaseAddress(buffer,[])
        defer {CVPixelBufferUnlockBaseAddress(buffer,[])}
        guard let ctx=CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:img.width,height:img.height,bitsPerComponent:8,
            bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),space:CGColorSpaceCreateDeviceRGB(),
            bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue|CGImageAlphaInfo.premultipliedFirst.rawValue) else {throw Problem("Test frame missing")}
        ctx.draw(img,in:CGRect(x:0,y:0,width:img.width,height:img.height))
        return VideoSink.Frame(buffer:buffer,time:tick())
    }
}
