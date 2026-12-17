import AVFoundation
import Foundation

final class PCMEncoder {
    private let step:Double
    private let taps=24
    private let phases=128
    private var response=[Float]()
    private var history=[Float](repeating:0,count:24)
    private var cursor=0.0
    init(_ input:AVAudioFormat,rate:Double=24000)throws {
        guard input.channelCount>0,input.sampleRate>0,input.commonFormat == .pcmFormatFloat32 else {
            throw Problem("无法转换麦克风格式。")
        }
        step=input.sampleRate/rate
        let cutoff=0.93*min(1,1/step)
        for phase in 0..<phases {
            var row=[Double]()
            for i in 0..<taps {
                let x=Double(i)-Double(taps/2-1)-Double(phase)/Double(phases)
                let w=0.5+0.5*cos(Double.pi*x/Double(taps/2))
                row.append(w*(abs(x)<1e-10 ? cutoff : sin(Double.pi*x*cutoff)/(Double.pi*x)))
            }
            let sum=row.reduce(0,+)
            response.append(contentsOf:row.map{Float($0/sum)})
        }
    }
    func encode(_ input:AVAudioPCMBuffer)->Data? {
        guard let samples=input.floatChannelData?[0] else {return nil}
        let count=Int(input.frameLength),stride=input.stride
        var data=history
        data.reserveCapacity(history.count+count)
        for i in 0..<count {data.append(samples[i*stride])}
        var encoded=[Int16]()
        encoded.reserveCapacity(Int(ceil(Double(count)/step))+1)
        while cursor<Double(count) {
            let index=Int(cursor)
            let offset=min(phases-1,Int((cursor-Double(index))*Double(phases)))*taps
            var value:Float=0
            for j in 0..<taps {value+=data[index+j]*response[offset+j]}
            let scaled=max(-1,min(1,value.isFinite ? value : 0))*32767
            encoded.append(Int16(scaled.rounded()).littleEndian)
            cursor+=step
        }
        cursor-=Double(count)
        history=Array(data.suffix(taps))
        return encoded.withUnsafeBytes{Data($0)}
    }
}

