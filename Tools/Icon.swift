import AppKit

func draw(_ points:Int,_ scale:Int) throws {
    let n=points*scale
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx=NSGraphicsContext(bitmapImageRep:rep)!
    NSGraphicsContext.current=ctx
    ctx.cgContext.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
    let r=CGRect(x:78,y:85,width:868,height:868)
    let mask=NSBezierPath(roundedRect:r,xRadius:218,yRadius:218)
    NSGraphicsContext.saveGraphicsState()
    let shadow=NSShadow();shadow.shadowOffset=NSSize(width:0,height:-17);shadow.shadowBlurRadius=30;shadow.shadowColor=NSColor.black.withAlphaComponent(0.24);shadow.set()
    NSColor.black.setFill();mask.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting:NSColor(srgbRed:0.68,green:0.60,blue:1,alpha:1),ending:NSColor(srgbRed:0.28,green:0.18,blue:0.83,alpha:1))!.draw(in:mask,angle:-55)
    NSColor.white.withAlphaComponent(0.25).setStroke();mask.lineWidth=6;mask.stroke()
    let arrow=NSBezierPath()
    arrow.move(to:CGPoint(x:293,y:763))
    for v in [(616,441),(480,441),(561,261),(473,222),(387,403),(293,310)] {arrow.line(to:CGPoint(x:v.0,y:v.1))}
    arrow.close()
    NSColor.white.setFill();NSColor.white.setStroke();arrow.lineJoinStyle = .round;arrow.lineWidth=32;arrow.fill();arrow.stroke()
    let star=NSBezierPath()
    star.move(to:CGPoint(x:668,y:830))
    star.curve(to:CGPoint(x:830,y:663),controlPoint1:CGPoint(x:696,y:694),controlPoint2:CGPoint(x:699,y:692))
    star.curve(to:CGPoint(x:668,y:496),controlPoint1:CGPoint(x:704,y:636),controlPoint2:CGPoint(x:697,y:628))
    star.curve(to:CGPoint(x:506,y:663),controlPoint1:CGPoint(x:640,y:631),controlPoint2:CGPoint(x:639,y:635))
    star.curve(to:CGPoint(x:668,y:830),controlPoint1:CGPoint(x:638,y:691),controlPoint2:CGPoint(x:642,y:694))
    star.close()
    NSColor(srgbRed:0.46,green:0.99,blue:0.84,alpha:1).set()
    star.fill();star.lineJoinStyle = .round;star.lineWidth=23;star.stroke()
    ctx.flushGraphics();NSGraphicsContext.restoreGraphicsState()
    let suffix=scale==2 ? "@2x" : ""
    try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/LightCue.iconset/icon_\(points)x\(points)\(suffix).png"))
}
for size in [16,32,128,256,512] {for factor in [1,2] {try draw(size,factor)}}
