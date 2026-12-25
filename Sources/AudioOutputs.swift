import CoreAudio
import AudioToolbox
import SwiftUI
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
    private static func volumeProperty(_ target:AudioOutput) -> AudioObjectPropertyAddress? {
        guard number(system,kAudioHardwarePropertyDefaultOutputDevice)==target.id,
              string(target.id,kAudioDevicePropertyDeviceUID)==target.uid else {return nil}
        for key in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume,kAudioDevicePropertyVolumeScalar] {
            var property=address(key)
            property.mScope=kAudioDevicePropertyScopeOutput
            var writable:DarwinBoolean=false
            if AudioObjectHasProperty(target.id,&property),
               AudioObjectIsPropertySettable(target.id,&property,&writable)==noErr,writable.boolValue {return property}
        }
        return nil
    }
    static func volume(_ target:AudioOutput) -> Double? {
        guard var property=volumeProperty(target) else {return nil}
        var value:Float32=0,size=UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(target.id,&property,0,nil,&size,&value)==noErr,value.isFinite else {return nil}
        return min(1,max(0,Double(value)))
    }
    static func writeVolume(_ value:Double,to target:AudioOutput) -> Bool {
        guard value.isFinite,var property=volumeProperty(target) else {return false}
        var scalar=Float32(min(1,max(0,value)))
        return AudioObjectSetPropertyData(target.id,&property,0,nil,UInt32(MemoryLayout<Float32>.size),&scalar)==noErr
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
    @Published private(set) var level:Double?
    private var refreshing=false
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
        level=nil
        refreshing=false
        pending=nil
        rows=[]
        preview=nil
    }
    func refresh() {
        guard visible,pending==nil,!refreshing else {return}
        if let preview {rows=preview;level=0.48;return}
        refreshing=true
        let ticket=generation
        queue.async { [weak self] in
            let list=PodsSource.outputs()
            let volume=list.first(where:{$0.selected}).flatMap(PodsSource.volume)
            DispatchQueue.main.async { [weak self] in
                guard let self,self.generation==ticket else {return}
                self.refreshing=false
                if self.rows != list {self.rows=list;self.message=""}
                if self.level != volume {self.level=volume}
                if list.isEmpty {self.message="未找到可用输出，请检查声音设置"}
            }
        }
    }
    func choose(_ item:AudioOutput) {
        guard visible,preview==nil,pending==nil,!item.selected,rows.contains(item) else {return}
        perform(item,failure:"未能切换，请确认设备仍可用") {PodsSource.setOutput(item)}
    }
    func setVolume(_ value:Double,for item:AudioOutput) {
        guard visible,preview==nil,pending==nil,item.selected,rows.contains(item),level != nil else {return}
        perform(item,failure:"无法调整音量，请检查当前输出") {PodsSource.writeVolume(value,to:item)}
    }
    private func perform(_ item:AudioOutput,failure:String,operation:@escaping ()->Bool) {
        generation+=1
        refreshing=false
        let ticket=generation
        pending=item.id
        message=""
        queue.async { [weak self] in
            let success=operation()
            DispatchQueue.main.async { [weak self] in
                guard let self,self.generation==ticket else {return}
                self.pending=nil
                self.refresh()
                self.message=success ? "" : failure
            }
        }
    }
}

struct VolumeLine:View {
    @ObservedObject var outputs:OutputPicker
    private typealias LevelState=SwiftUI.State<Double?>
    @LevelState private var adjusting:Double?
    var body:some View {
        HStack(spacing:10) {
            Image(systemName:"speaker.wave.2.fill").foregroundStyle(mint)
            if let device=outputs.rows.first(where:{$0.selected}),let value=outputs.level {
                Slider(value:Binding(get:{adjusting ?? value},set:{adjusting=$0}),in:0...1) {editing in
                    if !editing,let newLevel=adjusting {
                        outputs.setVolume(newLevel,for:device)
                        adjusting=nil
                    }
                }.id(device.uid).tint(mint).accessibilityLabel("输出音量")
                    .disabled(outputs.pending != nil)
                Text("\(Int(((adjusting ?? value)*100).rounded()))%").monospacedDigit().frame(width:36,alignment:.trailing)
            } else {
                Text(outputs.rows.isEmpty ? "正在读取设备…" : "此设备不支持系统调节音量").foregroundStyle(.secondary)
                Spacer()
            }
        }.font(.system(size:12)).frame(height:22)
            .onChange(of:outputs.rows.first(where:{$0.selected})?.uid) {_,_ in adjusting=nil}
            .task {
                while !Task.isCancelled {
                    do {try await Task.sleep(for:.milliseconds(1200))} catch {return}
                    if adjusting==nil {outputs.refresh()}
                }
            }
    }
}
