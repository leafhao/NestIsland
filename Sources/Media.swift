import AppKit
import Combine

enum MusicMode:String, CaseIterable {
    case standard,wave,lyrics
    var label:String { switch self {case .standard:return "标准";case .wave:return "声波";case .lyrics:return "歌词"} }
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
    var track:Track { Track(source:source,title:title,artist:artist,duration:Int(duration.rounded())) }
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
                    duration:min(604800,max(0,duration)),elapsed:elapsed,stamp:stamp,rate:rate>0 ? rate : 1,pid:(d["processIdentifier"] as? NSNumber)?.int32Value ?? 0)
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
                            self.song = update; self.notice = ""; self.sync()
                        }
                    }
                    buffer.removeSubrange(...end)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stream === p else { return }
                self.stream = nil; self.song = nil; self.sync(); self.notice = "音乐服务已断开，请在菜单栏重开"
            }
        }
    }
    func stop() {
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
