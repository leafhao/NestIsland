import AppKit
import CoreText
import SQLite3
import Combine

struct LyricLine: Equatable {
    let start: TimeInterval
    let text: String
    static let compactWidth:CGFloat = 86
    static let pointSize:CGFloat = 12
    let pages:[String]

    init(start:TimeInterval,text:String) {
        self.start=start; self.text=text
        // Break once when loading the LRC, keeping words and graphemes intact.
        let styled=NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:Self.pointSize,weight:.medium)])
        let layout=CTTypesetterCreateWithAttributedString(styled)
        let raw=text as NSString
        var parts=[String](), pos=0
        while pos<raw.length {
            var count=CTTypesetterSuggestLineBreak(layout,pos,Self.compactWidth)
            if count <= 0 { count=raw.rangeOfComposedCharacterSequence(at:pos).length }
            if pos+count<raw.length {
                // Allow a small font adjustment for a final word or punctuation.
                let wider=CTTypesetterSuggestLineBreak(layout,pos,Self.compactWidth+Self.pointSize)
                if wider>count {
                    let last=raw.substring(with:raw.rangeOfComposedCharacterSequence(at:pos+wider-1))
                    if pos+wider==raw.length || "，。？！、；：…,.?!".contains(last) { count=wider }
                }
            }
            if (1...2).contains(raw.length-pos-count) && count>=5 {
                let shorter=CTTypesetterSuggestLineBreak(layout,pos,Self.compactWidth*0.74)
                let next=pos+shorter
                if shorter>0 && shorter<count && next+CTTypesetterSuggestLineBreak(layout,next,Self.compactWidth)>=raw.length {
                    count=shorter
                }
            }
            let part=raw.substring(with:NSRange(location:pos,length:count)).trimmingCharacters(in:.whitespaces)
            if !part.isEmpty {parts.append(part)}
            pos+=count
        }
        pages=parts.isEmpty ? [text] : parts
    }

    func page(at time:TimeInterval, until end:TimeInterval) -> String {
        guard pages.count>1 else {return text}
        let span=end>start ? min(end-start,Double(pages.count)*3) : Double(pages.count)*2
        let progress=min(1,max(0,(time-start)/span))
        return pages[min(pages.count-1,Int(progress*Double(pages.count)))]
    }
}

enum TimedLyrics {
    static let timeTag = try! NSRegularExpression(pattern:#"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    static let offsetTag = try! NSRegularExpression(pattern:#"(?i)\[offset:\s*([-+]?\d+)\]"#)
    static func parse(_ raw:String) -> [LyricLine] {
        guard raw.utf8.count < 1_000_000 else { return [] }
        var offset=0.0, result=[LyricLine]()
        let ns=raw as NSString
        if let tag=offsetTag.firstMatch(in:raw,range:NSRange(location:0,length:ns.length)) {
            offset=(Double(ns.substring(with:tag.range(at:1))) ?? 0)/1000
        }
        for row in raw.split(whereSeparator: {$0.isNewline}) {
            let value=String(row), s=value as NSString
            let matches=timeTag.matches(in:value,range:NSRange(location:0,length:s.length))
            guard let last=matches.last else {continue}
            let line=s.substring(from:NSMaxRange(last.range)).trimmingCharacters(in:.whitespaces)
            if line.isEmpty || line.count > 400 {continue}
            for tag in matches {
                guard let minute=Int(s.substring(with:tag.range(at:1))),
                      let second=Int(s.substring(with:tag.range(at:2))),second<60 else {continue}
                let f=tag.range(at:3)
                let fraction=f.location == NSNotFound ? 0 : Double("0."+s.substring(with:f)) ?? 0
                result.append(.init(start:max(0,Double(minute*60+second)+fraction-offset),text:line))
            }
        }
        return result.sorted{$0.start<$1.start}
    }
    static func current(_ lines:[LyricLine], at seconds:TimeInterval) -> LyricLine? {
        index(lines,at:seconds).map {lines[$0]}
    }
    static func index(_ lines:[LyricLine], at seconds:TimeInterval) -> Int? {
        var lo=0, hi=lines.count
        while lo<hi {
            let mid=(lo+hi)/2
            if lines[mid].start <= seconds { lo=mid+1 } else { hi=mid }
        }
        return lo==0 ? nil : lo-1
    }
}

struct Track:Hashable {
    let source:String
    let title:String
    let artist:String
    let duration:Int
    var netease:Bool { source == "com.netease.163music" }
    func fits(title other:String, artists:[String], seconds:Double) -> Bool {
        guard title.caseInsensitiveCompare(other) == .orderedSame,
              seconds.isFinite, duration>0, abs(seconds-Double(duration))<3 else {return false}
        return artists.contains { !$0.isEmpty && (artist.localizedCaseInsensitiveContains($0) || (!artist.isEmpty && $0.localizedCaseInsensitiveContains(artist))) }
    }

    // Match only the current title. Never enumerate the listening history or read account settings.
    func localNetEaseID(at path:String?=nil) -> String? {
        guard netease, !artist.isEmpty else {return nil}
        let url=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.netease.163music/Documents/storage/sqlite_storage.sqlite3")
        var db:OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path ?? url.path,&db,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil)==SQLITE_OK else {return nil}
        sqlite3_busy_timeout(db,80)
        for table in ["historyTracks","dbTrack"] {
            var q:OpaquePointer?
            defer { sqlite3_finalize(q) }
            let sql="SELECT jsonStr FROM \(table) WHERE json_valid(jsonStr) AND json_extract(jsonStr,'$.name')=? COLLATE NOCASE LIMIT 12"
            guard sqlite3_prepare_v2(db,sql,-1,&q,nil)==SQLITE_OK else {continue}
            guard sqlite3_bind_text(q,1,title,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK else {continue}
            while sqlite3_step(q)==SQLITE_ROW {
                guard let raw=sqlite3_column_text(q,0),
                      let obj=try? JSONSerialization.jsonObject(with:Data(String(cString:raw).utf8)) as? [String:Any],
                      let name=obj["name"] as? String, let artists=obj["artists"] as? [[String:Any]],
                      let ms=obj["duration"] as? Double, fits(title:name,artists:artists.compactMap{$0["name"] as? String},seconds:ms/1000) else {continue}
                let id=obj["id"] as? String ?? (obj["id"] as? NSNumber)?.stringValue
                if let id, let n=Int64(id), n>0 {return String(n)}
            }
        }
        return nil
    }
}

final class LyricFeed:ObservableObject {
    @Published private(set) var lines=[LyricLine]()
    @Published private(set) var status=""
    private var current:Track?
    private var job:Task<Void,Never>?
    private var serial=UUID()
    private var cache=[Track:[LyricLine]]()
    private static let session=URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)

    private static func request(_ url:URL) async throws -> Any {
        try Task.checkCancellation()
        var r=URLRequest(url:url,timeoutInterval:8)
        r.setValue("NestIsland/0.2.7 (macOS)",forHTTPHeaderField:"User-Agent")
        let (data,response)=try await session.data(for:r)
        guard (response as? HTTPURLResponse)?.statusCode==200,data.count<4_000_000 else {throw URLError(.badServerResponse)}
        return try JSONSerialization.jsonObject(with:data)
    }
    static func netEaseURL(_ id:String) -> URL? {
        guard let number=Int64(id), number>0 else {return nil}
        // A matching lyric version can return an empty body. We need the full LRC.
        return URL(string:"https://music.163.com/api/song/lyric?id=\(number)&lv=-1&kv=-1&tv=-1")
    }
    static func netEase(_ id:String) async throws -> [LyricLine] {
        guard let url=netEaseURL(id) else {return []}
        let response=try await request(url) as? [String:Any]
        guard let obj=response?["lrc"] as? [String:Any],let text=obj["lyric"] as? String else {return []}
        return TimedLyrics.parse(text)
    }
    private static func lrclib(_ track:Track) async throws -> [LyricLine] {
        guard !track.artist.isEmpty, var parts=URLComponents(string:"https://lrclib.net/api/search") else {return []}
        parts.queryItems=[URLQueryItem(name:"track_name",value:track.title),URLQueryItem(name:"artist_name",value:track.artist)]
        guard let url=parts.url,let list=try await request(url) as? [[String:Any]] else {return []}
        for entry in list {
            guard let name=entry["trackName"] as? String,let artist=entry["artistName"] as? String,
                  let duration=entry["duration"] as? Double,track.fits(title:name,artists:[artist],seconds:duration),
                  let text=entry["syncedLyrics"] as? String else {continue}
            let lines=TimedLyrics.parse(text)
            if !lines.isEmpty {return lines}
        }
        return []
    }
    func update(_ track:Track?, allowExternal:Bool, retry:Bool=false) {
        guard retry || track != current else {return}
        current=track; job?.cancel(); serial=UUID()
        let ticket=serial
        lines=[]; status=""
        guard let track else {return}
        if let hit=cache[track] {lines=hit;return}
        status="正在匹配歌词…"
        job=Task { [weak self] in
            var result=[LyricLine]()
            var failed=false
            var matched=track.localNetEaseID()
            // The playback event may arrive before the client commits the track.
            if matched == nil && track.netease && !track.artist.isEmpty && track.duration>0 {
                do { try await Task.sleep(for:.milliseconds(1100)) } catch {return}
                matched=track.localNetEaseID()
            }
            if let id=matched {
                do {result=try await Self.netEase(id)} catch {failed=true}
            }
            if result.isEmpty && allowExternal && !Task.isCancelled {
                do {result=try await Self.lrclib(track)} catch {failed=true}
            }
            guard !Task.isCancelled else {return}
            await MainActor.run { [weak self, result, failed] in
                guard let self,self.serial==ticket else {return}
                self.lines=result
                if !result.isEmpty {
                    if self.cache.count>=24 { self.cache.removeAll(keepingCapacity:true) }
                    self.cache[track]=result
                    self.status=""
                } else if failed { self.status="歌词获取失败 · 点此重试" }
                else if !allowExternal { self.status="无匹配歌词 · 菜单可开启 LRCLIB" }
                else { self.status="暂无同步歌词 · 点此重试" }
            }
        }
    }
    func preview(_ rows:[LyricLine]) { lines=rows;status="" }
}
