import AppKit
import CoreAudio

struct PodsDevice:Equatable {
    let id:String
    let name:String
    let symbol:String
    var left:Int?
    var right:Int?
    var box:Int?
    var single:Int?

    var lowest:Int? {[left,right].compactMap{$0}.min() ?? single}
    var percent:String {lowest.map{"\($0)%"} ?? "—"}
    var parts:[(label:String,icon:String,value:Int?)] {
        if symbol=="airpodsmax" || (single != nil && left==nil && right==nil) {
            return [("耳机",symbol,single ?? lowest)]
        }
        let pro=symbol=="airpodspro"
        return [("左耳",pro ? "airpodpro.left":"airpod.left",left),
                ("右耳",pro ? "airpodpro.right":"airpod.right",right),
                ("充电盒",pro ? "airpodspro.chargingcase.wireless.fill":"airpods.chargingcase.fill",box)]
    }
    static func key(_ name:String) -> String {
        name.lowercased().filter { !$0.isWhitespace && $0 != "\u{200b}" }
    }
    static func level(_ raw:Any?) -> Int? {
        guard let raw else {return nil}
        let text=String(describing:raw).trimmingCharacters(in:.whitespacesAndNewlines)
        guard let number=Int(text.hasSuffix("%") ? String(text.dropLast()) : text),
              (0...100).contains(number) else {return nil}
        return number
    }

    // Only keep connected AirPods. Discard the report, addresses and serials.
    static func connected(_ data:Data) -> [Self]? {
        guard let json=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let root=(json["SPBluetoothDataType"] as? [[String:Any]])?.first else {return nil}
        guard let rows=root["device_connected"] as? [[String:Any]] else {
            return root["device_connected"]==nil && root["controller_properties"] != nil ? [] : nil
        }
        var result=[Self]()
        for row in rows {
            for (name,entry) in row {
                guard let fields=entry as? [String:Any] else {continue}
                let normalized=key(name)
                let pid=(fields["device_productID"] as? String ?? "").lowercased()
                let vendor=(fields["device_vendorID"] as? String ?? "").lowercased()
                let known=["0x2002","0x200f","0x2013","0x200e","0x2014","0x2024","0x200a"]
                guard normalized.contains("airpods") || (vendor=="0x004c" && known.contains(pid)) else {continue}
                let maxModel=normalized.contains("airpodsmax") || pid=="0x200a"
                let pro=normalized.contains("airpodspro") || ["0x200e","0x2014","0x2024"].contains(pid)
                let single=level(fields["device_batteryLevelMain"]) ?? level(fields["device_batteryLevelSingle"]) ?? level(fields["device_batteryLevel"])
                result.append(Self(id:normalized,name:name,symbol:maxModel ? "airpodsmax" : pro ? "airpodspro" : "airpods",
                    left:level(fields["device_batteryLevelLeft"]),right:level(fields["device_batteryLevelRight"]),
                    box:level(fields["device_batteryLevelCase"]),single:single))
            }
        }
        return result
    }
}

struct PodsReading:Equatable {
    let device:PodsDevice?
    let output:String
    var active:Bool {device?.id==PodsDevice.key(output)}
    init(_ devices:[PodsDevice], output:String, previous:String?=nil) {
        self.output=output
        device=devices.first{$0.id==PodsDevice.key(output)} ?? devices.first{$0.id==previous} ?? devices.first
    }
}

enum PodsEvent:String {
    case connected="已连接", disconnected="已断开", output="声音输出", low="耳机电量低"
}

struct PodsNotice:Equatable {
    let event:PodsEvent
    let device:PodsDevice
    let output:String
    var title:String { event == .output ? output : device.name }
    var showsBattery:Bool {event != .disconnected && (event != .output || device.id==PodsDevice.key(output))}
}

struct PodsHistory {
    private(set) var last:PodsReading?
    private var warned=Set<Int>()
    mutating func accept(_ reading:PodsReading) -> PodsNotice? {
        let old=last
        last=reading
        let changed=old?.device?.id != reading.device?.id
        if changed {warned.removeAll()}
        // A bud disappearing from the report does not mean it has recharged.
        let wasLow = !warned.isEmpty
        let levels=[reading.device?.left,reading.device?.right,reading.device?.single]
        for (index,value) in levels.enumerated() {
            guard let value else {continue}
            if value>=25 {warned.remove(index)}
            if value<20 {warned.insert(index)}
        }
        let alert = !wasLow && !warned.isEmpty
        // Startup, wake and re-enabling the feature establish a quiet baseline.
        guard let old, let device=reading.device ?? old.device else {return nil}
        let event:PodsEvent
        if reading.device==nil {event = .disconnected}
        else if alert {event = .low}
        else if changed {event = .connected}
        else if old.output != reading.output && !old.output.isEmpty && !reading.output.isEmpty {event = .output}
        else {return nil}
        return PodsNotice(event:event,device:device,output:reading.output)
    }
}

enum PodsSource {
    static let system=AudioObjectID(kAudioObjectSystemObject)
    static func address(_ selector:AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:selector,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    }
    static func outputName() -> String {
        var property=address(kAudioHardwarePropertyDefaultOutputDevice)
        var device=AudioDeviceID(0), size=UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system,&property,0,nil,&size,&device)==noErr,device != 0 else {return ""}
        property=address(kAudioObjectPropertyName)
        var name:Unmanaged<CFString>?
        size=UInt32(MemoryLayout.size(ofValue:name))
        guard AudioObjectGetPropertyData(device,&property,0,nil,&size,&name)==noErr,let name else {return ""}
        return name.takeRetainedValue() as String
    }
    static func devices() -> [PodsDevice]? {
        let process=Process(), pipe=Pipe()
        process.executableURL=URL(fileURLWithPath:"/usr/sbin/system_profiler")
        process.arguments=["SPBluetoothDataType","-json","-timeout","5"]
        process.standardOutput=pipe
        process.standardError=FileHandle.nullDevice
        do {try process.run()} catch {return nil}
        let data=pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus==0 else {return nil}
        return PodsDevice.connected(data)
    }
}

// Core Audio reports device and route changes. Debounce closely spaced events
// and keep the slower Bluetooth inventory work off the main thread.
final class PodsMonitor {
    private var listener:AudioObjectPropertyListenerBlock?
    private let selectors=[kAudioHardwarePropertyDevices,kAudioHardwarePropertyDefaultOutputDevice]
    private var history=PodsHistory()
    private var timer:Timer?
    private var next:DispatchWorkItem?
    private var generation=0
    private let queue=DispatchQueue(label:"NestIsland.AirPods",qos:.utility)
    private var missing=false
    private var settling=false
    var changed:((PodsReading,PodsNotice?)->Void)?

    func start() {
        guard listener==nil else {return}
        let block:AudioObjectPropertyListenerBlock={ [weak self] _,_ in
            self?.settling=true
            self?.schedule(0.55)
        }
        listener=block
        for selector in selectors {
            var address=PodsSource.address(selector)
            AudioObjectAddPropertyListenerBlock(PodsSource.system,&address,.main,block)
        }
        schedule(0)
    }
    func stop() {
        guard let listener else {return}
        for selector in selectors {
            var address=PodsSource.address(selector)
            AudioObjectRemovePropertyListenerBlock(PodsSource.system,&address,.main,listener)
        }
        self.listener=nil
        next?.cancel();next=nil;generation+=1
        timer?.invalidate();timer=nil
        history=PodsHistory();missing=false;settling=false
    }
    func schedule(_ delay:Double=0) {
        guard listener != nil else {return}
        next?.cancel()
        generation+=1
        let ticket=generation
        let work=DispatchWorkItem { [weak self] in
            guard let self,self.generation==ticket else {return}
            self.queue.async { [weak self] in
                let list=PodsSource.devices()
                let output=PodsSource.outputName()
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.generation==ticket else {return}
                    self.receive(list,output:output)
                }
            }
        }
        next=work
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }
    private func receive(_ list:[PodsDevice]?,output:String) {
        guard let list else {
            // A failed query cannot confirm a disconnect or a battery reading.
            if var last=history.last?.device {
                last.left=nil;last.right=nil;last.box=nil;last.single=nil
                changed?(PodsReading([last],output:output),nil)
            }
            refreshLater(30)
            return
        }
        if list.isEmpty && history.last?.device != nil && !missing {
            missing=true;schedule(1.2);return
        }
        missing=false
        let reading=PodsReading(list,output:output,previous:history.last?.device?.id)
        let event=history.accept(reading)
        changed?(reading,event)
        // The audio route may update before the Bluetooth inventory catches up.
        if settling {settling=false;schedule(2)}
        else {refreshLater(list.isEmpty ? 300 : 60)}
    }
    private func refreshLater(_ delay:TimeInterval) {
        timer?.invalidate()
        timer=Timer.scheduledTimer(withTimeInterval:delay,repeats:false) { [weak self] _ in self?.schedule() }
        timer?.tolerance=delay*0.1
    }
}
