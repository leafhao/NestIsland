import SwiftUI

private struct FlattenBars: ViewModifier {
    let scale: CGFloat
    func body(content: Content) -> some View {
        content.scaleEffect(x:1,y:scale,anchor:.center)
    }
}

struct Wave: View {
    @ObservedObject var tap: AudioMeter
    let playing:Bool
    let reduce:Bool
    let count:Int
    let color:Color

    // Each fixed column represents a frequency range, never an older sample.
    private func heights(at t:Double) -> [CGFloat] {
        if reduce {return (0..<count).map { [0.25,0.70,0.43,0.96,0.6,0.3][$0%6] }}
        if !tap.bands.isEmpty { return SpectrumAnalyzer.bars(tap.bands,count:count) }
        // Decorative fallback, with independent oscillators and no lateral sweep.
        return (0..<count).map { i in
            let phase=Double(i)*2.39996
            let pulse=sin(t*(5.0+1.7*cos(phase))+phase)
            return CGFloat(0.15+(0.5+0.5*pulse)*(0.54+0.21*sin(t*2.2+phase)))
        }
    }

    private func columns(_ levels:[CGFloat]) -> some View {
        Canvas { ctx,size in
            let step=size.width/CGFloat(count)
            let w=min(4.0,step*0.59)
            for (i,level) in levels.enumerated() {
                let height=max(w,size.height*level)
                let r=CGRect(x:CGFloat(i)*step+(step-w)/2,y:(size.height-height)/2,width:w,height:height)
                ctx.fill(Path(roundedRect:r,cornerRadius:w/2),with:.color(color))
            }
        }
    }

    var body:some View {
        ZStack {
            if playing {
                TimelineView(.animation(minimumInterval:1.0/24,paused:reduce || !tap.bands.isEmpty)) { tick in
                    columns(heights(at:tick.date.timeIntervalSinceReferenceDate))
                }.transition(.modifier(active:FlattenBars(scale:0.01),identity:FlattenBars(scale:1)))
            } else {
                columns(Array(repeating:0,count:count)).opacity(0.55)
            }
        }.animation(reduce ? nil : .easeOut(duration:0.18),value:playing)
        .accessibilityLabel(playing ? "音乐播放中" : "音乐已暂停")
    }
}

struct LyricStrip:View {
    @ObservedObject var feed:LyricFeed
    let song:Song
    let compact:Bool
    let reduce:Bool
    let retry:()->Void
    var body:some View {
        TimelineView(.animation(minimumInterval:0.16,paused:!song.playing || feed.lines.isEmpty)) { tick in
            let position=song.position(at:tick.date)
            let lines=feed.lines
            let index=TimedLyrics.index(lines,at:position)
            let label=index.map { i in
                let end=i+1<lines.count ? lines[i+1].start : song.duration
                return compact ? lines[i].page(at:position,until:end) : lines[i].text
            } ?? feed.status.label(title:song.title,compact:compact)
            Text(verbatim:label)
                .font(.system(size:compact ? LyricLine.pointSize:14,weight:.medium))
                .foregroundStyle(index == nil && !compact ? Color.white.opacity(0.7) : mint)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth:.infinity)
                .contentTransition(.opacity)
                .animation(reduce ? nil : .easeOut(duration:0.16),value:label)
                .help(label)
        }.contentShape(Rectangle()).onTapGesture {
            if !compact && feed.status.canRetry {retry()}
        }
    }
}

struct ProgressLine:View {
    let song:Song
    let seek:((Double)->Void)?
    private typealias PositionState=SwiftUI.State<Double?>
    @PositionState private var preview:Double?
    static func position(x:CGFloat,width:CGFloat,duration:Double) -> Double {
        width>0 ? min(1,max(0,x/width))*duration : 0
    }
    func time(_ seconds:Double) -> String {
        let s=max(0,Int(min(604800,seconds)))
        return String(format:"%d:%02d",s/60,s%60)
    }
    var body:some View {
        TimelineView(.animation(minimumInterval:0.5,paused:!song.playing)) { tick in
            let t=preview ?? song.position(at:tick.date)
            HStack(spacing:7) {
                Text(time(t))
                GeometryReader { g in
                    let width=g.size.width
                    let fill=width*min(1,t/max(1,song.duration))
                    ZStack(alignment:.leading) {
                        Capsule().fill(.white.opacity(0.16)).frame(height:preview==nil ? 3 : 5)
                        Capsule().fill(mint).frame(width:fill,height:preview==nil ? 3 : 5)
                        if preview != nil {Circle().fill(.white).frame(width:9,height:9).offset(x:fill-4.5)}
                    }.frame(height:14).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:0).onChanged { event in
                            preview=Self.position(x:event.location.x,width:width,duration:song.duration)
                        }.onEnded { event in
                            preview=nil
                            seek?(Self.position(x:event.location.x,width:width,duration:song.duration))
                        },including:seek==nil ? .none : .all)
                        .allowsHitTesting(seek != nil)
                        .help("点击或拖动调整播放进度")
                        .accessibilityElement().accessibilityLabel("播放进度").accessibilityValue(time(t))
                        .accessibilityAdjustableAction {direction in
                            seek?(t+(direction == .increment ? 5 : -5))
                        }.accessibilityHidden(seek==nil)
                }.frame(height:14)
                Text(song.duration>0 ? time(song.duration) : "–:––")
            }
        }.font(.system(size:10,weight:.medium,design:.rounded)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
    }
}

extension Island {
    func caption(_ song:Song, compact:Bool) -> some View {
        LyricStrip(feed:player.lyrics,song:song,compact:compact,reduce:state.reduce) {
            player.lyrics.update(song.track,allowExternal:player.external,retry:true)
        }.allowsHitTesting(!compact)
    }
    func waveform(_ song:Song, count:Int) -> some View {
        Wave(tap:player.audio,playing:song.playing,reduce:state.reduce,count:count,color:mint)
    }
    var modes:some View {
        HStack(spacing:3) {
            ForEach(MusicMode.allCases,id:\.self) { option in
                let selected=player.mode == option
                Button { state.selectMode(option) } label: {
                    HStack(spacing:5) {
                        Image(systemName:option.symbol)
                        Text(option.label)
                    }.font(.system(size:11,weight:.medium))
                    .foregroundStyle(selected ? mint : Color.white.opacity(0.67))
                    .frame(maxWidth:.infinity).frame(height:23)
                    .background(selected ? mint.opacity(0.12) : Color.clear,in:Capsule())
                    .contentShape(Rectangle())
                }.help(option == .lyrics ? "显示同步歌词 · 网易云按当前曲目 ID 联网查询" : option == .wave ? "显示频谱，可在音乐设置里开启实时分析" : "显示封面和播放状态")
            }
        }.padding(2).background(.white.opacity(0.045),in:Capsule())
    }
    var idleAudio:some View {
        let device=state.pods?.device
        let event=state.inlinePods
        let active=state.pods?.active==true
        let color:Color=event?.event == .low ? .orange : active ? mint : .white.opacity(0.72)
        return Button(action:state.openDevice) {
            HStack(spacing:8) {
                Image(systemName:device?.symbol ?? event?.device.symbol ?? "airpods").font(.system(size:16)).foregroundStyle(color)
                Text(verbatim:event?.title ?? device?.name ?? "AirPods").fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(event?.event.rawValue ?? (active ? "当前输出" : "已连接")).font(.system(size:10)).foregroundStyle(.white.opacity(0.6))
                Spacer(minLength:0)
                if let device {
                    Text(device.percent).monospacedDigit().foregroundStyle((device.lowest ?? 100)<20 ? Color.orange : color)
                    Image(systemName:"chevron.right").font(.system(size:9,weight:.bold)).foregroundStyle(.white.opacity(0.45))
                }
            }.font(.system(size:12)).padding(.horizontal,12).frame(height:34)
                .background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
                .contentShape(Rectangle())
        }.disabled(device==nil).accessibilityLabel(device==nil ? "AirPods 已断开" : "AirPods 详情")
        .accessibilityValue(device?.percent ?? "")
    }

    func nowPlaying(_ song:Song) -> some View {
        VStack(spacing:8) {
            HStack(spacing:12) {
                cover(52)
                VStack(alignment:.leading,spacing:5) {
                    Text(verbatim:song.title)
                        .font(.system(size:15,weight:.semibold)).lineLimit(1)
                        .help(song.title)
                    let by=[song.artist,song.sourceName].filter{!$0.isEmpty}.joined(separator:" · ")
                    HStack(spacing:5) {
                        let info=state.inlinePods.map { $0.event.rawValue + " · " + $0.title }
                        let full=info ?? (!player.notice.isEmpty ? player.notice : by)
                        ViewThatFits(in:.horizontal) {
                            Text(verbatim:full).fixedSize()
                            if info==nil && player.notice.isEmpty,!song.artist.isEmpty {
                                Text(verbatim:song.artist)
                            } else {Text(verbatim:full)}
                        }.font(.system(size:12)).foregroundStyle(info==nil ? .white.opacity(0.67) : mint)
                            .lineLimit(1).help(full)
                        if let reading=state.pods,let device=reading.device {
                            PodsBadge(device:device,active:reading.active,action:state.openDevice)
                        }
                    }
                    if song.duration>0 || song.isMusic {
                        ProgressLine(song:song,seek:song.isMusic && song.duration>0 && !player.prefersMusic
                                     ? {player.seek($0,from:song)} : nil)
                            .id(song.track)
                    }
                }
                Spacer(minLength:0)
                if player.prefersMusic {
                    Button {
                        NSRunningApplication.runningApplications(withBundleIdentifier:song.source).first?.activate()
                    } label: {
                        Label("打开播放器",systemImage:"arrow.up.forward.app")
                            .font(.system(size:11,weight:.medium)).foregroundStyle(mint)
                            .padding(.horizontal,9).frame(height:28).background(mint.opacity(0.12),in:Capsule())
                    }.help("媒体键由其他应用接管，打开"+song.sourceName+"控制音乐")
                } else {
                    HStack(spacing:6) {
                        if song.isMusic {control("backward.fill",5,"上一首")}
                        control(song.playing ? "pause.fill":"play.fill",2,"播放或暂停")
                            .background(.white.opacity(0.14),in:Circle())
                        if song.isMusic {control("forward.fill",4,"下一首")}
                    }
                }
            }.frame(height:54)
            if song.isMusic, player.mode != .standard {
                if player.mode == .lyrics {
                    caption(song,compact:false).frame(height:22)
                } else {
                    HStack {
                        waveform(song,count:SpectrumAnalyzer.bandCount).frame(height:18)
                        WaveStatus(input:player.audio,requested:player.live && !state.reduce,playing:song.playing,hasPID:song.pid>0)
                    }.frame(height:22)
                }
            }
        }
        .padding(.horizontal,12).padding(.vertical,10)
        .background(LinearGradient(colors:[mint.opacity(0.12),lilac.opacity(0.09)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:16,style:.continuous))
    }
}

struct WaveStatus:View {
    @ObservedObject var input:AudioMeter
    let requested:Bool
    let playing:Bool
    let hasPID:Bool
    var body:some View {
        let text = !playing ? "已暂停" : !requested ? "播放动画" : !input.bands.isEmpty ? "实时频谱" : input.failed || !hasPID ? "无信号 · 动画" : "等待信号"
        Text(text).font(.system(size:10)).foregroundStyle(.white.opacity(0.68)).fixedSize().help("在菜单栏的音乐模式中开关实时频谱")
    }
}
