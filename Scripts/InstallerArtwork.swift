import AppKit

// Finder places the real app and the Applications link over this background.
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let version = CommandLine.arguments[2]
let minimum = CommandLine.arguments[3]
func color(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat) -> NSColor {
    NSColor(srgbRed:r,green:g,blue:b,alpha:1)
}
func centered(_ text:String,_ y:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight,_ tint:NSColor) {
    let attr:NSAttributedString = NSAttributedString(string:text,attributes:[
        .font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:tint
    ])
    attr.draw(at:NSPoint(x:(600-attr.size().width)/2,y:y))
}
for scale in [1,2] {
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:600*scale,pixelsHigh:352*scale,bitsPerSample:8,
                             samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
    NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(scale),y:CGFloat(scale))
    let ink=color(0.06,0.1,0.17),secondary=color(0.26,0.33,0.42)
    NSGradient(starting:color(0.90,0.99,0.97),ending:color(0.94,0.93,1))!.draw(in:NSRect(x:0,y:0,width:600,height:352),angle:-32)
    ink.setFill()
    NSBezierPath(roundedRect:NSRect(x:223,y:323,width:154,height:50),xRadius:17,yRadius:17).fill()
    for (i,h) in [6,12,19,11,6].enumerated() {
        color(0.5,0.96,0.84).setFill()
        NSBezierPath(roundedRect:NSRect(x:CGFloat(282+i*8),y:338-CGFloat(h)/2,width:4,height:CGFloat(h)),xRadius:2,yRadius:2).fill()
    }
    centered("安装 NestIsland",274,25,.bold,ink)
    centered("将左侧应用拖到右侧的「应用程序」文件夹",246,14,.regular,secondary)
    let arrow=NSBezierPath()
    arrow.move(to:.init(x:270,y:163));arrow.line(to:.init(x:330,y:163))
    arrow.move(to:.init(x:318,y:175));arrow.line(to:.init(x:330,y:163));arrow.line(to:.init(x:318,y:151))
    arrow.lineWidth=3.6;arrow.lineCapStyle = .round;arrow.lineJoinStyle = .round
    color(0.08,0.53,0.47).setStroke();arrow.stroke()
    centered("v\(version)    ·    macOS \(minimum)+    ·    Apple Silicon  /  Intel",24,12,.medium,secondary)
    NSGraphicsContext.restoreGraphicsState()
    let name=scale==1 ? "install.png" : "install@2x.png"
    try rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name))
}
