import SwiftUI
import IOKit.ps

struct PowerReading:Equatable {
    let plugged:Bool
    let charging:Bool
    let percent:Int
    var label:String {
        if !plugged {return "已断开电源"}
        if charging {return "正在充电"}
        return percent==100 ? "电池已充满" : "已接入电源 · 未充电"
    }
    var symbol:String {plugged ? "powerplug.fill" : "battery.50"}
    static func current() -> Self? {
        guard let info=IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources=IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [Any] else {return nil}
        for item in sources {
            guard let row=IOPSGetPowerSourceDescription(info,item as CFTypeRef)?.takeUnretainedValue() as? [String:Any],
                  row[kIOPSTypeKey] as? String==kIOPSInternalBatteryType,
                  let current=row[kIOPSCurrentCapacityKey] as? Int,
                  let max=row[kIOPSMaxCapacityKey] as? Int,max>0,(0...max).contains(current),
                  let source=row[kIOPSPowerSourceStateKey] as? String,
                  source==kIOPSACPowerValue || source==kIOPSBatteryPowerValue else {continue}
            return Self(plugged:source==kIOPSACPowerValue,charging:row[kIOPSIsChargingKey] as? Bool ?? false,
                        percent:Int((100*Double(current)/Double(max)).rounded()))
        }
        return nil
    }
}

final class PowerMonitor {
    private var source:CFRunLoopSource?
    private var plugged:Bool?
    private var pending:DispatchWorkItem?
    var changed:((PowerReading)->Void)?
    func start() {
        guard source==nil,let handle=IOPSNotificationCreateRunLoopSource({context in
            guard let context else {return}
            Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue().notified()
        },Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() else {return}
        source=handle
        plugged=PowerReading.current()?.plugged
        CFRunLoopAddSource(CFRunLoopGetMain(),handle,.commonModes)
    }
    private func notified() {
        pending?.cancel()
        let work=DispatchWorkItem { [weak self] in
            if let self,self.source != nil,let reading=PowerReading.current() {self.accept(reading)}
        }
        pending=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6,execute:work)
    }
    func accept(_ reading:PowerReading) {
        let last=plugged
        plugged=reading.plugged
        if let last,last != reading.plugged {changed?(reading)}
    }
    func stop() {
        pending?.cancel();pending=nil
        if let source {CFRunLoopSourceInvalidate(source)}
        source=nil;plugged=nil
    }
    deinit {stop()}
}

struct PowerBanner:View {
    let reading:PowerReading
    let cutHeight:CGFloat
    var body:some View {
        VStack(spacing:0) {
            HStack {
                Image(systemName:reading.symbol).font(.system(size:17))
                Spacer()
                Text("\(reading.percent)%").monospacedDigit().font(.system(size:13,weight:.semibold))
            }.foregroundStyle(reading.plugged ? mint : lilac).frame(height:cutHeight)
            HStack(spacing:13) {
                Text(reading.label).font(.system(size:13,weight:.semibold))
                GeometryReader { g in
                    Capsule().fill(.white.opacity(0.18)).overlay(alignment:.leading) {
                        Capsule().fill(reading.plugged ? mint : lilac).frame(width:g.size.width*CGFloat(reading.percent)/100)
                    }
                }.frame(height:5)
            }.frame(height:35).padding(.bottom,10)
        }.padding(.horizontal,30)
    }
}

extension App {
    func syncPower() {
        if state.powerEnabled && screen != nil && !testing {power.start()} else {power.stop()}
    }
    func showPower(_ reading:PowerReading) {
        guard state.powerEnabled,screen != nil,panel.isVisible,!state.targeting else {return}
        cancelPodsNotice()
        state.power=reading
        if !state.expanded {
            cancelHover()
            resize(to:noticeFrame,duration:0.32,spring:true)
        }
        let done=DispatchWorkItem { [weak self] in self?.cancelPodsNotice() }
        noticeTimeout=done
        DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:done)
    }
    func togglePower() {
        state.powerEnabled.toggle()
        if !testing {UserDefaults.standard.set(!state.powerEnabled,forKey:"disablePowerNotice")}
        if state.power != nil {cancelPodsNotice()}
        syncPower()
    }
}
