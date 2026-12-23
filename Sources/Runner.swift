import SwiftUI
import ImageIO

// Persisted identifiers "cat" and "rabbit" also cover pre-0.2.3 selections.
enum RunnerStyle: String, CaseIterable {
    case cat, rabbit, shiba, corgi, fox, bars

    var title:String {
        switch self {
        case .cat: return "经典猫"
        case .rabbit: return "兔子"
        case .shiba: return "柴犬"
        case .corgi: return "柯基"
        case .fox: return "狐狸"
        case .bars: return "负载条"
        }
    }
    var folder:String? {
        switch self {
        case .cat: return "classic-cat"
        case .rabbit: return "rabbit"
        case .shiba: return "shiba-inu"
        case .corgi: return "welsh-corgi"
        case .fox: return "fox"
        case .bars: return nil
        }
    }
    var frames:[CGImage] { RunnerFrames.cache[self] ?? [] }
    var menuImage:NSImage? {
        guard let frame=frames.first else {
            return NSImage(systemSymbolName:"chart.bar.fill",accessibilityDescription:title)
        }
        let image=NSImage(cgImage:frame,size:CGSize(width:CGFloat(frame.width)/2,height:CGFloat(frame.height)/2))
        image.isTemplate=true
        return image
    }
}

enum RunnerFrames {
    // Original, unmodified monochrome frames by Takuto Nakamura (Kyome22).
    // Vendor/RunnerGallery contains the upstream revision, credits and Apache-2.0 license.
    static let cache:[RunnerStyle:[CGImage]]=Dictionary(uniqueKeysWithValues:RunnerStyle.allCases.map { ($0,read($0)) })
    private static func read(_ style:RunnerStyle) -> [CGImage] {
        guard let folder=style.folder,let base=Bundle.main.resourceURL else {return []}
        let dir=base.appendingPathComponent("RunnerGallery/runners/\(folder)/frames")
        guard let names=try? FileManager.default.contentsOfDirectory(atPath:dir.path) else {return []}
        let count=names.filter{$0.hasSuffix(".png")}.count
        guard (2...30).contains(count) else {return []}
        var frames=[CGImage]()
        for n in 0..<count {
            let url=dir.appendingPathComponent("\(folder)-frame-\(n).png")
            guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                  let frame=CGImageSourceCreateImageAtIndex(source,0,nil),
                  frame.height==36, frame.width<=66,
                  frames.first.map({$0.width==frame.width}) ?? true else {return []}
            frames.append(frame)
        }
        return frames
    }
}

// Render at two source pixels per point. Only the template alpha is animated.
final class PetView:NSView {
    private var selected:RunnerStyle?
    private let sprite=CALayer()
    private let stencil=CALayer()
    private var naturalSize=CGSize.zero
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        stencil.contentsScale=2
        sprite.backgroundColor=NSColor.white.cgColor
        sprite.mask=stencil
        layer?.addSublayer(sprite)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let x=((bounds.width-naturalSize.width).rounded())/2
        let y=((bounds.height-naturalSize.height).rounded())/2
        sprite.frame=CGRect(origin:CGPoint(x:x,y:y),size:naturalSize)
        stencil.frame=sprite.bounds
        CATransaction.commit()
    }
    func render(_ style:RunnerStyle, _ rate:Float) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if selected != style {
            selected=style
            let frames=style.frames
            stencil.removeAnimation(forKey:"run")
            stencil.contents=frames.first
            guard let first=frames.first else { return }
            naturalSize=CGSize(width:CGFloat(first.width)/2,height:CGFloat(first.height)/2)
            needsLayout=true
            let animation=CAKeyframeAnimation(keyPath:"contents")
            animation.values=frames
            animation.duration=0.10 * Double(frames.count)
            animation.repeatCount = .infinity
            animation.calculationMode = .discrete
            animation.isRemovedOnCompletion=false
            stencil.add(animation,forKey:"run")
        }
        guard sprite.speed != rate else {return}
        let now=CACurrentMediaTime()
        let local=sprite.convertTime(now,from:nil)
        sprite.beginTime=sprite.superlayer?.convertTime(now,from:nil) ?? now
        sprite.timeOffset=local
        sprite.speed=rate
    }
}

struct Pet:NSViewRepresentable {
    let style:RunnerStyle
    let rate:Float
    func makeNSView(context:Context) -> PetView { PetView(frame:NSRect(x:0,y:0,width:33,height:18)) }
    func updateNSView(_ v:PetView,context:Context) { v.render(style,rate) }
}

struct RunnerIcon:View {
    let style:RunnerStyle
    var body:some View {
        if let frame=style.frames.first {
            Image(decorative:frame,scale:2).renderingMode(.template).resizable().scaledToFit()
        } else { Image(systemName:"chart.bar.fill") }
    }
}

struct LoadIndicator:View {
    let style:RunnerStyle
    let rate:Float
    let usage:Double
    var body:some View {
        if style.frames.isEmpty {
            HStack(alignment:.bottom,spacing:2) {
                ForEach(0..<6,id:\.self) { i in
                    Capsule().fill(Double(i) < usage*6 ? mint : Color.white.opacity(0.28))
                        .frame(width:3,height:CGFloat(i)*2.5+4)
                }
            }
        } else {
            Pet(style:style,rate:rate).frame(width:33,height:18)
        }
    }
}
