import AppKit
import ImageIO

struct ViewChange {
    var first=350,quiet=150,limit=1500
    var last:Int?
    var moving=[Int:Int]()
    mutating func observe(_ changed:Set<Int>,at ms:Int)->Bool {
        for tile in changed {moving[tile,default:0]+=1}
        if changed.contains(where:{moving[$0,default:0]<=3}) {last=ms}
        if ms>=limit {return true}
        if let last {return ms-last>=quiet}
        return ms>=first
    }
}

extension PixelFrame {
    func differences(_ other:PixelFrame)->Set<Int> {
        if width != other.width || height != other.height {return [-1]}
        var tiles=Set<Int>()
        for y in stride(from:0,to:height,by:2) {
            for x in stride(from:0,to:width,by:2) {
                let o=(y*width+x)*4
                let d=abs(Int(pixels[o])-Int(other.pixels[o]))+abs(Int(pixels[o+1])-Int(other.pixels[o+1]))+abs(Int(pixels[o+2])-Int(other.pixels[o+2]))
                if d>96 {tiles.insert((y/12)*(width+11)/12+x/12)}
            }
        }
        return tiles
    }
    func drifted(_ other:PixelFrame,x:Double,y:Double)->Bool {
        guard width==other.width,height==other.height else {return true}
        let cx=Int(x*Double(width)/1000),cy=Int(y*Double(height)/1000)
        var n=0,changed=0
        for row in max(0,cy-9)..<min(height,cy+10) {
            for col in max(0,cx-13)..<min(width,cx+14) {
                let o=(row*width+col)*4
                n+=1
                if (0...2).contains(where:{abs(Int(pixels[o+$0])-Int(other.pixels[o+$0]))>38}) {changed+=1}
            }
        }
        return n==0 || changed*100>n*12
    }
}

struct ScreenRegion {
    var rect=CGRect(x:0,y:0,width:1000,height:1000)
    func map(_ step:DesktopStep)->DesktopStep {
        var s=step
        s.x=step.x.map{rect.minX+$0*rect.width/1000}
        s.y=step.y.map{rect.minY+$0*rect.height/1000}
        s.x2=step.x2.map{rect.minX+$0*rect.width/1000}
        s.y2=step.y2.map{rect.minY+$0*rect.height/1000}
        s.points=step.points?.compactMap {p in
            guard p.count==2 else {return nil}
            return [rect.minX+p[0]*rect.width/1000,rect.minY+p[1]*rect.height/1000]
        }
        return s
    }
    func extract(_ data:Data)throws->Data {
        if rect==ScreenRegion().rect {return data}
        guard let src=CGImageSourceCreateWithData(data as CFData,nil),let image=CGImageSourceCreateImageAtIndex(src,0,nil),
              let crop=image.cropping(to:rect.applying(CGAffineTransform(scaleX:Double(image.width)/1000,y:Double(image.height)/1000)).integral)
        else {throw Problem("无法放大目标。")}
        return try ImageCodec.jpeg(crop,quality:0.9)
    }
    static func near(_ x:Double,_ y:Double)->Self {
        Self(rect:CGRect(x:min(750,max(0,x-125)),y:min(650,max(0,y-175)),width:250,height:350))
    }
}

// Images are scoped to this session and to a specific application/window pair.
// Rolling frames expire even when no further screen events are received.
@MainActor final class ScreenMemory {
    struct Page {
        let scope:WindowScope
        let image:Data
        let stamp:Double
        let thumbnail:PixelFrame
    }
    private(set) var frames=[Page](),pages=[Page]()
    private var expiry:Task<Void,Never>?
    private let budget:Int
    init(budget:Int=96<<20) {self.budget=budget}
    func clear() {expiry?.cancel();expiry=nil;frames=[];pages=[]}
    func expire(_ now:Double=tick()) {
        frames.removeAll{now-$0.stamp>=20}
        pages.removeAll{now-$0.stamp>=1800}
    }
    func add(_ data:Data,in scene:Scene,at now:Double=tick(),stable:Bool=false) {
        expire(now)
        guard let thumb=PixelFrame(data,edge:128) else {return}
        let scope=WindowScope(scene)
        let p=Page(scope:scope,image:data,stamp:now,thumbnail:thumb)
        let same=frames.last.map{$0.scope==scope && !thumb.changed(from:$0.thumbnail)} ?? false
        if !same {frames.append(p)}
        if stable || (same && now-(frames.last?.stamp ?? now)>=0.7) {
            if pages.last.map({$0.scope != scope || thumb.changed(from:$0.thumbnail)}) ?? true {pages.append(p)}
        }
        while pages.count>40 {pages.removeFirst()}
        func cost(_ list:[Page])->Int {list.reduce(0){$0+$1.image.count+$1.thumbnail.pixels.count}}
        while cost(frames)+cost(pages)>budget {
            if pages.isEmpty {if frames.isEmpty {break};frames.removeFirst()} else {pages.removeFirst()}
        }
        if expiry==nil {
            expiry=Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for:.seconds(1))
                    guard !Task.isCancelled,let self else {return}
                    self.expire()
                    if self.frames.isEmpty && self.pages.isEmpty {self.expiry=nil;return}
                }
            }
        }
    }
    func recent(_ s:Scene,stable:Bool=false)->[Page] {
        expire()
        return (stable ? pages:frames).reversed().filter{$0.scope==WindowScope(s)}
    }
    func past(_ s:Scene,_ n:Int)->Page? {
        let list=recent(s)
        let i=max(1,n)-1
        if list.indices.contains(i) {return list[i]}
        let older=recent(s,stable:true)
        return older.indices.contains(i) ? older[i]:nil
    }
}

@MainActor extension Device {
    func afterInput(_ s:Scene,baseline:Data,timing:ViewChange=ViewChange(),interrupted:()->Bool={false}) async throws->Bool {
        let start=tick()
        guard var prev=PixelFrame(baseline,edge:192) else {return false}
        var wait=timing
        var lastRevision=feed?.revision
        while valid(s) && !interrupted() {
            try Task.checkCancellation()
            try await waitForView(s,feed?.running == true ? 60:45)
            guard valid(s) else {return true}
            let pixels:PixelFrame?
            if let sample=feed?.recentFrame(in:s) {
                if lastRevision==feed?.revision && (sample.time<start || wait.last != nil) {
                    if wait.observe([],at:millis(start)) {return wait.last != nil}
                    continue
                }
                lastRevision=feed?.revision
                pixels=await Task.detached {
                    guard let image=sample.image(),let jpeg=try? ImageCodec.jpeg(image,quality:0.73) else {return nil as PixelFrame?}
                    return PixelFrame(jpeg,edge:192)
                }.value
            } else {
                guard let bytes=try? await grab(s,maxEdge:384) else {try Task.checkCancellation();return false}
                pixels=PixelFrame(bytes,edge:192)
            }
            let diff=pixels.map{$0.differences(prev)} ?? []
            if let pixels {prev=pixels}
            if wait.observe(diff,at:millis(start)) {return wait.last != nil}
        }
        return true
    }
}

struct SavedExchange:Codable {
    var date:Date
    var request:String
    var answer:String
    var connection:UUID
    static let store="online.userHistory"
    static func read(_ prefs:UserDefaults)->[Self] {
        guard let d=prefs.data(forKey:store),let items=try? JSONDecoder().decode([Self].self,from:d) else {return []}
        let days=max(1,min(90,OnlineSettings.load(prefs).behavior.historyDays))
        let keep=items.filter{Date().timeIntervalSince($0.date)<Double(days)*86400}
        if keep.count != items.count {prefs.set(try? JSONEncoder().encode(keep),forKey:store)}
        return keep
    }
    static func add(_ turn:Turn,_ config:OnlineSettings,_ prefs:UserDefaults) {
        guard config.enabled,config.remember,let id=config.selected else {return}
        let entry=Self(date:Date(),request:turn.user.clipped(1000),answer:turn.assistant.clipped(1500),connection:id)
        let data=try? JSONEncoder().encode(Array((read(prefs)+[entry]).suffix(200)))
        prefs.set(data,forKey:store)
    }
    static func range(_ a:String,_ b:String,_ config:OnlineSettings,_ prefs:UserDefaults)->String {
        guard config.remember else {return "历史问答保存已关闭"}
        let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.dateFormat="yyyy-MM-dd"
        return read(prefs).filter {item in
            let day=f.string(from:item.date)
            return item.connection==config.selected && (a.isEmpty || day>=a) && (b.isEmpty || day<=b)
        }.suffix(20).map{f.string(from:$0.date)+" "+$0.request+" → "+$0.answer}.joined(separator:"\n").clipped(5000)
    }
}
