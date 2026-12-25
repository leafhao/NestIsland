import CoreAudio
import Combine
import Foundation

struct AudioOutput:Identifiable,Equatable {
    let id:AudioDeviceID
    let uid:String
    let name:String
    let selected:Bool
}

extension PodsSource {
    private static func number(_ device:AudioObjectID,_ key:AudioObjectPropertySelector,
                               output:Bool=false) -> UInt32? {
        var property=address(key)
        if output {property.mScope=kAudioDevicePropertyScopeOutput}
        var result:UInt32=0, size=UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device,&property,0,nil,&size,&result)==noErr else {return nil}
        return result
    }
    private static func string(_ device:AudioObjectID,_ key:AudioObjectPropertySelector) -> String? {
        var property=address(key)
        var value:Unmanaged<CFString>?
        var size=UInt32(MemoryLayout.size(ofValue:value))
        guard AudioObjectGetPropertyData(device,&property,0,nil,&size,&value)==noErr,let value else {return nil}
        return value.takeRetainedValue() as String
    }
    static func outputName() -> String {
        guard let id=number(system,kAudioHardwarePropertyDefaultOutputDevice),id != 0 else {return ""}
        return string(id,kAudioObjectPropertyName) ?? ""
    }
    static func outputs() -> [AudioOutput] {
        var property=address(kAudioHardwarePropertyDevices)
        var size:UInt32=0
        let stride=MemoryLayout<AudioDeviceID>.stride
        guard AudioObjectGetPropertyDataSize(system,&property,0,nil,&size)==noErr,Int(size)>=stride,Int(size)%stride==0 else {return []}
        var devices=[AudioDeviceID](repeating:0,count:Int(size)/stride)
        let status=devices.withUnsafeMutableBytes { data in
            AudioObjectGetPropertyData(system,&property,0,nil,&size,data.baseAddress!)
        }
        guard status==noErr else {return []}
        let current=number(system,kAudioHardwarePropertyDefaultOutputDevice)
        return devices.prefix(Int(size)/stride).compactMap { id -> AudioOutput? in
            guard id != 0,number(id,kAudioDevicePropertyDeviceIsAlive)==1,
                  number(id,kAudioDevicePropertyIsHidden) != 1,
                  number(id,kAudioDevicePropertyDeviceCanBeDefaultDevice,output:true)==1,
                  let uid=string(id,kAudioDevicePropertyDeviceUID),!uid.isEmpty,
                  let name=string(id,kAudioObjectPropertyName),!name.isEmpty else {return nil}
            return AudioOutput(id:id,uid:uid,name:name,selected:id==current)
        }.sorted {
            if $0.selected != $1.selected {return $0.selected}
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    static func setOutput(_ target:AudioOutput) -> Bool {
        return select(target,read:outputs,write:{ id in
            var property=address(kAudioHardwarePropertyDefaultOutputDevice)
            var device=id
            return AudioObjectSetPropertyData(system,&property,0,nil,UInt32(MemoryLayout.size(ofValue:device)),&device)==noErr
        },wait:{Thread.sleep(forTimeInterval:0.10)})
    }
    // A disconnected device's numeric ID may be reused before the user clicks.
    static func select(_ target:AudioOutput,read:()->[AudioOutput],write:(AudioDeviceID)->Bool,wait:()->Void) -> Bool {
        func current() -> AudioOutput? {read().first{$0.id==target.id && $0.uid==target.uid}}
        guard let found=current() else {return false}
        if found.selected {return true}
        guard write(found.id) else {return false}
        for attempt in 0...12 {
            if attempt>0 {wait()}
            guard let row=current() else {return false}
            if row.selected {return true}
        }
        return false
    }
}

final class OutputPicker:ObservableObject {
    @Published private(set) var visible=false
    @Published private(set) var rows=[AudioOutput]()
    @Published private(set) var pending:AudioDeviceID?
    @Published private(set) var message=""
    private let queue=DispatchQueue(label:"NestIsland.OutputPicker",qos:.userInitiated)
    private var generation=0
    private var preview:[AudioOutput]?

    func open(preview:[AudioOutput]?=nil) {
        self.preview=preview
        visible=true
        message=""
        refresh()
    }
    func close() {
        generation+=1
        visible=false
        pending=nil
        rows=[]
        preview=nil
    }
    func refresh() {
        guard visible,pending==nil else {return}
        if let preview {rows=preview;return}
        generation+=1
        let ticket=generation
        queue.async { [weak self] in
            let list=PodsSource.outputs()
            DispatchQueue.main.async { [weak self] in
                guard let self,self.generation==ticket else {return}
                self.rows=list
                self.message=list.isEmpty ? "未找到可用输出，请检查声音设置" : ""
            }
        }
    }
    func choose(_ item:AudioOutput) {
        guard visible,preview==nil,pending==nil,!item.selected,rows.contains(item) else {return}
        generation+=1
        let ticket=generation
        pending=item.id
        message=""
        queue.async { [weak self] in
            let success=PodsSource.setOutput(item)
            let list=PodsSource.outputs()
            DispatchQueue.main.async { [weak self] in
                guard let self,self.generation==ticket else {return}
                self.rows=list
                self.pending=nil
                self.message=success ? "" : "未能切换，请确认设备仍可用"
            }
        }
    }
}
