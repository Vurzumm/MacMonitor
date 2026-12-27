import AppKit

let target = URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:target,withIntermediateDirectories:true)
for point in [16,32,128,256,512] {
    for scale in [1,2] {
        let side = point * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side,pixelsHigh:side,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep:rep)!
        NSGraphicsContext.current = ctx
        let f = CGFloat(side)/1024
        ctx.cgContext.scaleBy(x:f,y:f)
        let rect = NSRect(x:98,y:98,width:828,height:828)
        let tile = NSBezierPath(roundedRect:rect,xRadius:188,yRadius:188)
        let grad = NSGradient(colors:[
            NSColor(srgbRed:0.025,green:0.18,blue:0.60,alpha:1),
            NSColor(srgbRed:0.02,green:0.48,blue:0.96,alpha:1),
            NSColor(srgbRed:0.22,green:0.88,blue:0.95,alpha:1)])!
        grad.draw(in:tile,angle:62)
        NSColor.white.withAlphaComponent(0.35).setStroke()
        tile.lineWidth = 9; tile.stroke()
        let shield = NSBezierPath()
        shield.move(to:NSPoint(x:512,y:792))
        shield.line(to:NSPoint(x:754,y:688))
        shield.curve(to:NSPoint(x:512,y:220),controlPoint1:NSPoint(x:760,y:456),controlPoint2:NSPoint(x:730,y:337))
        shield.curve(to:NSPoint(x:270,y:688),controlPoint1:NSPoint(x:294,y:337),controlPoint2:NSPoint(x:264,y:456))
        shield.close()
        NSColor.white.withAlphaComponent(0.14).setFill(); shield.fill()
        NSColor.white.setStroke(); shield.lineWidth = 45; shield.lineJoinStyle = .round;shield.stroke()
        let line = NSBezierPath()
        line.move(to:NSPoint(x:228,y:513))
        for (x,y) in [(412,513),(477,640),(551,397),(612,513),(796,513)] {
            line.line(to:NSPoint(x:x,y:y))
        }
        line.lineWidth = 45; line.lineCapStyle = .round; line.lineJoinStyle = .round; line.stroke()
        ctx.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(point)x\(point)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using:.png,properties:[:])!.write(to:target.appendingPathComponent(name))
    }
}
