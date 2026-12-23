import AppKit
let dir=URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
func fill(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat) -> NSColor {
    NSColor(srgbRed:r,green:g,blue:b,alpha:1)
}
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels=size*scale
        let image=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:image)
        let t=CGFloat(pixels)/1024
        NSGraphicsContext.current!.cgContext.scaleBy(x:t,y:t)
        let tile=NSBezierPath(roundedRect:NSRect(x:92,y:92,width:840,height:840),xRadius:191,yRadius:191)
        let shadow=NSShadow(); shadow.shadowColor=NSColor.black.withAlphaComponent(0.32); shadow.shadowOffset=NSSize(width:0,height:-11); shadow.shadowBlurRadius=23
        NSGraphicsContext.saveGraphicsState()
        shadow.set(); fill(0.08,0.13,0.19).setFill(); tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting:fill(0.16,0.22,0.29),ending:fill(0.025,0.045,0.11))!.draw(in:tile,angle:-90)
        tile.addClip()
        fill(0.01,0.025,0.05).setFill()
        NSBezierPath(roundedRect:.init(x:314,y:769,width:396,height:260),xRadius:75,yRadius:75).fill()
        fill(0.21,0.31,0.39).setFill()
        NSBezierPath(ovalIn:.init(x:496,y:836,width:32,height:32)).fill()
        let colors=[fill(0.39,0.79,0.93),fill(0.57,1,0.82),fill(0.77,1,0.90),fill(0.57,1,0.82),fill(0.39,0.79,0.93)]
        for (i,h) in [130,292,412,258,130].enumerated() {
            colors[i].setFill()
            NSBezierPath(roundedRect:NSRect(x:234+i*120,y:468-h/2,width:76,height:h),xRadius:38,yRadius:38).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let fn="icon_\(size)x\(size)"+(scale==2 ? "@2x" : "")+".png"
        try image.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(fn))
    }
}
