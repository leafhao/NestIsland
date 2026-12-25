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
    static let timeTag = try! NSRegularExpression(pattern:#"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    static let wordTag = try! NSRegularExpression(pattern:#"<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>"#)
    static let offsetTag = try! NSRegularExpression(pattern:#"(?i)\[offset:\s*([-+]?\d+)\]"#)
    static func parse(_ raw:String) -> [LyricLine] {
        guard raw.utf8.count < 1_000_000 else { return [] }
        var offset=0.0, result=[LyricLine]()
        let ns=raw as NSString
        if let tag=offsetTag.firstMatch(in:raw,range:NSRange(location:0,length:ns.length)) {
            offset=(Double(ns.substring(with:tag.range(at:1))) ?? 0)/1000
        }
        for row in raw.split(whereSeparator: {$0.isNewline}) {
            let value=String(row).trimmingCharacters(in:.whitespaces.union(CharacterSet(charactersIn:"\u{FEFF}\u{200B}")))
            let range=NSRange(value.startIndex...,in:value)
            let matches=timeTag.matches(in:value,range:range)
            guard let first=matches.first, first.range.location==0 else {continue}
            let s=value as NSString
            // Adjacent opening tags repeat a line. Tags after the first word
            // are word timings and must not replace the text before them.
            var prefixEnd=NSMaxRange(first.range), repeats=1
            for tag in matches.dropFirst() {
                let gap=NSRange(location:prefixEnd,length:tag.range.location-prefixEnd)
                guard s.substring(with:gap).allSatisfy({$0.isWhitespace}) else {break}
                prefixEnd=NSMaxRange(tag.range)
                repeats+=1
            }
            let body=timeTag.stringByReplacingMatches(in:value,range:range,withTemplate:"")
            let line=wordTag.stringByReplacingMatches(in:body,range:NSRange(body.startIndex...,in:body),withTemplate:"")
                .trimmingCharacters(in:.whitespaces)
            guard line.count<=400, repeats<=128 else {continue}
            for tag in matches.prefix(repeats) {
                guard let minute=Int(s.substring(with:tag.range(at:1))),
                      let second=Int(s.substring(with:tag.range(at:2))),second<60 else {continue}
                let f=tag.range(at:3)
                let fraction=f.location == NSNotFound ? 0 : Double("0."+s.substring(with:f)) ?? 0
                result.append(.init(start:max(0,Double(minute*60+second)+fraction-offset),text:line))
            }
        }
        // Empty timestamps explicitly end a line during a rest. A real line
        // at the same time wins, including after clamping a positive offset.
        guard result.contains(where:{!$0.text.isEmpty}) else {return []}
        return result.sorted {
            $0.start == $1.start ? $0.text.isEmpty && !$1.text.isEmpty : $0.start < $1.start
        }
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
        return lo==0 || lines[lo-1].text.isEmpty ? nil : lo-1
    }
}

struct Track:Hashable {
    let source:String
    let title:String
    let artist:String
    let duration:Int
    var album:String = ""
    var netease:Bool { source == "com.netease.163music" }

    // Preserve version markers like Live / Remix while tolerating variations in
    // spaces, case and full-width punctuation between Now Playing and the client.
    static func canonical(_ text:String) -> String {
        text.folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .filter { !$0.isWhitespace && $0 != "\u{200B}" }
    }
    private static func artistNames(_ value:String) -> Set<String> {
        let separators=CharacterSet(charactersIn:"/、,，&;；")
        return Set(value.components(separatedBy:separators).map(canonical)).subtracting([""])
    }

    func fits(title other:String, artists:[String], seconds:Double) -> Bool {
        score(title:other,artists:artists,seconds:seconds,album:"") != nil
    }

    // Use the same ordering for queue, library and fallback search results.
    // Missing metadata is common. Reject explicit conflicts, tolerate subsets.
    fileprivate func score(title other:String, artists:[String], seconds:Double, album record:String) -> Double? {
        ranking(title:other,artists:artists,seconds:seconds,album:record)?.score
    }

    private func ranking(title other:String, artists:[String], seconds:Double, album record:String) -> (score:Double,exact:Bool)? {
        guard !title.isEmpty, Self.canonical(title)==Self.canonical(other),
              seconds.isFinite, seconds>0, duration>0, abs(seconds-Double(duration))<3 else {return nil}
        let names=Self.artistNames(artist)
        let candidate=artists.reduce(into:Set<String>()) { $0.formUnion(Self.artistNames($1)) }
        guard !names.isEmpty, !candidate.isEmpty,
              names.isSubset(of:candidate) || candidate.isSubset(of:names) else {return nil}
        let known = !album.isEmpty && !record.isEmpty
        guard !known || Self.canonical(album)==Self.canonical(record) else {return nil}
        let delta=abs(seconds-Double(duration))
        let exact=known && !Self.canonical(album).isEmpty && names==candidate && delta<=0.75
        return ((known ? 8.0 : 0) + (names==candidate ? 4.0 : 0) - delta,exact)
    }

    private struct Match {
        let id:String
        let score:Double
        let exact:Bool
    }

    private func match(_ obj:[String:Any]) -> Match? {
        guard let name=obj["name"] as? String,
              let artists=(obj["artists"] ?? obj["ar"]) as? [[String:Any]],
              let ms=(obj["duration"] ?? obj["dt"]) as? Double,
              let rank=ranking(title:name,artists:artists.compactMap{$0["name"] as? String},seconds:ms/1000,
                              album:((obj["album"] ?? obj["al"]) as? [String:Any])?["name"] as? String ?? ""),
              let id=obj["id"] as? String ?? (obj["id"] as? NSNumber)?.stringValue,
              let n=Int64(id), n>0 else {return nil}
        return Match(id:String(n),score:rank.score,exact:rank.exact)
    }

    // Some streamed tracks only exist in the active queue. Match locally and
    // discard the queue immediately. No other entry is requested or cached.
    private func queueMatches(at url:URL) -> [Match] {
        guard netease, !artist.isEmpty, duration>0,
              let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size<=8_000_000,
              let data=try? Data(contentsOf:url), data.count<=8_000_000,
              let root=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else {return []}
        // Private FM keeps the current song directly in queue[currentIndex].
        // Never guess another FM entry if the pointer is stale or malformed.
        if let queue=root["queue"] as? [Any] {
            guard let index=root["currentIndex"] as? Int, queue.indices.contains(index),
                  let current=queue[index] as? [String:Any] else {return []}
            return match(current).map {[$0]} ?? []
        }
        guard let entries=root["list"] as? [Any] else {return []}
        var matches=[Match]()
        for case let entry as [String:Any] in entries {
            guard entry["resourceType"] as? String == "track",
                  let track=entry["track"] as? [String:Any], let candidate=match(track) else {continue}
            matches.append(candidate)
        }
        return matches.sorted{$0.score>$1.score}
    }

    func queuedNetEaseID(at url:URL) -> String? {queueMatches(at:url).first?.id}

    private func queueFiles(in folder:URL) -> [URL] {
        let recent=["playingList","fmPlay"].compactMap { name -> (URL,Date)? in
            let url=folder.appendingPathComponent(name)
            guard let date=try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate else {return nil}
            return (url,date)
        }.sorted { $0.1>$1.1 }
        return recent.map{$0.0}
    }

    func activeNetEaseID(in folder:URL) -> String? {
        for url in queueFiles(in:folder) {
            if let id=queuedNetEaseID(at:url) {return id}
        }
        return nil
    }

    private var storage:URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.netease.163music/Documents/storage")
    }
    func localNetEaseID(at path:String?=nil) -> String? {
        guard netease,!artist.isEmpty,duration>0 else {return nil}
        if path==nil,let id=activeNetEaseID(in:storage.appendingPathComponent("file_storage/webdata/file")) {return id}
        return libraryMatches(at:path ?? storage.appendingPathComponent("sqlite_storage.sqlite3").path).first?.id
    }

    // Scan the library only after an empty timed result. Never search the
    // network by title or consult upcoming private FM entries.
    func alternateIDs(excluding primary:String,folder:URL?=nil,database:String?=nil) -> [String] {
        guard netease,!artist.isEmpty,duration>0,!Self.canonical(album).isEmpty else {return []}
        var seen:Set<String>=[primary], ids=[String]()
        func append(_ matches:[Match]) {
            for match in matches where match.exact && seen.insert(match.id).inserted {
                ids.append(match.id)
                if ids.count==2 {break}
            }
        }
        for url in queueFiles(in:folder ?? storage.appendingPathComponent("file_storage/webdata/file")) {
            append(queueMatches(at:url))
            if ids.count==2 {return ids}
        }
        append(libraryMatches(at:database ?? storage.appendingPathComponent("sqlite_storage.sqlite3").path))
        return ids
    }

    private func libraryMatches(at path:String) -> [Match] {
        var db:OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path,&db,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil)==SQLITE_OK else {return []}
        sqlite3_busy_timeout(db,80)
        // NOCASE ignores only ASCII case. Match the queue's title rules
        // before selecting any JSON records from this read-only connection.
        guard sqlite3_create_collation(db,"NEST_TITLE",SQLITE_UTF8,nil,{ _,n1,p1,n2,p2 in
            let a=Track.canonical(String(decoding:UnsafeRawBufferPointer(start:p1,count:Int(n1)),as:UTF8.self))
            let b=Track.canonical(String(decoding:UnsafeRawBufferPointer(start:p2,count:Int(n2)),as:UTF8.self))
            return a==b ? 0 : (a<b ? -1 : 1)
        })==SQLITE_OK else {return []}
        var matches=[Match]()
        for table in ["historyTracks","dbTrack"] {
            var q:OpaquePointer?
            defer { sqlite3_finalize(q) }
            let sql="SELECT jsonStr FROM \(table) WHERE json_valid(jsonStr) AND json_extract(jsonStr,'$.name')=? COLLATE NEST_TITLE"
            guard sqlite3_prepare_v2(db,sql,-1,&q,nil)==SQLITE_OK else {continue}
            guard sqlite3_bind_text(q,1,title.trimmingCharacters(in:.whitespacesAndNewlines),-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK else {continue}
            while sqlite3_step(q)==SQLITE_ROW {
                guard let raw=sqlite3_column_text(q,0),
                      let obj=try? JSONSerialization.jsonObject(with:Data(String(cString:raw).utf8)) as? [String:Any],
                      let candidate=match(obj) else {continue}
                matches.append(candidate)
            }
        }
        return matches.sorted{$0.score>$1.score}
    }
}

final class LyricFeed:ObservableObject {
    @Published private(set) var lines=[LyricLine]()
    enum Status:String {
        case ready=""
        case loading="正在匹配歌词…"
        case instrumental="♪ 纯音乐，请欣赏"
        case unmatched="未匹配到网易云歌曲 · 点此重试"
        case failed="歌词获取失败 · 点此重试"
        case disabled="可在音乐设置中开启 LRCLIB"
        case unsynced="暂无带时间轴的歌词 · 点此重试"

        var canRetry:Bool { self == .unmatched || self == .failed || self == .unsynced }
        func label(title:String, compact:Bool) -> String {
            if self == .instrumental && compact {return "♪ 纯音乐"}
            return self == .ready || compact ? title : rawValue
        }
    }
    @Published private(set) var status:Status = .ready
    private var current:Track?
    private var externalEnabled=false
    private let externalLookup:(Track) async throws -> [LyricLine]

    private let resolve:(Track)->String?
    private let alternatives:(Track,String)->[String]
    private let lookup:(String) async throws -> [LyricLine]
    init(resolve:@escaping (Track)->String? = {$0.localNetEaseID()},
         alternatives:@escaping (Track,String)->[String] = {$0.alternateIDs(excluding:$1)},
         lookup:@escaping (String) async throws -> [LyricLine] = LyricFeed.netEase,
         externalLookup:@escaping (Track) async throws -> [LyricLine] = LyricFeed.lrclib) {
        self.resolve=resolve
        self.alternatives=alternatives
        self.lookup=lookup
        self.externalLookup=externalLookup
    }
    private var job:Task<Void,Never>?
    private var serial=UUID()
    private var cache=[Track:[LyricLine]]()
    private static let session=URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)

    private static func request(_ url:URL) async throws -> Any {
        try Task.checkCancellation()
        var r=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:8)
        r.setValue("NestIsland/0.2.17 (macOS)",forHTTPHeaderField:"User-Agent")
        let (data,response)=try await session.data(for:r)
        guard (response as? HTTPURLResponse)?.statusCode==200,data.count<4_000_000 else {throw URLError(.badServerResponse)}
        return try JSONSerialization.jsonObject(with:data)
    }
    static func netEaseURL(_ id:String, alternate:Bool=false) -> URL? {
        guard let number=Int64(id), number>0 else {return nil}
        // A matching lyric version can return an empty body. We need the full LRC.
        let endpoint=alternate ? "lyric/v1" : "lyric"
        return URL(string:"https://music.163.com/api/song/\(endpoint)?id=\(number)&lv=-1&kv=-1&tv=-1")
    }
    enum LookupError:Error { case instrumental }
    private static let credit = try! NSRegularExpression(
        pattern:#"^(?:(?:作词|作曲|作詞|词曲|詞曲|编曲|編曲|制作人|混音|录音|母带|演唱|出品|词|詞|曲|OP|SP|lyrics(?: by)?|composed by|arranged by|produced by)\s*[/、&]?\s*){1,4}[:：]"#,
        options:.caseInsensitive)

    // Classify the entire response. A credit or a placeholder by itself must
    // never prevent fallback to another timed source.
    private static func content(_ raw:String, instrumental:Bool) throws -> [LyricLine] {
        let lines=TimedLyrics.parse(raw)
        var notice=instrumental, hasBody=false
        var usable=[LyricLine]()
        for line in lines {
            let text=line.text
            if text.isEmpty {usable.append(line);continue}
            let marker=text.lowercased().filter { $0.isLetter || $0.isNumber }
            if ["纯音乐请欣赏","純音樂請欣賞","纯音乐敬请欣赏","instrumental"].contains(marker) {
                notice=true
                continue
            }
            if ["暂无歌词","暫無歌詞","暂无同步歌词","暂时没有歌词","nolyrics","nolyricsavailable"].contains(marker) {continue}
            if credit.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) == nil {hasBody=true}
            usable.append(line)
        }
        if hasBody {return usable}
        if notice {throw LookupError.instrumental}
        return []
    }

    static func parseNetEase(_ response:[String:Any]) throws -> [LyricLine] {
        if let code=response["code"] as? Int, code != 200 {throw URLError(.badServerResponse)}
        let text=(response["lrc"] as? [String:Any])?["lyric"] as? String ?? ""
        let flag=response["nolyric"] as? Bool == true || response["pureMusic"] as? Bool == true
        return try content(text,instrumental:flag)
    }
    static func netEase(_ id:String) async throws -> [LyricLine] {
        for alternate in [false,true] {
            guard let url=netEaseURL(id,alternate:alternate) else {return []}
            guard let response=try await request(url) as? [String:Any] else {throw URLError(.cannotParseResponse)}
            let lines=try parseNetEase(response)
            if !lines.isEmpty || response["uncollected"] as? Bool == true {return lines}
        }
        return []
    }
    static func lrclibURL(_ track:Track) -> URL? {
        guard !track.artist.isEmpty, !track.title.isEmpty, track.duration>0,
              var parts=URLComponents(string:"https://lrclib.net/api/search") else {return nil}
        parts.queryItems=[URLQueryItem(name:"track_name",value:track.title),URLQueryItem(name:"artist_name",value:track.artist)]
        // Form-style query decoders treat a literal plus as a space.
        parts.percentEncodedQuery=parts.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return parts.url
    }
    private static func lrclib(_ track:Track) async throws -> [LyricLine] {
        guard let url=lrclibURL(track) else {return []}
        guard let list=try await request(url) as? [[String:Any]] else {throw URLError(.cannotParseResponse)}
        return try parseLRCLIB(list,for:track)
    }
    static func parseLRCLIB(_ entries:[[String:Any]],for track:Track) throws -> [LyricLine] {
        var candidates=[(score:Double,entry:[String:Any])]()
        for entry in entries {
            guard let name=entry["trackName"] as? String, let artist=entry["artistName"] as? String,
                  let duration=entry["duration"] as? Double,
                  let score=track.score(title:name,artists:[artist],seconds:duration,album:entry["albumName"] as? String ?? "") else {continue}
            candidates.append((score,entry))
        }
        var instrumental=false
        for (_,entry) in candidates.sorted(by:{$0.score>$1.score}) {
            do {
                let lines=try content(entry["syncedLyrics"] as? String ?? "",instrumental:entry["instrumental"] as? Bool == true)
                if !lines.isEmpty {return lines}
            } catch LookupError.instrumental {instrumental=true}
        }
        if instrumental {throw LookupError.instrumental}
        return []
    }
    func update(_ track:Track?, allowExternal:Bool, retry:Bool=false) {
        guard retry || track != current || allowExternal != externalEnabled else {return}
        if allowExternal != externalEnabled {
            cache.removeAll()
            externalEnabled=allowExternal
        }
        current=track; job?.cancel(); serial=UUID()
        let ticket=serial
        lines=[]; status = .ready
        guard let track else {return}
        if retry {cache.removeValue(forKey:track)}
        if let hit=cache[track] {lines=hit;return}
        status = .loading
        job=Task { [weak self,resolve,alternatives,lookup,externalLookup] in
            var result=[LyricLine]()
            var failed=false
            var instrumental=false
            var matched=resolve(track)
            // The playback event may arrive before the client commits the track.
            if matched == nil && track.netease && !track.artist.isEmpty && track.duration>0 {
                do { try await Task.sleep(for:.milliseconds(1100)) } catch {return}
                matched=resolve(track)
            }
            if let id=matched {
                do {
                    result=try await lookup(id)
                    if result.isEmpty && !Task.isCancelled {
                        for alternate in alternatives(track,id) {
                            try Task.checkCancellation()
                            // A secondary record cannot classify the original as instrumental.
                            do {result=try await lookup(alternate)}
                            catch LookupError.instrumental {continue}
                            if !result.isEmpty {break}
                        }
                    }
                } catch LookupError.instrumental {instrumental=true}
                catch {failed=true}
            }
            if result.isEmpty && !instrumental && allowExternal && !Task.isCancelled {
                do {result=try await externalLookup(track)}
                catch LookupError.instrumental {instrumental=true}
                catch {failed=true}
            }
            guard !Task.isCancelled else {return}
            let reason:Status
            if instrumental { reason = .instrumental }
            else if track.netease && matched==nil { reason = .unmatched }
            else if failed { reason = .failed }
            else if !allowExternal && !track.netease { reason = .disabled }
            else { reason = .unsynced }
            await MainActor.run { [weak self, result] in
                guard let self,self.serial==ticket else {return}
                self.lines=result
                if !result.isEmpty {
                    if self.cache.count>=24 { self.cache.removeAll(keepingCapacity:true) }
                    self.cache[track]=result
                    self.status = .ready
                } else { self.status=reason }
            }
        }
    }
    func preview(_ rows:[LyricLine]) { lines=rows;status = .ready }
}
