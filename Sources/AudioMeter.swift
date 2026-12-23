import CoreAudio
import Foundation
import Combine

final class AudioMeter:ObservableObject {
    @Published private(set) var bands:[CGFloat]=[]
    @Published private(set) var failed=false
    private let queue=DispatchQueue(label:"NestIsland.spectrum",qos:.userInitiated)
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
              format.mFormatID==kAudioFormatLinearPCM, format.mBitsPerChannel==32, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mChannelsPerFrame == 1, format.mBytesPerFrame == 4,
              let analyzer = SpectrumAnalyzer(sampleRate:format.mSampleRate) else {return false}
        let spec:[String:Any] = [
            kAudioAggregateDeviceNameKey:"NestIsland Wave",
            kAudioAggregateDeviceUIDKey:UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey:true,
            kAudioAggregateDeviceTapAutoStartKey:true,
            kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:desc.uuid.uuidString]]
        ]
        guard AudioHardwareCreateAggregateDevice(spec as CFDictionary,&device)==noErr else {return false}
        guard AudioDeviceCreateIOProcIDWithBlock(&io,device,queue,{ _,input,_,_,_ in
            let buffer = input.pointee.mBuffers
            guard let data = buffer.mData else { return }
            analyzer.append(UnsafeBufferPointer(start:data.assumingMemoryBound(to:Float.self),
                                                count:Int(buffer.mDataByteSize)/MemoryLayout<Float>.stride))
        })==noErr, let io,AudioDeviceStart(device,io)==noErr else {return false}
        let t=Timer(timeInterval:1.0/30,repeats:true) { [weak self] _ in
            guard let self else {return}
            let levels=self.queue.sync { analyzer.read() }
            if self.bands.isEmpty && !levels.contains(where: { $0 > 0 }) {
                self.ticks += 1
                if self.ticks==90 {self.failed=true}
                return
            }
            if self.failed {self.failed=false}
            if levels != self.bands { self.bands=levels }
        }
        RunLoop.main.add(t,forMode:.common)
        timer=t
        return true
    }
    func preview(_ values:[CGFloat]) { bands=values }
    private func cleanup() {
        timer?.invalidate(); timer=nil
        if let io { AudioDeviceStop(device,io); AudioDeviceDestroyIOProcID(device,io) }
        io=nil
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device=0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap=0 }
    }
    func stop() { cleanup(); pid=0; bands=[]; ticks=0; failed=false }
    deinit { cleanup() }
}
