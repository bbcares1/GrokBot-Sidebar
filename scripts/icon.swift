import AppKit

let url = URL(fileURLWithPath:CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let ctx = NSGraphicsContext(bitmapImageRep:rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x:CGFloat(pixels)/1024,y:CGFloat(pixels)/1024)
        let tile = NSBezierPath(roundedRect:NSRect(x:94,y:94,width:836,height:836),xRadius:192,yRadius:192)
        NSGradient(starting:NSColor(srgbRed:0.07,green:0.09,blue:0.17,alpha:1),ending:NSColor(srgbRed:0.20,green:0.25,blue:0.41,alpha:1))!.draw(in:tile,angle:75)
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect:NSRect(x:206,y:205,width:185,height:614),xRadius:90,yRadius:90).fill()
        for (y,color) in [(691,NSColor.systemYellow),(512,NSColor.systemTeal),(333,NSColor.systemPink)] {
            color.setFill()
            NSBezierPath(ovalIn:NSRect(x:242,y:y-56,width:112,height:112)).fill()
        }
        NSColor.white.setFill()
        NSBezierPath(roundedRect:NSRect(x:457,y:382,width:376,height:310),xRadius:131,yRadius:131).fill()
        let tail = NSBezierPath()
        tail.move(to:NSPoint(x:545,y:468))
        tail.line(to:NSPoint(x:510,y:307))
        tail.line(to:NSPoint(x:675,y:409))
        tail.close()
        tail.fill()
        NSColor(srgbRed:0.11,green:0.13,blue:0.24,alpha:1).setFill()
        for x in [562,681] { NSBezierPath(roundedRect:NSRect(x:x,y:480,width:51,height:104),xRadius:25,yRadius:25).fill() }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using:.png,properties:[:])!.write(to:url.appendingPathComponent(name))
    }
}
