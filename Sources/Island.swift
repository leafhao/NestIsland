import SwiftUI

struct Wings: Equatable {
    let left: CGFloat
    let right: CGFloat
    let caption:Bool
    init(percentage: Bool, indicator: Bool, music: Bool, shelf: Bool,mode:MusicMode = .standard) {
        caption=music && mode == .lyrics
        left = percentage && music ? 82 : (percentage || music ? 55 : 0)
        if caption {
            right=LyricLine.compactWidth + 22 + (indicator ? 34 : 0)
            return
        }
        let wave=music && mode == .wave
        right = indicator && wave ? 86 : (indicator || shelf || wave ? 55 : 0)
    }
    var empty: Bool { left == 0 && right == 0 }
    func idleFrame(mid:CGFloat, top:CGFloat, width:CGFloat, height:CGFloat) -> NSRect {
        NSRect(x:round(mid-width/2-left), y:top-height, width:ceil(width)+left+right, height:height)
    }
}

final class IslandState: ObservableObject {
    @Published var expanded = false
    @Published var powerEnabled = !UserDefaults.standard.bool(forKey:"disablePowerNotice")
    @Published var power:PowerReading?
    var hasNotice:Bool {banner != nil || (power != nil && !expanded)}
    var chartFrames=[ResourceKind:CGRect]()
    var rankTarget:ResourceKind?
    var dwell:DispatchWorkItem?
    @Published var ranking:ResourceKind?
    func stopRanking() {
        dwell?.cancel();dwell=nil
        rankTarget=nil
        if ranking != nil {ranking=nil}
    }
    @Published var showAudio=false {
        didSet { if oldValue && !showAudio && outputs.visible {outputs.close()} }
    }
    var openAudio:()->Void = {}
    func resetPages() {
        stopRanking()
        showDevice=false
        showAudio=false
    }
    @Published var podsEnabled = !UserDefaults.standard.bool(forKey:"disableAirPods")
    @Published var pods:PodsReading?
    let outputs=OutputPicker()
    @Published var showDevice=false {
        didSet { if oldValue && !showDevice && outputs.visible {outputs.close()} }
    }
    @Published var banner:PodsNotice?
    @Published var inlinePods:PodsNotice?
    var openDevice:()->Void = {}
    var pane:(String)->Void = {_ in}
    @Published var hoverSpeed = HoverSpeed(rawValue:UserDefaults.standard.string(forKey:"hoverSpeed") ?? "") ?? .natural
    @Published var tray = false
    @Published var targeting = false
    @Published var cutWidth:CGFloat = 185
    @Published var cutHeight:CGFloat = 32
    @Published var reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    var openWidth:CGFloat { max(460,cutWidth+274) }
    @Published var wings = Wings(percentage:true,indicator:true,music:false,shelf:false)
    var idleWidth:CGFloat { cutWidth+wings.left+wings.right }
    var openWing:CGFloat { (openWidth-cutWidth)/2 }
    // Keep the shelf and accessory pages full size. Idle overview only
    // reserves space for the resource cards and an optional audio route.
    func sectionHeight(for song:Song?) -> CGFloat {
        if tray || targeting || showDevice || showAudio {return 252}
        let extra:CGFloat=ranking==nil ? 0 : 52
        if let song {return (song.isMusic ? 252 : 208)+extra}
        return (pods?.device != nil || inlinePods != nil ? 168 : 126)+extra
    }
    var expand: () -> Void = {}
    var leave: () -> Void = {}
    var work: (Material?) -> Void = {_ in}
    var toggle: () -> Void = {}
    var openActivityMonitor: () -> Void = {}
    var togglePercentage: () -> Void = {}
    var settings: () -> Void = {}
    var selectMode:(MusicMode)->Void = {_ in}
}

struct Contour: Shape {
    func path(in r:CGRect) -> Path {
        let x=r.width, y=r.height, lip:CGFloat=9
        let b=min(25,y*0.43)
        var p=Path()
        p.move(to:.zero)
        p.addQuadCurve(to:.init(x:lip,y:lip),control:.init(x:lip,y:0))
        p.addLine(to:.init(x:lip,y:y-b))
        p.addQuadCurve(to:.init(x:lip+b,y:y),control:.init(x:lip,y:y))
        p.addLine(to:.init(x:x-lip-b,y:y))
        p.addQuadCurve(to:.init(x:x-lip,y:y-b),control:.init(x:x-lip,y:y))
        p.addLine(to:.init(x:x-lip,y:lip))
        p.addQuadCurve(to:.init(x:x,y:0),control:.init(x:x-lip,y:0))
        p.closeSubpath()
        return p
    }
}

// The chart and the display switch are sibling controls with separate hit areas.
private struct MonitorCard<Chart:View,Footer:View>:View {
    let title:String
    let value:String
    let tint:Color
    let open:()->Void
    let kind:ResourceKind
    let pressure:MemoryPressure?
    let state:IslandState
    @ViewBuilder let chart:()->Chart
    @ViewBuilder let footer:()->Footer
    // Select the property wrapper explicitly for Command Line Tools without SwiftUIMacros.
    private typealias HoverState = SwiftUI.State<Bool>
    @HoverState private var hovering=false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body:some View {
        VStack(spacing:0) {
            Button(action:open) {
                VStack(spacing:5) {
                    HStack(spacing:4) {
                        Text(pressure==nil ? title : "内存")
                        if let pressure {
                            Text(pressure.label).font(.system(size:10,weight:.semibold)).foregroundStyle(pressure.color)
                                .help("内存压力"+pressure.label)
                        }
                        Image(systemName:"arrow.up.right").font(.system(size:9,weight:.semibold))
                            .foregroundStyle(hovering ? tint : .white.opacity(0.52))
                        Spacer(minLength:2)
                        Text(value).foregroundStyle(tint).monospacedDigit()
                    }.lineLimit(1).minimumScaleFactor(0.85)
                    chart()
                }
                .padding(.horizontal,12).padding(.top,9).padding(.bottom,3)
                .contentShape(Rectangle())
            }
            .onHover {hovering=$0}
            .onGeometryChange(for:CGRect.self) {proxy in
                proxy.frame(in:.named("expandedIsland"))
            } action: {frame in
                state.chartFrames[kind]=frame
            }
            .accessibilityLabel("\(title)，打开活动监视器")
            .accessibilityValue(value+(pressure.map{"，内存压力"+$0.label} ?? ""))
            footer().padding(.horizontal,12).padding(.top,2).padding(.bottom,9)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:14))
        .background(tint.opacity(hovering ? 0.10 : 0),in:RoundedRectangle(cornerRadius:14))
        .animation(reduce ? nil : .easeOut(duration:0.13),value:hovering)
    }
}

struct Island:View {
    @ObservedObject var state:IslandState
    @ObservedObject var meter:Monitor
    @ObservedObject var shelf:Shelf
    @ObservedObject var player:Player
    private var sectionHeight:CGFloat {state.sectionHeight(for:player.song)}
    var body:some View {
        GeometryReader { geometry in
            let resizing=state.expanded && geometry.size.width >= state.openWidth-1 && geometry.size.height>=state.cutHeight+126
            let progress = resizing ? 1 : min(1,max(0,(geometry.size.height-state.cutHeight)/sectionHeight))
            let shift = (state.wings.right-state.wings.left)/2
            let spread = min(1,max(0,(geometry.size.width-state.idleWidth)/max(1,state.openWidth-state.idleWidth)))
            let reveal = min(1,max(0,(progress-0.28)/0.69))
            ZStack(alignment:.top) {
                if let reading=state.power,!state.expanded {
                    PowerBanner(reading:reading,cutHeight:state.cutHeight)
                        .frame(width:state.cutWidth+216).opacity(min(1,progress*7))
                        .onTapGesture {state.expand()}
                } else if let banner=state.banner {
                    PodsBanner(notice:banner,cutHeight:state.cutHeight,width:state.cutWidth+216,action:state.openDevice)
                        .frame(width:geometry.size.width,height:geometry.size.height,alignment:.top)
                        .opacity(min(1,progress*7))
                } else if progress < 0.30 {
                    compactBar
                        .offset(x:progress<0.015 ? 0 : shift*spread)
                        .opacity(min(1,max(0,(0.30-progress)/0.28)))
                        .allowsHitTesting(!state.expanded)
                }
                // Lay out the dashboard before its first visible frame, not mid-spring.
                if !state.hasNotice && (state.expanded || reveal > 0) {
                    expandedContent
                        .scaleEffect(0.90+0.10*reveal,anchor:.top)
                        .offset(x:-shift*(1-spread),y:-8*(1-reveal))
                        .opacity(reveal)
                        .allowsHitTesting(state.expanded && progress>0.8)
                        .accessibilityHidden(!state.expanded || progress<0.8)
                }
            }
            .frame(width:geometry.size.width,height:geometry.size.height,alignment:.top)
            .background(state.hasNotice || progress>0 || !state.wings.empty ? Color.black : Color.clear)
            .overlay(alignment:.bottom) {
                if !state.hasNotice && reveal>0 && progress<1 {
                    LinearGradient(colors:[.clear,.black],startPoint:.top,endPoint:.bottom)
                        .frame(height:min(54,(1-progress)*sectionHeight))
                        .allowsHitTesting(false)
                }
            }
            .clipShape(Contour())
        }
        .contentShape(Rectangle())
        .onDrop(of:Shelf.types,isTargeted:$state.targeting) { providers in
            state.tray = true; state.expand()
            return shelf.receive(providers)
        }
        .onChange(of:state.targeting) { _,on in
            if on { state.resetPages(); state.tray = true; state.expand() } else { state.leave() }
        }
        .buttonStyle(.plain).foregroundStyle(.white).preferredColorScheme(.dark)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .ignoresSafeArea()
    }
    // Keep the full layout at its final size while the window reveals it.
    var expandedContent:some View {
        VStack(spacing:0) {
            navigation
            VStack(spacing:0) {
                if state.targeting {
                    VStack(spacing:8) { Image(systemName:"tray.and.arrow.down.fill").font(.title); Text("松开即可暂存") }
                        .foregroundStyle(mint).frame(maxWidth:.infinity,maxHeight:.infinity)
                } else if state.tray { tray }
                else if state.showAudio {
                    OutputList(device:state.pods?.device,outputs:state.outputs,back:{state.showAudio=false},backLabel:"返回概览",settings:state.pane)
                }
                else if state.showDevice,let reading=state.pods,let device=reading.device {
                    PodsDetails(device:device,reading:reading,outputs:state.outputs,preview:player.demo,back:{state.showDevice=false},settings:state.pane)
                } else { dashboard }
            }.padding(.horizontal,30).padding(.top,4).padding(.bottom,18)
            .frame(width:state.openWidth,height:sectionHeight)
        }.frame(width:state.openWidth,height:state.cutHeight+sectionHeight)
            .coordinateSpace(name:"expandedIsland")
    }
    var navigation:some View {
        HStack(spacing:0) {
            HStack(spacing:3) {
                tab("概览",false)
                tab(shelf.items.isEmpty ? "暂存" : "暂存 \(shelf.items.count)",true)
            }.frame(width:state.openWing-30,alignment:.leading).padding(.leading,30)
            Color.clear.frame(width:state.cutWidth)
            HStack(spacing:8) {
                if let reading=state.power {
                    Label("\(reading.percent)%",systemImage:reading.symbol).foregroundStyle(mint).help(reading.label)
                } else {
                    Button { state.work(nil) } label: { Image(systemName:"checklist").frame(width:24,height:24) }
                        .help("按要求备齐材料").accessibilityLabel("备齐材料")
                }
                Button {state.openAudio()} label: {
                    Image(systemName:"speaker.wave.2.fill").frame(width:24,height:24)
                        .foregroundStyle(state.showAudio ? mint : .white.opacity(0.83))
                }.help("声音输出与音量").accessibilityLabel("声音输出与音量")
                Button { state.settings() } label: {
                    Image(systemName:"gearshape").font(.system(size:14)).frame(width:24,height:24)
                }.help("设置").accessibilityLabel("设置")
            }.frame(width:state.openWing-17).padding(.trailing,17)
        }.font(.system(size:12,weight:.medium)).foregroundStyle(.white.opacity(0.83)).frame(height:state.cutHeight)
    }
    var compactBar:some View {
        HStack(spacing:0) {
            HStack(spacing:6) {
                if player.song != nil {
                    cover(22).overlay(alignment:.bottomTrailing) {
                        if state.wings.caption && !shelf.items.isEmpty { shelfBadge }
                    }
                }
                if meter.percentage {Text(meter.cpu).font(.system(size:11,weight:.semibold,design:.rounded)).monospacedDigit().foregroundStyle(mint)}
            }.frame(width:state.wings.left).offset(x:4)
            Color.clear.frame(width:state.cutWidth)
            HStack(spacing:4) {
                if let song=player.song, player.compactMode == .lyrics, state.wings.caption {
                    caption(song,compact:true).frame(width:LyricLine.compactWidth,height:21).clipped()
                } else if let song=player.song,player.compactMode == .wave {
                    waveform(song,count:6).frame(width:27,height:17)
                }
                if meter.runner && !state.reduce {
                    LoadIndicator(style:meter.style,rate:meter.speed,usage:meter.history.last ?? 0).frame(width:33,height:18)
                } else if !state.wings.caption && !shelf.items.isEmpty && !(player.song != nil && player.compactMode == .wave) {
                    Label("\(shelf.items.count)",systemImage:"tray.fill").font(.caption)
                }
            }.overlay(alignment:.bottomTrailing) {
                if !state.wings.caption && !shelf.items.isEmpty && ((meter.runner && !state.reduce) || (player.song != nil && player.compactMode == .wave)) {
                    shelfBadge
                }
            }.frame(width:state.wings.right).offset(x:state.wings.caption ? -5 : 0)
        }.frame(height:state.cutHeight).contentShape(Rectangle()).onTapGesture { state.expand() }
    }
    var shelfBadge:some View {
        Text(String(shelf.items.count)).font(.system(size:8,weight:.bold)).foregroundStyle(.black)
            .padding(.horizontal,3).frame(height:12).background(mint,in:Capsule()).offset(x:6,y:2)
    }
    func tab(_ name:String,_ tray:Bool) -> some View {
        Button { state.resetPages();state.tray=tray } label: {
            Text(name).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(state.tray==tray ? Color.white : Color.white.opacity(0.64))
                .padding(.horizontal,7).frame(height:23)
                .background(state.tray==tray ? Color.white.opacity(0.14) : .clear,in:Capsule())
        }
    }
    @ViewBuilder func cover(_ size:CGFloat) -> some View {
        if let image = player.song?.cover { Image(nsImage:image).resizable().scaledToFill().frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:size*0.21)) }
        else { Image(systemName:player.song?.fallbackIcon ?? "music.note").foregroundStyle(lilac).frame(width:size,height:size).background(lilac.opacity(0.16),in:RoundedRectangle(cornerRadius:size*0.21)) }
    }
    func switchKnob(_ on:Bool) -> some View {
        Capsule().fill(on ? mint : Color.white.opacity(0.22))
            .overlay(alignment:on ? .trailing : .leading) {
                Circle().fill(on ? .black : .white).padding(2)
            }
            .frame(width:26,height:15)
            .animation(state.reduce ? nil : .easeOut(duration:0.16),value:on)
    }
    var dashboard:some View {
        VStack(spacing:8) {
            if let song=player.song {
                nowPlaying(song)
                if song.isMusic {modes}
            } else if state.pods?.device != nil || state.inlinePods != nil {
                idleAudio
            }
            HStack(spacing:10) {
                MonitorCard(title:"CPU",value:meter.cpu,tint:mint,open:state.openActivityMonitor,kind:.cpu,pressure:nil,state:state) {
                    GeometryReader { g in
                        HStack(alignment:.bottom,spacing:2) {
                            ForEach(0..<30,id:\.self) { i in
                                let j=i+meter.history.count-30
                                RoundedRectangle(cornerRadius:2).fill(j<0 ? .white.opacity(0.13) : mint).frame(height:j<0 ? 2 : max(2,g.size.height*meter.history[j]))
                            }
                        }.frame(maxHeight:.infinity,alignment:.bottom)
                    }
                } footer: {
                    Button { state.togglePercentage() } label: {
                        HStack { Text("收起时显示占比"); Spacer(); switchKnob(meter.percentage) }.contentShape(Rectangle())
                    }.foregroundStyle(.white.opacity(0.78)).accessibilityValue(meter.percentage ? "开" : "关")
                }
                let memory=meter.used.map { String(format:"%.1f / %.0f GiB",$0,meter.total) } ?? "—"
                MonitorCard(title:"内存估算",value:memory,tint:lilac,open:state.openActivityMonitor,kind:.memory,pressure:meter.pressure,state:state) {
                    GeometryReader { g in
                        Capsule().fill(.white.opacity(0.12)).overlay(alignment:.leading) {
                            Capsule().fill(lilac).frame(width:g.size.width*min(1,(meter.used ?? 0)/meter.total))
                        }
                    }.frame(height:5).frame(maxHeight:.infinity)
                } footer: {
                    Button { state.toggle() } label:{
                        HStack(spacing:5) {
                            RunnerIcon(style:meter.style).frame(width:24,height:15)
                            Text(state.reduce ? "已减少动态效果" : "显示" + meter.style.title)
                            Spacer()
                            switchKnob(meter.runner && !state.reduce)
                        }.contentShape(Rectangle())
                    }.foregroundStyle(.white.opacity(0.78)).disabled(state.reduce)
                    .accessibilityValue(meter.runner && !state.reduce ? "开" : "关")
                }
            }.font(.system(size:12,weight:.medium))
            if let kind=state.ranking {RankingStrip(kind:kind,preview:player.demo)}
        }
    }
    func control(_ icon:String,_ code:Int,_ label:String) -> some View {
        Button { player.control(code) } label: { Image(systemName:icon).frame(width:code==2 ? 33:24,height:33).contentShape(Rectangle()) }.help(label).accessibilityLabel(label)
    }
    var tray:some View {
        VStack(spacing:5) {
            if shelf.items.isEmpty {
                VStack(spacing:9) {
                    Image(systemName:"tray.and.arrow.down").font(.system(size:28)).foregroundStyle(mint)
                    Text("拖入文件、链接或文字").font(.headline)
                    Text("在这里暂存，再拖到其他应用").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    VStack(spacing:4) {
                        ForEach(shelf.items) { item in
                            HStack {
                                HStack {
                                    Image(systemName:item.icon).foregroundStyle(item.result ? mint : lilac).frame(width:20)
                                    Text(verbatim:item.title).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                }.contentShape(Rectangle()).onDrag { item.provider }.help(item.url?.path ?? item.title)
                                if item.text != nil { Button("作为要求") { state.work(item) }.foregroundStyle(mint).font(.caption) }
                                Button { shelf.items.removeAll { $0.id == item.id }; shelf.note = "" } label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.help("移除引用")
                            }.padding(.horizontal,10).frame(height:34).background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:9))
                        }
                    }
                }
            }
            Text(shelf.note.isEmpty ? "退出清空暂存 · 移除不会删除原件" : shelf.note).font(.caption).foregroundStyle(.secondary)
        }
    }
}
