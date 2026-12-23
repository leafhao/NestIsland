import CoreAudio
import Foundation
import Combine

/// The callback runs on its own serial queue. Only amplitude leaves the queue.
private final class Peaks: @unchecked Sendable {
    var level:Float=0
    func consume(_ input: UnsafePointer<AudioBufferList>) {
        let buffer=input.pointee.mBuffers
        guard let start=buffer.mData else {return}
        let floats=start.assumingMemoryBound(to:Float.self)
        let count=Int(buffer.mDataByteSize)/MemoryLayout<Float>.stride
        guard count>0 else {return}
        var sum:Float=0
        for i in 0..<count { sum += floats[i]*floats[i] }
        let rms=sqrt(sum/Float(count))
        if rms.isFinite { level=max(level,min(1,sqrt(rms)*1.65)) }
    }
}

final class AudioMeter:ObservableObject {
    @Published private(set) var samples:[CGFloat]=[]
    @Published private(set) var failed=false
    private let queue=DispatchQueue(label:"NestIsland.amplitude",qos:.userInitiated)
    private let peaks=Peaks()
    private var timer:Timer?
    private var tap:AudioObjectID=0, device:AudioObjectID=0
    private var io:AudioDeviceIOProcID?
    private var pid:Int32=0
    private var ticks=0
    func follow(_ newPID:Int32) {
        guard newPID != pid else {return}
        stop()
        guard newPID>0 else {return}
        pid=newPID
        if !start() { cleanup(); failed=true }
    }
    private func start() -> Bool {
        var process:AudioObjectID=0
        var source=pid
        var addr=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyTranslatePIDToProcessObject,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var size=UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&addr,UInt32(MemoryLayout<Int32>.size),&source,&size,&process)==noErr, process != 0 else {return false}
        let desc=CATapDescription(monoMixdownOfProcesses:[process])
        desc.name="NestIsland"; desc.isPrivate=true; desc.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(desc,&tap)==noErr else {return false}
        var format=AudioStreamBasicDescription()
        size=UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        addr.mSelector=kAudioTapPropertyFormat
        guard AudioObjectGetPropertyData(tap,&addr,0,nil,&size,&format)==noErr,
              format.mFormatID==kAudioFormatLinearPCM, format.mBitsPerChannel==32, format.mFormatFlags & kAudioFormatFlagIsFloat != 0 else {return false}
        let spec:[String:Any] = [
            kAudioAggregateDeviceNameKey:"NestIsland Wave",
            kAudioAggregateDeviceUIDKey:UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey:true,
            kAudioAggregateDeviceTapAutoStartKey:true,
            kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:desc.uuid.uuidString]]
        ]
        guard AudioHardwareCreateAggregateDevice(spec as CFDictionary,&device)==noErr else {return false}
        let receiver=peaks
        guard AudioDeviceCreateIOProcIDWithBlock(&io,device,queue,{_,input,_,_,_ in receiver.consume(input)})==noErr,
              let io,AudioDeviceStart(device,io)==noErr else {return false}
        let t=Timer(timeInterval:1.0/18,repeats:true) { [weak self] _ in
            guard let self else {return}
            let v=self.queue.sync { let x=self.peaks.level; self.peaks.level=0; return x }
            self.ticks += 1
            if self.samples.isEmpty && v==0 {
                if self.ticks==54 {self.failed=true}
                return
            }
            self.failed=false
            self.samples=Array((self.samples+[CGFloat(v)]).suffix(40))
        }
        RunLoop.main.add(t,forMode:.common)
        timer=t
        return true
    }
    private func cleanup() {
        timer?.invalidate(); timer=nil
        if let io { AudioDeviceStop(device,io); AudioDeviceDestroyIOProcID(device,io) }
        io=nil
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device=0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap=0 }
        queue.sync { peaks.level=0 }
    }
    func stop() { cleanup(); pid=0; samples=[]; ticks=0; failed=false }
    deinit { cleanup() }
}
