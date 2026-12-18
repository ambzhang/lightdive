import Foundation
import CoreGraphics
import ImageIO

/// Sample only the requested window. A thumbnail is evidence of a visual
/// transition, never a delivery receipt or a reason to replay input.
struct PixelFrame {
    let width:Int, height:Int
    let pixels:[UInt8]

    init?(_ data:Data,edge:Int) {
        guard let src=CGImageSourceCreateWithData(data as CFData,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(src,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceThumbnailMaxPixelSize:edge
              ] as CFDictionary) else {return nil}
        self.init(image)
    }

    init?(_ image:CGImage) {
        let w=image.width,h=image.height
        var bytes=[UInt8](repeating:0,count:w*h*4)
        let ok=bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx=CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return false}
            ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            return true
        }
        guard ok else {return nil}
        pixels=bytes;width=w;height=h
    }

    func changed(from previous:PixelFrame)->Bool {
        guard width==previous.width,height==previous.height else {return true}
        var differences=0
        for offset in stride(from:0,to:pixels.count,by:4) {
            if (0..<3).contains(where:{abs(Int(pixels[offset+$0])-Int(previous.pixels[offset+$0]))>22}) {
                differences+=1
                if differences>=max(2,width*height/1800) {return true}
            }
        }
        return false
    }

    // Connected components in a downsampled RGB buffer, in window coordinates.
    // A shape must contain its centre and have rounded corners.
    func circles(_ color:BallColor)->[LocalOption] {
        var active=[Bool](repeating:false,count:width*height)
        for i in active.indices {
            let offset=i*4
            let c=Int(pixels[offset+color.rawValue])
            active[i]=c>105 && c>Int(pixels[offset+(color.rawValue+1)%3])+48 && c>Int(pixels[offset+(color.rawValue+2)%3])+48
        }
        var queue=[Int](),results=[LocalOption]()
        for seed in active.indices where active[seed] {
            if Task.isCancelled {return []}
            queue.removeAll(keepingCapacity:true)
            active[seed]=false;queue.append(seed)
            var n=0,left=seed%width,right=left,top=seed/width,bottom=top
            while n<queue.count {
                let i=queue[n],x=i%width,y=i/width
                n+=1
                left=min(left,x);right=max(right,x);top=min(top,y);bottom=max(bottom,y)
                func visit(_ next:Int) {if active[next] {active[next]=false;queue.append(next)}}
                if x>0 {visit(i-1)}
                if x+1<width {visit(i+1)}
                if y>0 {visit(i-width)}
                if y+1<height {visit(i+width)}
            }
            let w=right-left+1,h=bottom-top+1
            guard min(w,h)>=5,abs(w-h)<=max(w,h)/4,n*100>=w*h*60,n*100<=w*h*92 else {continue}
            let cx=(left+right)/2,cy=(top+bottom)/2
            guard queue.contains(cy*width+cx) else {continue}
            results.append(.init(label:color.name,x:500*Double(left+right+1)/Double(width),
                                 y:500*Double(top+bottom+1)/Double(height)))
        }
        return LocalOption.ordered(results)
    }
}

enum BallColor:Int {
    case red,green,blue
    var name:String {["红球","绿球","蓝球"][rawValue]}
    init?(_ raw:String) {
        let word=raw.replacingOccurrences(of:"色",with:"").replacingOccurrences(of:"小",with:"")
        guard let color=[Self.red,.blue,.green].first(where:{$0.name==word}) else {return nil}
        self=color
    }
}

struct TrackPoint {
    var last:LocalOption
    var dx=0.0,dy=0.0
    mutating func advance(_ rows:[LocalOption])->LocalOption? {
        let predictedX=last.x+dx,predictedY=last.y+dy
        func distance(_ item:LocalOption)->Double {hypot(predictedX-item.x,predictedY-item.y)}
        guard let item=rows.min(by:{distance($0)<distance($1)}) else {return nil}
        dx=item.x-last.x;dy=item.y-last.y;last=item
        return item
    }
}

enum ContinuousCommand {
    case hold(KeyStroke,Double?), release(KeyStroke?), track(BallColor,Double)
    static func parse(_ input:String)->Self? {
        let line=Local.phrase(input).filter{!$0.isWhitespace}
        if ["松开","全部松开","松开所有按键","松开按键"].contains(line) {return .release(nil)}
        guard let m=QuickPlan.parts(#"^(按住|一直按住|长按|松开|放开|跟踪|追踪)(.+?)(?:([0-9.一二三四五六七八九十百两零]+)秒钟?)?$"#,line)
        else {return nil}
        var duration:Double?
        if !m[2].isEmpty {
            guard let n=Double(m[2]) ?? Double(NameSearch.digits(m[2]) ?? ""),n>0,n.isFinite else {return nil}
            duration=n
        }
        if ["跟踪","追踪"].contains(m[0]) {
            guard let color=BallColor(m[1]) else {return nil}
            return .track(color,duration ?? 5)
        }
        var word=m[1].replacingOccurrences(of:"方向键",with:"").replacingOccurrences(of:"方向",with:"")
        if word.hasSuffix("键"),word.count>1,KeyStroke.parse(word)==nil {word.removeLast()}
        if word.hasPrefix("向"),word.count==2 {word.removeFirst()}
        guard let key=KeyStroke.parse(word) else {return nil}
        if ["松开","放开"].contains(m[0]) {return .release(key)}
        return .hold(key,duration)
    }
}

struct ScreenCondition {
    let label:String
    let thenAction:String
    let otherwise:String?
    let wait:Bool
    init?(_ input:String) {
        guard let m=QuickPlan.parts(#"^(如果|当|等到|等)(?:屏幕上|页面上|窗口里)?(?:出现|看到|有|显示)[「“]?([^，,「」“”]+?)[」”]?(?:时|之后|后)?[，, ]*(?:就|再|然后)?((?:点击|点一下|双击|右击|选择|向下|向上|按下|输入|打开).+?)(?:[，, ]*否则[，, ]*(.+))?$"#,Local.phrase(input)) else {return nil}
        label=m[1];thenAction=m[2];otherwise=m[3].isEmpty ? nil:m[3];wait=m[0] != "如果"
    }
}
