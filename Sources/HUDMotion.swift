import AppKit

/// Use screen coordinates so moving or resizing the panel cannot feed back into the drag.
struct HUDMotion {
    private let start:CGPoint
    private let origin:CGPoint
    private let wave:Bool
    private(set) var moved = false

    init(mouse:CGPoint,frame:CGRect,wave:Bool) {
        start=mouse
        origin=CGPoint(x:frame.midX,y:frame.maxY)
        self.wave=wave
    }
    mutating func update(_ mouse:CGPoint)->CGPoint? {
        let x=mouse.x-start.x, y=mouse.y-start.y
        guard moved || x*x+y*y >= 16 else {return nil}
        moved=true
        return CGPoint(x:origin.x+x,y:origin.y+y)
    }
    var shouldClick:Bool {wave && !moved}

    static func frame(anchor:CGPoint,size:CGSize,visible:CGRect)->CGRect {
        let x=min(visible.maxX-size.width,max(visible.minX,round(anchor.x-size.width/2)))
        let y=min(visible.maxY-size.height,max(visible.minY,round(anchor.y-size.height)))
        return CGRect(x:max(visible.minX,x),y:max(visible.minY,y),width:size.width,height:size.height)
    }
}
