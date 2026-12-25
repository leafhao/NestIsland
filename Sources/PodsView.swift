import SwiftUI

private func chargeColor(_ level:Int?) -> Color {
    guard let level else {return .white.opacity(0.44)}
    return level<20 ? .orange : mint
}

struct PodsBadge:View {
    let device:PodsDevice
    let active:Bool
    let action:()->Void
    var body:some View {
        let color=active ? chargeColor(device.lowest) : Color.white.opacity(0.75)
        Button(action:action) {
            HStack(spacing:4) {
                Image(systemName:device.symbol).font(.system(size:12))
                Text(device.percent).font(.system(size:10,weight:.semibold,design:.rounded)).monospacedDigit()
            }.foregroundStyle(color).padding(.horizontal,7).frame(height:20)
                .background(color.opacity(0.13),in:Capsule()).contentShape(Rectangle())
        }.fixedSize()
        .help(active ? "AirPods 正在输出 · 查看左右耳与充电盒电量" : "AirPods 已连接 · 查看当前声音输出")
        .accessibilityLabel("AirPods 详情").accessibilityValue(device.percent)
    }
}

struct PodsBanner:View {
    let notice:PodsNotice
    let cutHeight:CGFloat
    let width:CGFloat
    let action:()->Void
    var body:some View {
        let color=notice.event == .low ? Color.orange : notice.event == .disconnected ? Color.white.opacity(0.65) : mint
        Button(action:action) {
            VStack(spacing:0) {
                HStack {
                    Image(systemName:notice.event == .output && !notice.showsBattery ? "speaker.wave.2.fill" : notice.device.symbol)
                        .font(.system(size:19,weight:.medium))
                    Spacer()
                    Text(notice.event.rawValue).font(.system(size:11,weight:.semibold))
                }.foregroundStyle(color).frame(height:cutHeight)
                HStack(spacing:10) {
                    Text(verbatim:notice.title).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:0)
                    if notice.showsBattery {
                        HStack(spacing:10) {
                            ForEach(notice.device.parts,id:\.label) { part in
                                HStack(spacing:3) {
                                    Image(systemName:part.icon).foregroundStyle(.white.opacity(0.8))
                                    Text(part.value.map{"\($0)%"} ?? "—").foregroundStyle(chargeColor(part.value))
                                }
                            }
                        }.font(.system(size:11,weight:.medium,design:.rounded)).monospacedDigit().fixedSize()
                    }
                }.frame(height:35).padding(.bottom,10)
            }.padding(.horizontal,30).frame(width:width).contentShape(Rectangle())
        }
    }
}

struct OutputList:View {
    let device:PodsDevice?
    @ObservedObject var outputs:OutputPicker
    let back:()->Void
    let backLabel:String
    let settings:(String)->Void
    var body:some View {
        VStack(spacing:10) {
            HStack(spacing:10) {
                Button(action:back) {
                    Image(systemName:"chevron.left").frame(width:26,height:26)
                        .background(.white.opacity(0.1),in:Circle())
                }.accessibilityLabel(backLabel)
                Text("声音输出").font(.system(size:15,weight:.semibold))
                Spacer()
                Button {settings("com.apple.Sound-Settings.extension")} label: {
                    Label("声音设置",systemImage:"slider.horizontal.3").foregroundStyle(mint)
                }
            }
            VolumeLine(outputs:outputs)
            ScrollView {
                VStack(spacing:4) {
                    ForEach(outputs.rows) { row in
                        Button {outputs.choose(row)} label: {
                            HStack(spacing:10) {
                                Image(systemName:PodsDevice.key(row.name)==device?.id ? (device?.symbol ?? "airpods") : "speaker.wave.2.fill")
                                    .frame(width:22)
                                Text(verbatim:row.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if outputs.pending==row.id {ProgressView().controlSize(.small)}
                                else if row.selected {Image(systemName:"checkmark.circle.fill")}
                            }.padding(.horizontal,14).frame(height:34)
                                .foregroundStyle(row.selected ? mint : .white)
                                .background(row.selected ? mint.opacity(0.13) : .white.opacity(0.075),in:RoundedRectangle(cornerRadius:10))
                                .contentShape(Rectangle())
                        }.disabled(outputs.pending != nil)
                            .accessibilityValue(row.selected ? "当前输出" : "").help(row.name)
                    }
                }
            }
            Text(outputs.message.isEmpty ? "切换默认输出，不改变麦克风。" : outputs.message)
                .font(.system(size:11)).foregroundStyle(outputs.message.isEmpty ? .white.opacity(0.55) : .orange)
        }
    }
}

struct PodsDetails:View {
    let device:PodsDevice
    let reading:PodsReading
    @ObservedObject var outputs:OutputPicker
    let preview:Bool
    let back:()->Void
    let settings:(String)->Void
    var body:some View {
        if outputs.visible {
            OutputList(device:device,outputs:outputs,back:outputs.close,backLabel:"返回耳机详情",settings:settings)
        } else {details}
    }
    private var details:some View {
        VStack(spacing:12) {
            HStack(spacing:10) {
                Image(systemName:device.symbol).font(.system(size:26)).foregroundStyle(mint)
                    .frame(width:44,height:44).background(mint.opacity(0.12),in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:5) {
                    Text(verbatim:device.name).font(.system(size:15,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(reading.active ? "已连接 · 当前声音输出" : "已连接 · 声音输出到" + (reading.output.isEmpty ? "未知设备" : " " + reading.output))
                        .font(.system(size:11)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength:0)
                Button(action:back) {
                    Image(systemName:"xmark").font(.system(size:11,weight:.bold)).frame(width:26,height:26)
                        .background(.white.opacity(0.1),in:Circle())
                }.accessibilityLabel("返回概览").help("返回概览")
            }
            HStack(spacing:8) {
                ForEach(device.parts,id:\.label) { part in
                    let color=chargeColor(part.value)
                    VStack(spacing:8) {
                        HStack(spacing:7) {
                            Image(systemName:part.icon).font(.system(size:18))
                            Text(part.label).font(.system(size:12)).foregroundStyle(.white.opacity(0.75))
                        }.frame(height:22)
                        Text(part.value.map{"\($0)%"} ?? "—").font(.system(size:19,weight:.semibold,design:.rounded))
                            .monospacedDigit().foregroundStyle(color)
                        GeometryReader { g in
                            Capsule().fill(.white.opacity(0.12)).overlay(alignment:.leading) {
                                Capsule().fill(color).frame(width:g.size.width*CGFloat(part.value ?? 0)/100)
                            }
                        }.frame(height:4)
                    }.padding(.horizontal,14).frame(maxWidth:.infinity,maxHeight:.infinity)
                        .background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:14))
                }
            }
            HStack(spacing:8) {
                Button {outputs.open(preview:preview ? [] : nil)} label: {
                    HStack(spacing:6) {
                        Image(systemName:"speaker.wave.2.fill")
                        Text("切换输出")
                    }.font(.system(size:12,weight:.semibold))
                        .foregroundStyle(.black).frame(maxWidth:.infinity).frame(height:30).background(mint,in:Capsule())
                }
                shortcut("声音设置","slider.horizontal.3","com.apple.Sound-Settings.extension")
                shortcut("蓝牙设置","wave.3.right","com.apple.BluetoothSettings")
            }
            Text(device.parts.contains{$0.value==nil} ? "— 表示暂未上报电量，打开充电盒后可再查看。" : "电量由 macOS 提供，音乐卡片显示较低的耳机电量。")
                .font(.system(size:10)).foregroundStyle(.white.opacity(0.55))
        }
    }
    private func shortcut(_ text:String,_ icon:String,_ pane:String) -> some View {
        Button {settings(pane)} label: {
            Label(text,systemImage:icon).font(.system(size:12,weight:.medium)).foregroundStyle(mint)
                .frame(maxWidth:.infinity).frame(height:30).background(mint.opacity(0.11),in:Capsule())
        }
    }
}

extension App {
    var noticeFrame:NSRect {
        let width=state.cutWidth+216
        let height=state.cutHeight+45
        return NSRect(x:round(mid-width/2),y:top-height,width:width,height:height)
    }

    func showPods(_ event:PodsNotice) {
        guard state.podsEnabled, panel.isVisible, screen != nil, !state.targeting else {return}
        cancelPodsNotice()
        if state.expanded {
            state.inlinePods=event
        } else {
            cancelHover()
            state.banner=event
            resize(to:noticeFrame,duration:0.32,spring:true)
        }
        let done=DispatchWorkItem { [weak self] in self?.cancelPodsNotice() }
        noticeTimeout=done
        DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:done)
    }

    func cancelPodsNotice() {
        noticeTimeout?.cancel();noticeTimeout=nil
        state.inlinePods=nil
        if state.banner != nil || state.power != nil {
            state.banner=nil
            state.power=nil
            if panel.isVisible && !state.expanded {resize(to:compactFrame,duration:0.23)}
        }
    }

    func showPodsDetails() {
        guard state.pods?.device != nil else {expand();return}
        state.resetPages()
        state.tray=false
        if !state.expanded {expand()}
        state.showDevice=true
        pods.schedule()
    }

    func togglePods() {
        state.podsEnabled.toggle()
        if !testing {UserDefaults.standard.set(!state.podsEnabled,forKey:"disableAirPods")}
        syncPods()
    }

    func syncPods() {
        if state.podsEnabled && screen != nil && !testing {
            pods.start()
        } else {
            pods.stop()
            cancelPodsNotice()
            state.pods=nil
            state.showDevice=false
        }
    }

    func receivePods(_ reading:PodsReading,event:PodsNotice?) {
        guard state.podsEnabled, screen != nil else {return}
        state.pods=reading
        if reading.device==nil && state.showDevice {state.showDevice=false}
        if let event {showPods(event)}
    }
}
