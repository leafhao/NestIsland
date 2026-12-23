import SwiftUI

struct Wave: View {
    @ObservedObject var tap: AudioMeter
    let playing:Bool
    let reduce:Bool
    let count:Int
    let color:Color

    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/18,paused:reduce || !playing || !tap.samples.isEmpty)) { tick in
            let t=tick.date.timeIntervalSinceReferenceDate
            Canvas { ctx,size in
                let step=size.width/CGFloat(count)
                let w=step*0.57
                for i in 0..<count {
                    let h: CGFloat
                    if !playing { h=0 }
                    else if reduce { h=[0.25,0.70,0.43,0.96,0.6,0.3][i%6] }
                    else if !tap.samples.isEmpty {
                        let j=tap.samples.count-1-(count-1-i)*min(1,40/count)
                        h=j>=0 ? tap.samples[j] : 0
                    } else {
                        let phase=t*5.7+Double(i)*1.12
                        let envelope=0.48+0.46*sin(phase*0.62)
                        h=0.09+envelope*abs(sin(phase+sin(t*3.1)))
                    }
                    let height=max(2.4,size.height*h)
                    let r=CGRect(x:CGFloat(i)*step+(step-w)/2,y:(size.height-height)/2,width:w,height:height)
                    ctx.fill(Path(roundedRect:r,cornerRadius:w/2),with:.color(color.opacity(playing ? 1:0.55)))
                }
            }
        }.accessibilityLabel(playing ? "音乐播放中" : "音乐已暂停")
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
            } ?? (feed.status.isEmpty || compact ? song.title : feed.status)
            Text(verbatim:label)
                .font(.system(size:compact ? LyricLine.pointSize:14,weight:.medium))
                .foregroundStyle(index == nil && !compact ? Color.white.opacity(0.7) : mint)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth:.infinity)
                .contentTransition(.opacity)
                .animation(reduce ? nil : .easeOut(duration:0.16),value:label)
                .help(label)
        }.contentShape(Rectangle()).onTapGesture {
            if !compact && feed.lines.isEmpty {retry()}
        }
    }
}

struct ProgressLine:View {
    let song:Song
    func time(_ seconds:Double) -> String {
        let s=max(0,Int(min(604800,seconds)))
        return String(format:"%d:%02d",s/60,s%60)
    }
    var body:some View {
        TimelineView(.animation(minimumInterval:0.5,paused:!song.playing)) { tick in
            let t=song.position(at:tick.date)
            HStack(spacing:7) {
                Text(time(t))
                GeometryReader { g in
                    Capsule().fill(.white.opacity(0.16)).overlay(alignment:.leading) {
                        Capsule().fill(mint).frame(width:g.size.width*min(1,t/max(1,song.duration)))
                    }
                }.frame(height:3)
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
                }.help(option == .lyrics ? "显示同步歌词 · 网易云按当前曲目 ID 联网查询" : option == .wave ? "显示播放声波，可在菜单栏开启实时音量" : "显示封面和播放状态")
            }
        }.padding(2).background(.white.opacity(0.045),in:Capsule())
    }
    var nowPlaying:some View {
        VStack(spacing:8) {
            HStack(spacing:12) {
                cover(52)
                VStack(alignment:.leading,spacing:5) {
                    Text(verbatim:player.song?.title ?? (player.enabled ? "等待播放" : "音乐展示已关闭"))
                        .font(.system(size:15,weight:.semibold)).lineLimit(1)
                        .help(player.song?.title ?? "")
                    let by=player.song.map { [$0.artist,Song.sources[$0.source] ?? ""].filter{!$0.isEmpty}.joined(separator:" · ") }
                    Text(verbatim:!player.notice.isEmpty ? player.notice : by ?? (player.enabled ? "在网易云音乐或 QQ 音乐中播放歌曲" : "在菜单栏开启音乐展示"))
                        .font(.system(size:12)).foregroundStyle(.white.opacity(0.67)).lineLimit(1).help(by ?? "")
                    if let song=player.song { ProgressLine(song:song) }
                }
                Spacer(minLength:0)
                if let song=player.song {
                    HStack(spacing:6) {
                        control("backward.fill",5,"上一首")
                        control(song.playing ? "pause.fill":"play.fill",2,"播放或暂停")
                            .background(.white.opacity(0.14),in:Circle())
                        control("forward.fill",4,"下一首")
                    }
                }
            }.frame(height:54)
            if let song=player.song, player.mode != .standard {
                if player.mode == .lyrics {
                    caption(song,compact:false).frame(height:22)
                } else {
                    HStack {
                        waveform(song,count:40).frame(height:18)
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
        let text = !playing ? "已暂停" : !requested ? "播放动画" : !input.samples.isEmpty ? "实时音量" : input.failed || !hasPID ? "无信号 · 动画" : "等待音量"
        Text(text).font(.system(size:10)).foregroundStyle(.white.opacity(0.68)).fixedSize().help("在菜单栏的音乐模式中开关实时音量")
    }
}
