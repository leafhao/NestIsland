import AppKit
import Combine

enum MusicMode:String, CaseIterable {
    case standard,wave,lyrics
    var label:String { switch self {case .standard:return "标准";case .wave:return "频谱";case .lyrics:return "歌词"} }
    var symbol:String { switch self {case .standard:return "music.note";case .wave:return "waveform";case .lyrics:return "quote.bubble"} }
}
struct Song {
    let source:String
    let title:String
    let artist:String
    let playing:Bool
    let cover:NSImage?
    var duration:Double=0
    var elapsed:Double=0
    var stamp=Date()
    var rate:Double=1
    var pid:Int32=0
    var album:String=""
    var track:Track { Track(source:source,title:title,artist:artist,duration:Int(duration.rounded()),album:album) }
    func position(at date:Date) -> Double {
        let t=elapsed + (playing ? max(0,date.timeIntervalSince(stamp))*rate : 0)
        return max(0,duration>0 ? min(duration,t) : t)
    }
    static let sources = ["com.netease.163music":"网易云音乐","com.tencent.QQMusicMac":"QQ 音乐","com.tencent.qqmusic":"QQ 音乐","com.apple.Music":"音乐","com.spotify.client":"Spotify"]
    static func decode(_ value:Any?) -> Song? {
        guard let d = value as? [String:Any], let title = d["title"] as? String, !title.isEmpty,
              let id = [d["parentApplicationBundleIdentifier"],d["bundleIdentifier"]].compactMap({$0 as? String}).first(where:{sources[$0] != nil}) else { return nil }
        var cover:NSImage?
        if let s = d["artworkData"] as? String, let data = Data(base64Encoded:s) { cover = NSImage(data:data) }
        let duration=((d["durationMicros"] as? NSNumber)?.doubleValue).map{$0/1e6} ?? (d["duration"] as? NSNumber)?.doubleValue ?? 0
        let elapsed=((d["elapsedTimeMicros"] as? NSNumber)?.doubleValue).map{$0/1e6} ?? (d["elapsedTime"] as? NSNumber)?.doubleValue ?? 0
        let stamp=((d["timestampEpochMicros"] as? NSNumber)?.doubleValue).map{Date(timeIntervalSince1970:$0/1e6)} ?? Date()
        let rate=(d["playbackRate"] as? NSNumber)?.doubleValue ?? 1
        return Song(source:id,title:title,artist:d["artist"] as? String ?? "",playing:d["playing"] as? Bool ?? false,cover:cover,
                    duration:min(604800,max(0,duration)),elapsed:elapsed,stamp:stamp,rate:rate>0 ? rate : 1,pid:(d["processIdentifier"] as? NSNumber)?.int32Value ?? 0,album:d["album"] as? String ?? "")
    }
}

final class Player: ObservableObject {
    let lyrics=LyricFeed()
    let audio=AudioMeter()
    @Published var live=UserDefaults.standard.bool(forKey:"liveMusicWave")
    var demo=false
    @Published var mode=MusicMode(rawValue:UserDefaults.standard.string(forKey:"musicMode") ?? "") ?? .standard
    @Published var external=UserDefaults.standard.bool(forKey:"externalLyrics")
    @Published var song:Song?
    func sync() {
        guard !demo else {return}
        lyrics.update(mode == .lyrics ? song?.track : nil,allowExternal:external)
        let capturing=live && mode == .wave && song?.playing==true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        audio.follow(capturing ? (song?.pid ?? 0) : 0)
    }
    @Published var notice = ""
    @Published var enabled = !UserDefaults.standard.bool(forKey:"mutePlayer")
    private var stream:Process?
    private var recovery:Task<Void,Never>?
    private var reconnect:DispatchWorkItem?
    // A running client is not necessarily a Now Playing session. Keep the
    // launch badge separate from Song so it cannot start lyrics or an audio tap.
    struct NetEaseClient {
        let pid:pid_t
        let icon:NSImage?
    }
    static let netEaseID="com.netease.163music"
    @Published private(set) var netEaseClient:NetEaseClient?
    var showsMusic:Bool { song != nil || netEaseClient != nil }
    var compactMode:MusicMode { song == nil ? .standard : mode }
    private var observers=[NSObjectProtocol]()
    private var restartCount=0

    // The global stream can be empty during launch or when another app holds
    // Now Playing. Ask only running, supported players for an active session.
    static func activeSnapshot(_ source:String) -> Song? {
        let p=process(["get","--micros","--bundle-id="+source])
        let pipe=Pipe()
        p.standardOutput=pipe
        do {
            try p.run()
            let data=pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus==0,
                  let list=try JSONSerialization.jsonObject(with:data) as? [[String:Any]] else {return nil}
            return list.compactMap(Song.decode).first { $0.source==source && $0.playing }
        } catch {return nil}
    }

    private func recoverIfNeeded() {
        guard recovery==nil, let stream, enabled else {return}
        recovery=Task { @MainActor [weak self,weak stream] in
            var delay=450
            while !Task.isCancelled {
                do {try await Task.sleep(for:.milliseconds(delay))} catch {return}
                guard let self, let stream, self.stream === stream else {return}
                let active=NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
                let sources=Song.sources.keys.filter {active.contains($0)}.sorted()
                if sources.isEmpty {
                    self.song=nil; self.sync(); self.recovery=nil
                    return
                }
                let previous=self.song?.source
                let ordered=sources.sorted { $0==previous && $1 != previous }
                let snapshot=await Task.detached(priority:.utility) { () -> Song? in
                    for source in ordered {
                        if let song=Self.activeSnapshot(source) {return song}
                    }
                    return nil
                }.value
                guard !Task.isCancelled, self.stream === stream else {return}
                self.song=snapshot
                self.sync()
                // Back off when idle. A valid stream event cancels polling at once.
                delay = snapshot == nil ? min(20000,delay*3) : 3500
            }
        }
    }

    private func accept(_ update:Song?) {
        guard let update else { recoverIfNeeded(); return }
        recovery?.cancel(); recovery=nil
        restartCount=0
        song=update; notice=""; sync()
    }

    func clientChanged(id:String, pid:pid_t, icon:NSImage?, terminated:Bool) {
        guard enabled, Song.sources[id] != nil else {return}
        let previousClient=netEaseClient?.pid
        if id==Self.netEaseID {
            if terminated {
                // A late exit notification must not remove the reopened client.
                guard netEaseClient?.pid==pid else {return}
                netEaseClient=nil
            } else if netEaseClient?.pid != pid || netEaseClient?.icon == nil {
                netEaseClient=NetEaseClient(pid:pid,icon:icon)
            }
        }
        if let old=song, old.source==id, old.pid>0,
           (terminated ? old.pid==pid : id==Self.netEaseID && old.pid==previousClient && old.pid != pid) {
            song=nil; sync()
        }
        if song==nil {
            recovery?.cancel(); recovery=nil
            recoverIfNeeded()
        }
    }

    private func watchPlayers() {
        guard observers.isEmpty else {return}
        let center=NSWorkspace.shared.notificationCenter
        let events=[NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification,
                    NSWorkspace.didActivateApplicationNotification]
        observers=events.map { event in
            center.addObserver(forName:event,object:nil,queue:.main) { [weak self] note in
                guard let self, let app=note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let id=app.bundleIdentifier, Song.sources[id] != nil else {return}
                let terminated=event==NSWorkspace.didTerminateApplicationNotification
                self.clientChanged(id:id,pid:app.processIdentifier,icon:terminated ? nil : app.icon,terminated:terminated)
            }
        }
        if let app=NSRunningApplication.runningApplications(withBundleIdentifier:Self.netEaseID).first(where:{!$0.isTerminated}) {
            netEaseClient=NetEaseClient(pid:app.processIdentifier,icon:app.icon)
        }
    }

    static func process(_ args:[String]) -> Process {
        let root = Bundle.main.resourceURL!.appendingPathComponent("Media")
        let p = Process()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/perl")
        p.arguments = [root.appendingPathComponent("mediaremote-adapter.pl").path,root.appendingPathComponent("MediaRemoteAdapter.framework").path] + args
        p.standardError = FileHandle.nullDevice
        return p
    }
    func start() {
        guard enabled, stream == nil else { return }
        let p = Self.process(["stream","--no-diff","--micros","--debounce=150"])
        let pipe = Pipe()
        p.standardOutput = pipe
        do { try p.run() } catch { notice = "音乐服务启动失败"; return }
        stream = p; notice = ""
        watchPlayers()
        recoverIfNeeded()
        DispatchQueue.global(qos:.utility).async { [weak self] in
            var buffer = Data()
            while true {
                let chunk = pipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of:10) {
                    let line = buffer[..<end]
                    if let body = try? JSONSerialization.jsonObject(with:line) as? [String:Any] {
                        let update = Song.decode(body["payload"])
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.stream === p else { return }
                            self.accept(update)
                        }
                    }
                    buffer.removeSubrange(...end)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stream === p else { return }
                self.recovery?.cancel(); self.recovery=nil
                self.stream=nil; self.song=nil; self.sync()
                guard self.restartCount<3 else { self.notice="音乐服务已断开，请在菜单栏重开"; return }
                self.restartCount+=1
                let retry=DispatchWorkItem { [weak self] in self?.start() }
                self.reconnect=retry
                DispatchQueue.main.asyncAfter(deadline:.now()+Double(self.restartCount),execute:retry)
            }
        }
    }
    func stop() {
        for observer in observers {NSWorkspace.shared.notificationCenter.removeObserver(observer)}
        observers.removeAll()
        netEaseClient=nil
        reconnect?.cancel(); reconnect=nil; restartCount=0
        recovery?.cancel(); recovery=nil
        let p = stream
        stream = nil; song = nil; notice = ""; sync()
        if p?.isRunning == true { p?.terminate() }
    }
    func control(_ code:Int) {
        guard let expected = song?.source, let stream, [2,4,5].contains(code) else { return }
        DispatchQueue.global(qos:.userInitiated).async {
            let p = Self.process(["get","--no-artwork"])
            let pipe = Pipe(); p.standardOutput = pipe
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let active = try JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed)
                guard Song.decode(active)?.source == expected, stream.isRunning else { throw Failure("播放来源已切换") }
                let cmd = Self.process(["send",String(code)])
                cmd.standardOutput = FileHandle.nullDevice
                try cmd.run(); cmd.waitUntilExit()
                guard cmd.terminationStatus == 0 else { throw Failure("播放器未响应") }
            } catch {
                DispatchQueue.main.async { if self.stream === stream { self.notice = "控制失败，请检查当前播放器" } }
            }
        }
    }
}
