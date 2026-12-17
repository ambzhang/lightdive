import Foundation
import CoreGraphics
import ImageIO

/// Symbol names only apply to control lookup, never to a message, typed text or key binding.
enum ControlSymbol:String {
    case plus, minus
    var label:String {self == .plus ? "加号":"减号"}

    init?(_ name:String) {
        var s=name.folding(options:[.caseInsensitive,.widthInsensitive],locale:nil)
            .filter{!$0.isWhitespace}
        if let suffix=["按钮","按鈕","图标","圖標","圖示","键"].first(where:s.hasSuffix) {
            s.removeLast(suffix.count)
        }
        switch s {
        case "+","➕","加号","加號","加好","加号按","plus":self = .plus
        case "-","−","–","➖","减号","減號","减好","减号按","minus":self = .minus
        default:return nil
        }
    }

    /// Compare complete accessibility attributes, not substrings such as C++ or zoom-in help text.
    func matches(_ value:String)->Bool {
        if ControlSymbol(value)==self {return true}
        let key=value.trimmingCharacters(in:.whitespacesAndNewlines)
            .lowercased().trimmingCharacters(in:CharacterSet(charactersIn:".…"))
        switch self {
        case .plus:return ["添加","新增","添加按钮","add","add button","nsaddtemplate","plus.circle","plus.circle.fill","plus.square","plus.square.fill"].contains(key)
        case .minus:return ["移除","减少","移除按钮","remove","remove button","nsremovetemplate","minus.circle","minus.circle.fill","minus.square","minus.square.fill"].contains(key)
        }
    }

    /// Match isolated horizontal strokes, then check the perpendicular arm and the clear
    /// space in all four quadrants. Never assume a fixed window origin, scale or colour.
    func options(in image:Data)->[LocalOption] {
        guard let src=CGImageSourceCreateWithData(image as CFData,nil),
              let cg=CGImageSourceCreateImageAtIndex(src,0,nil) else {return []}
        let w=cg.width,h=cg.height
        guard w>=9,h>=9,let context=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
            let data=context.data else {return []}
        context.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
        return withExtendedLifetime(context) { scan(data.assumingMemoryBound(to:UInt8.self),w,h) }
    }

    private func scan(_ p:UnsafePointer<UInt8>,_ w:Int,_ h:Int)->[LocalOption] {
        var hits=[LocalOption]()
        // A run begins at an edge. Estimate its own foreground and background so that
        // light and dark themes, faint outlines and JPEG anti-aliasing work identically.
        for y in 3..<(h-3) {
            if y%32==0 && Task.isCancelled {return []}
            let row=p+y*w
            for x in 3..<(w-5) where abs(Int(row[x])-Int(row[x-1]))>=18 {
                let bg=Int(row[x-2]),delta=Int(row[x+2])-bg
                guard abs(delta)>=36,abs(Int(row[x-3])-bg)<18 else {continue}
                let sign=delta>0 ? 1 : -1
                let threshold=max(18,abs(delta)*2/5)
                let start=sign*(Int(row[x])-bg)>=threshold ? x:x+1
                guard sign*(Int(row[start-1])-bg)<threshold else {continue}
                var end=start
                while end<min(w-2,start+52),sign*(Int(row[end])-bg)>=threshold {end+=1}
                let width=end-start
                guard (7...48).contains(width),abs(Int(row[end+1])-bg)<max(20,abs(delta)/4) else {continue}
                let cx=(start+end-1)/2
                guard y>=width/2+2,y+width/2+2<h,start>=2,end+2<w else {continue}
                func ink(_ i:Int,_ j:Int)->Bool {sign*(Int(p[j*w+i])-bg)>=threshold}
                // Measure thickness away from the junction. Visit only the strongest
                // scanline(s) inside a stroke, then collapse adjacent detections.
                let probe=start+width/4
                var top=y,bottom=y
                let limit=max(2,width/4)
                while top>y-limit && ink(probe,top-1) {top-=1}
                while bottom<y+limit && ink(probe,bottom+1) {bottom+=1}
                let thick=bottom-top+1,cy=(top+bottom)/2
                guard thick<=limit,abs(cy-y)<=1,cy>=width/2+2,cy+width/2+2<h else {continue}
                guard ink(cx,cy),ink(end-1-width/4,cy) else {continue}
                let gap=max(2,width/6)
                guard start>=gap,end+gap<=w else {continue}
                let radius=width/2
                let margin=max(2,width/5)
                guard cy>=radius+margin,cy+radius+margin<h else {continue}
                // Test arm length, symmetry and stroke width before examining the full patch.
                let spine=(cx...cx+1).first { i in
                    ink(i,cy-radius*2/3) && ink(i,cy+radius*2/3)
                }
                guard (spine != nil)==(self == .plus) else {continue}
                var left=cx,right=cx
                if let spine {
                    left=spine;right=spine
                    let testY=cy-max(2,radius*2/3)
                    while left>start && ink(left-1,testY) {left-=1}
                    while right<end-1 && ink(right+1,testY) {right+=1}
                    guard right-left+1<=limit,abs(left+right-(start+end-1))<=2,
                          abs(right-left+1-thick)<=max(1,width/9) else {continue}
                }
                var extra=0,missing=0
                let tolerance=max(1,thick/2)
                patch: for j in (cy-radius-margin)...(cy+radius+margin) {
                    for i in (start-gap)..<(end+gap) {
                        let horizontal=(top...bottom).contains(j) && i>=start && i<end
                        let vertical=spine != nil && i>=left && i<=right && abs(j-cy)<=radius
                        if ink(i,j) {
                            if !horizontal && !vertical {extra+=1}
                        } else if (horizontal && i>=start+tolerance && i<end-tolerance)
                                   || (vertical && abs(j-cy)<=radius-tolerance) {missing+=1}
                        if extra>max(2,width*thick/4) || missing>max(1,width*thick/8) {break patch}
                    }
                }
                guard extra<=max(2,width*thick/4),missing<=max(1,width*thick/8) else {continue}
                let px=Double(start+end)/2,py=Double(top+bottom+1)/2
                if hits.contains(where:{abs($0.x*Double(w)/1000-px)<3 && abs($0.y*Double(h)/1000-py)<3}) {continue}
                hits.append(LocalOption(label:label,x:px*1000/Double(w),y:py*1000/Double(h)))
            }
        }
        return LocalOption.ordered(hits)
    }
}
