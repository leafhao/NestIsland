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
    static let otherSources = [
        "com.apple.podcasts":"播客","com.apple.iBooksX":"图书","com.apple.TV":"Apple TV",
        "com.apple.QuickTimePlayerX":"QuickTime Player","com.colliderli.iina":"IINA","org.videolan.vlc":"VLC",
        "com.apple.Safari":"Safari","com.google.Chrome":"Chrome","com.microsoft.edgemac":"Edge","org.mozilla.firefox":"Firefox"
    ]
    var isMusic:Bool { Self.sources[source] != nil }
    var sourceName:String { Self.sources[source] ?? Self.otherSources[source] ?? "" }
    var fallbackIcon:String {
        switch source {
        case "com.apple.podcasts": return "dot.radiowaves.left.and.right"
        case "com.apple.iBooksX": return "book.fill"
        default: return isMusic ? "music.note" : "play.rectangle.fill"
        }
    }
    static func decode(_ value:Any?,includingOther:Bool=false) -> Song? {
        guard let d=value as? [String:Any],let title=(d["title"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),
              !title.isEmpty else {return nil}
        let ids=[d["parentApplicationBundleIdentifier"],d["bundleIdentifier"]].compactMap{$0 as? String}
        guard let id=ids.first(where:{ sources[$0] != nil || otherSources[$0] != nil }),
              sources[id] != nil || includingOther else {return nil}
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
    @Published var includeOther=UserDefaults.standard.bool(forKey:"includeOtherMedia")
    @Published var song:Song?
    var compactMode:MusicMode {song?.isMusic==true ? mode : .standard}
    var lyricTrack:Track? {compactMode == .lyrics ? song?.track : nil}
    private var pauseTimeout:DispatchWorkItem?
    private let pauseGrace:TimeInterval

    init(pauseGrace:TimeInterval=30) {self.pauseGrace=pauseGrace}

    func sync() {
        guard !demo else {return}
        lyrics.update(lyricTrack,allowExternal:external)
        let capturing=live && compactMode == .wave && song?.playing==true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        audio.follow(capturing ? (song?.pid ?? 0) : 0)
    }
    @Published var notice = ""
    @Published var enabled = !UserDefaults.standard.bool(forKey:"mutePlayer")
    private var stream:Process?
    // Only retain a non-music payload while it owns the system session.
    // A background session must be re-read before it can reappear.
    private var otherSession:Song?
    private var lastOtherSource:String?
    @Published private(set) var prefersMusic=false
    private var recovery:Task<Void,Never>?
    private var reconnect:DispatchWorkItem?
    static let netEaseID="com.netease.163music"
    private var clientPIDs=[String:pid_t]()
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
            return list.compactMap { Song.decode($0,includingOther:Song.otherSources[source] != nil) }.first { $0.source==source && $0.playing }
        } catch {return nil}
    }

    private func cancelRecovery() {
        recovery?.cancel()
        recovery=nil
    }

    // A browser can own the global media keys while music is still audible.
    // Reuse the recovery loop so repeated browser events never restart its timer.
    private func recoverIfNeeded() {
        guard recovery==nil, let stream, enabled else {return}
        recovery=Task { @MainActor [weak self,weak stream] in
            var delay=450
            while !Task.isCancelled {
                do {try await Task.sleep(for:.milliseconds(delay))} catch {return}
                guard let self, let stream, self.stream === stream else {return}
                let active=Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
                let previous=self.song?.source
                let sources=Song.sources.keys.filter {active.contains($0)}.sorted()
                let ordered=sources.sorted { $0==previous && $1 != previous }
                let snapshot=await Task.detached(priority:.utility) { () -> Song? in
                    for source in ordered {
                        if let song=Self.activeSnapshot(source) {return song}
                    }
                    return nil
                }.value
                guard !Task.isCancelled, self.stream === stream else {return}
                // When music owned the global session, the former video may
                // have stopped in the background. Re-read it instead of replaying
                // its last event, and keep verifying until the stream takes over.
                if snapshot==nil,self.includeOther,self.otherSession==nil,let source=self.lastOtherSource {
                    let other=await Task.detached(priority:.utility) {Self.activeSnapshot(source)}.value
                    guard !Task.isCancelled, self.stream === stream else {return}
                    if self.otherSession==nil && self.lastOtherSource==source {
                        if let other {
                            self.display(other)
                            delay=3500
                            continue
                        }
                        self.lastOtherSource=nil
                    }
                }
                self.reconcileMusic(snapshot)
                if ordered.isEmpty {self.recovery=nil;return}
                delay = snapshot == nil ? min(20000,delay*3) : 3500
            }
        }
    }

    func reconcileMusic(_ snapshot:Song?) {
        if let snapshot,snapshot.isMusic,snapshot.playing {
            display(snapshot)
        } else if let otherSession,includeOther {
            if song?.isMusic != false {display(otherSession)}
        } else if song?.playing==true {
            display(nil)
        }
    }

    private func display(_ value:Song?) {
        if value?.playing != false {
            pauseTimeout?.cancel()
            pauseTimeout=nil
        }
        prefersMusic=value?.isMusic==true && otherSession != nil
        song=value
        notice=""
        sync()
    }

    // Only a pause following actual playback gets a brief resume window.
    // Repeated metadata updates must not extend it or resurrect an idle card.
    func accept(_ update:Song?) {
        guard enabled else {return}
        guard let update,update.isMusic || includeOther else {
            otherSession=nil
            prefersMusic=false
            recoverIfNeeded()
            return
        }
        if !update.isMusic {
            if update.playing {
                otherSession=update
                lastOtherSource=update.source
                restartCount=0
                if song?.isMusic==true && song?.playing==true {
                    prefersMusic=true
                } else {display(update)}
                recoverIfNeeded()
                return
            }
            if otherSession?.source==update.source && otherSession?.title != update.title {return}
            if otherSession?.source==update.source {otherSession=nil; prefersMusic=false}
            if lastOtherSource==update.source {lastOtherSource=nil}
        } else if update.playing {
            otherSession=nil
        }
        if !update.playing {
            guard let current=song,current.source==update.source,current.title==update.title else {
                recoverIfNeeded()
                return
            }
            if update.isMusic,let otherSession {
                display(otherSession)
                recoverIfNeeded()
                return
            }
            if pauseTimeout==nil {
                let timeout=DispatchWorkItem { [weak self] in
                    guard let self,self.song?.playing==false else {return}
                    self.display(nil)
                    self.recoverIfNeeded()
                }
                pauseTimeout=timeout
                DispatchQueue.main.asyncAfter(deadline:.now()+pauseGrace,execute:timeout)
            }
        }
        if update.playing {cancelRecovery()}
        restartCount=0
        display(update)
        if !update.playing && update.isMusic && lastOtherSource != nil {recoverIfNeeded()}
    }

    func clientChanged(id:String, pid:pid_t, terminated:Bool) {
        guard enabled,Song.sources[id] != nil || (includeOther && Song.otherSources[id] != nil) else {return}
        if terminated {
            if let known=clientPIDs[id],known != pid {return}
            clientPIDs[id]=nil
            if lastOtherSource==id {lastOtherSource=nil}
            if otherSession?.source==id {otherSession=nil; prefersMusic=false}
            if song?.source==id || Song.sources[id] != nil {cancelRecovery()}
        } else {
            if clientPIDs[id] != pid && Song.sources[id] != nil {cancelRecovery()}
            clientPIDs[id]=pid
        }
        if let old=song,old.source==id,
           (terminated || (old.pid>0 && old.pid != pid && id==Self.netEaseID)) {
            display(otherSession)
        }
        if song==nil || song?.isMusic==false || prefersMusic {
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
                      let id=app.bundleIdentifier else {return}
                let terminated=event==NSWorkspace.didTerminateApplicationNotification
                self.clientChanged(id:id,pid:app.processIdentifier,terminated:terminated)
            }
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
        let allowOther=includeOther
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
                        let update = Song.decode(body["payload"],includingOther:allowOther)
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
                self.cancelRecovery(); self.otherSession=nil; self.lastOtherSource=nil
                self.stream=nil; self.display(nil)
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
        clientPIDs.removeAll()
        reconnect?.cancel(); reconnect=nil; restartCount=0
        cancelRecovery(); otherSession=nil; lastOtherSource=nil
        let p = stream
        stream = nil; display(nil)
        if p?.isRunning == true { p?.terminate() }
    }
    static func seekArguments(song:Song,seconds:Double) -> [String]? {
        guard song.isMusic,song.duration>0,song.duration<=604800,seconds.isFinite else {return nil}
        let position=min(song.duration,max(0,seconds))
        return ["seek",String(Int64((position*1e6).rounded()))]
    }
    static func matches(_ target:Song,active:Song?,seeking:Bool) -> Bool {
        guard let active,active.source==target.source else {return false}
        if !seeking {return true}
        return target.track==active.track && (target.pid<=0 || active.pid==target.pid)
    }
    func seek(_ seconds:Double,from target:Song) {
        guard !prefersMusic,!demo,Self.matches(target,active:song,seeking:true),
              let args=Self.seekArguments(song:target,seconds:seconds) else {return}
        send(args,to:target,seeking:true)
    }
    func control(_ code:Int) {
        guard !prefersMusic,let song,code==2 || (song.isMusic && [4,5].contains(code)) else {return}
        send(["send",String(code)],to:song,seeking:false)
    }
    private func send(_ arguments:[String],to song:Song,seeking:Bool) {
        guard let stream else {return}
        DispatchQueue.global(qos:.userInitiated).async {
            let p = Self.process(["get","--no-artwork"])
            let pipe = Pipe(); p.standardOutput = pipe
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let active = try JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed)
                guard Self.matches(song,active:Song.decode(active,includingOther:!song.isMusic),seeking:seeking),stream.isRunning else { throw Failure("播放来源已切换") }
                let cmd = Self.process(arguments)
                cmd.standardOutput = FileHandle.nullDevice
                try cmd.run(); cmd.waitUntilExit()
                guard cmd.terminationStatus == 0 else { throw Failure("播放器未响应") }
            } catch {
                DispatchQueue.main.async { if self.stream === stream,self.song?.track==song.track { self.notice = seeking ? "无法跳转，请检查播放器" : "控制失败，请检查当前播放器" } }
            }
        }
    }
}
