import SwiftUI
import SQLite3
import ServiceManagement
private extension AudioMeter {
    // Render the smoke-test fixture through the same FFT without a process tap.
    func previewSpectrum() {
        let analyzer = SpectrumAnalyzer(sampleRate:48000)!
        var pcm = [Float](repeating:0, count:SpectrumAnalyzer.size)
        for (k,frequency) in [82,130,215,392,500,640,900,1200,1960,2550,3100,4320,5400,8700,10900,14200].enumerated() {
            let amplitude = 0.18 / (1 + Double(k) * 0.5 + Double(k%3) * 4)
            let step = Double(frequency)*2*Double.pi/48000
            for i in pcm.indices { pcm[i] += Float(amplitude*sin(step*Double(i))) }
        }
        for _ in 0..<3 {
            pcm.withUnsafeBufferPointer { analyzer.append($0) }
            preview(analyzer.read())
        }
    }
}

extension App {
    func smoke() {
        Task { @MainActor in
            try? await Task.sleep(for:.seconds(2.3))
            print("idle", panel.frame, panel.isVisible)
            precondition(panel.isVisible && panel.frame.maxY == screen?.frame.maxY)
            snap(panel,"idle")
            let reduce=state.reduce
            state.reduce=true
            expand()
            precondition(panel.frame==expandedFrame && displayLink==nil)
            collapse()
            precondition(panel.frame==compactFrame && displayLink==nil)
            state.reduce=false
            state.hoverSpeed = .natural
            expand()
            try? await Task.sleep(for:.milliseconds(105))
            let partial=panel.frame
            print("opening",partial)
            precondition(partial.height>compactFrame.height && partial.height<expandedFrame.height && partial.maxY==top)
            snap(panel,"opening")
            collapse()
            precondition(panel.frame==partial)
            try? await Task.sleep(for:.milliseconds(380))
            precondition(panel.frame==compactFrame && displayLink==nil)
            state.reduce=reduce
            for flags in 0..<4 {
                meter.percentage = flags & 1 != 0
                meter.runner = flags & 2 != 0
                updateWings()
                try? await Task.sleep(for:.milliseconds(270))
                precondition(panel.frame == compactFrame)
                snap(panel,"wings-"+String(flags))
            }
            meter.percentage=false; meter.runner=false
            player.enabled=true
            mode(.lyrics)
            let clientID=Player.netEaseID
            player.clientChanged(id:clientID,pid:10,terminated:false)
            try? await Task.sleep(for:.milliseconds(320))
            precondition(state.wings.empty)
            precondition(panel.frame==compactFrame && player.song==nil && player.mode == .lyrics)
            snap(panel,"player-waiting")
            expand()
            try? await Task.sleep(for:.milliseconds(650))
            precondition(panel.frame==expandedFrame && panel.frame.height==state.cutHeight+126)
            snap(panel,"player-waiting-open")
            let air=PodsDevice(id:"airpods",name:"AirPods",symbol:"airpods",left:85,right:90)
            state.pods=PodsReading([air],output:"AirPods")
            try? await Task.sleep(for:.milliseconds(380))
            precondition(panel.frame==expandedFrame && panel.frame.height==state.cutHeight+168)
            snap(panel,"idle-pods")
            state.openDevice()
            try? await Task.sleep(for:.milliseconds(380))
            precondition(panel.frame==expandedFrame && state.showDevice && panel.frame.height==state.cutHeight+252)
            state.showDevice=false
            state.pods=nil
            state.tray=true
            try? await Task.sleep(for:.milliseconds(380))
            precondition(panel.frame==expandedFrame && panel.frame.height==state.cutHeight+252)
            state.tray=false
            try? await Task.sleep(for:.milliseconds(380))
            precondition(panel.frame==expandedFrame && panel.frame.height==state.cutHeight+126)
            player.includeOther=true
            player.accept(Song(source:"com.apple.podcasts",title:"城市漫步",artist:"周末电台",playing:true,cover:nil,duration:1440,elapsed:31))
            try? await Task.sleep(for:.milliseconds(410))
            precondition(panel.frame==expandedFrame && panel.frame.height==state.cutHeight+208 && !state.wings.caption && player.lyricTrack==nil)
            snap(panel,"other-media")
            player.clientChanged(id:"com.apple.podcasts",pid:123,terminated:true)
            player.includeOther=false
            try? await Task.sleep(for:.milliseconds(380))
            precondition(panel.frame==expandedFrame && panel.frame.height==state.cutHeight+126 && state.wings.empty)
            print("Adaptive height, idle AirPods, tray, media and termination passed")
            collapse()
            try? await Task.sleep(for:.milliseconds(400))
            player.song=Song(source:clientID,title:"Test",artist:"Test",playing:true,cover:nil,pid:10)
            try? await Task.sleep(for:.milliseconds(320))
            precondition(state.wings.caption && panel.frame==compactFrame)
            player.clientChanged(id:clientID,pid:11,terminated:false)
            player.clientChanged(id:clientID,pid:10,terminated:true)
            try? await Task.sleep(for:.milliseconds(320))
            precondition(player.song==nil && state.wings.empty)
            player.clientChanged(id:clientID,pid:11,terminated:true)
            try? await Task.sleep(for:.milliseconds(320))
            precondition(state.wings.empty && panel.frame==compactFrame)
            mode(.standard)
            expand()
            try? await Task.sleep(for:.milliseconds(650))
            print("expanded",panel.frame)
            precondition(panel.frame.maxY == screen?.frame.maxY && panel.frame.width >= 444)
            snap(panel,"island")
            precondition(status.menu?.items.contains { $0.action == #selector(openActivityMonitor) } == true)
            state.openActivityMonitor()
            precondition(!state.expanded && !meter.percentage && !meter.runner)
            try? await Task.sleep(for:.milliseconds(450))
            precondition(panel.frame == compactFrame)
            expand()
            try? await Task.sleep(for:.milliseconds(560))
            let fixture=Song(source:"com.netease.163music",title:"晚风经过",artist:"NestIsland 演示",playing:true,cover:nil,duration:226,elapsed:62)
            player.song=fixture
            try? await Task.sleep(for:.milliseconds(380))
            precondition(panel.frame==expandedFrame && panel.frame.height==state.cutHeight+252)
            player.lyrics.preview([LyricLine(start:1,text:"云在山的另一边，慢慢走过草地")])
            player.includeOther=true
            player.accept(Song(source:"com.apple.Safari",title:"网页视频",artist:"",playing:true,cover:nil))
            mode(.lyrics)
            try? await Task.sleep(for:.milliseconds(250))
            precondition(player.prefersMusic && player.lyricTrack==fixture.track)
            snap(panel,"priority")
            player.accept(fixture)
            player.includeOther=false
            meter.runner=true; meter.style = .rabbit
            meter.percentage=true
            meter.history = (0..<30).map { (idx:Int) -> Double in
                let x=Double(idx)
                let value=0.39 + 0.21*sin(x*0.52)
                return value + 0.11*cos(x*1.7)
            }
            for viewMode in MusicMode.allCases {
                if viewMode == .wave {
                    player.live = true
                    player.audio.previewSpectrum()
                } else { player.audio.stop() }
                mode(viewMode)
                try? await Task.sleep(for:.milliseconds(300))
                snap(panel,"expanded-"+viewMode.rawValue)
                collapse()
                try? await Task.sleep(for:.milliseconds(450))
                precondition(panel.frame == compactFrame)
                precondition(panel.frame.height==state.cutHeight)
                snap(panel,"compact-"+viewMode.rawValue)
                if viewMode == .lyrics {
                    meter.runner=false; meter.percentage=false
                    updateWings()
                    let words="云在山的另一边慢慢走过草地"
                    for offset in [1,5] {
                        player.song=Song(source:fixture.source,title:fixture.title,artist:fixture.artist,playing:false,cover:nil,duration:226,elapsed:Double(offset))
                        player.lyrics.preview([LyricLine(start:0,text:words),LyricLine(start:6,text:"晚风经过")])
                        try? await Task.sleep(for:.milliseconds(270))
                        precondition(panel.frame == compactFrame && panel.frame.height==state.cutHeight)
                        print("lyrics",panel.frame,"page",offset)
                        snap(panel,"lyrics-page-"+String(offset))
                    }
                    meter.runner=true; meter.percentage=true
                    player.song=fixture
                    player.lyrics.preview([LyricLine(start:1,text:"云在山的另一边，慢慢走过草地")])
                    updateWings()
                }
                expand()
                try? await Task.sleep(for:.milliseconds(560))
            }
            meter.percentage=false
            updateWings()
            try? await Task.sleep(for:.milliseconds(200))
            snap(panel,"percent-off")
            collapse()
            try? await Task.sleep(for:.milliseconds(400))
            state.podsEnabled=true
            let demo=PodsDevice(id:"airpodspro",name:"AirPods Pro",symbol:"airpodspro",left:84,right:77,box:62)
            let reading=PodsReading([demo],output:demo.name)
            let connected=PodsNotice(event:.connected,device:demo,output:demo.name)
            receivePods(reading,event:connected)
            try? await Task.sleep(for:.milliseconds(490))
            precondition(state.banner != nil && panel.frame==noticeFrame && !state.expanded)
            snap(panel,"pods-connected")
            try? await Task.sleep(for:.milliseconds(2900))
            precondition(state.banner==nil && panel.frame==compactFrame)
            var low=demo
            low.right=15
            low.box=nil
            showPods(PodsNotice(event:.low,device:low,output:low.name))
            try? await Task.sleep(for:.milliseconds(490))
            snap(panel,"pods-low")
            state.openDevice()
            try? await Task.sleep(for:.milliseconds(560))
            precondition(state.expanded && state.showDevice && state.banner==nil && panel.frame==expandedFrame)
            snap(panel,"pods-details")
            state.outputs.open(preview:[
                AudioOutput(id:1,uid:"A",name:demo.name,selected:true),
                AudioOutput(id:2,uid:"B",name:"MacBook Pro 扬声器",selected:false),
                AudioOutput(id:3,uid:"C",name:"外接显示器",selected:false)
            ])
            try? await Task.sleep(for:.milliseconds(260))
            precondition(panel.frame==expandedFrame && state.outputs.rows.count==3)
            snap(panel,"outputs")
            state.showDevice=false
            try? await Task.sleep(for:.milliseconds(150))
            precondition(!state.outputs.visible && state.outputs.rows.isEmpty)
            snap(panel,"pods-card")
            receivePods(PodsReading([],output:"扬声器"),event:PodsNotice(event:.disconnected,device:demo,output:"扬声器"))
            precondition(state.inlinePods?.event == .disconnected && state.banner==nil && state.pods?.device==nil)
            collapse()
            try? await Task.sleep(for:.milliseconds(400))
            receivePods(reading,event:connected)
            togglePods()
            precondition(!state.podsEnabled && state.banner==nil && state.pods==nil)
            togglePods()
            expand()
            try? await Task.sleep(for:.milliseconds(560))
            print("AirPods banner, timeout, details, music card, inline notice and preference passed")

            shelf.add(Material(text:"原图、复现步骤、运行日志"))
            shelf.add(Material(text:"复现步骤：连接外屏，然后切换主屏。"))
            state.tray=true
            try? await Task.sleep(for:.milliseconds(300))
            snap(panel,"shelf")
            work(shelf.items.last)
            organizer.local()
            try? await Task.sleep(for:.milliseconds(450))
            if let w=editor { snap(w,"work") }
            precondition(editor?.isVisible == true && organizer.rows.count == 3)
            state.settings()
            try? await Task.sleep(for:.milliseconds(400))
            guard let w=preferences else {fatalError("Settings window missing")}
            precondition(w.isVisible && route.page == .island && !route.loadedAPI)
            snap(w,"settings")
            for style in RunnerStyle.allCases {
                chooseStyle(style)
                try? await Task.sleep(for:.milliseconds(130))
                precondition(meter.style==style && panel.frame==compactFrame && panel.frame.height==state.cutHeight)
                snap(panel,"runner-"+style.rawValue)
            }
            chooseStyle(.rabbit)
            runner(); percentage()
            precondition(!meter.runner && meter.percentage && state.wings.left==82)
            runner(); percentage()
            player.enabled=true; player.live=false; player.external=false
            route.select(.music,draft:draft,organizer:organizer)
            mode(.wave); precondition(player.mode == .wave)
            toggleAudio(); toggleExternal(); music()
            precondition(player.live && player.external && !player.enabled)
            toggleAudio(); toggleExternal(); music(); mode(.lyrics)
            try? await Task.sleep(for:.milliseconds(350))
            precondition(!route.loadedAPI && player.enabled)
            snap(w,"settings-music")
            receivePods(reading,event:nil)
            try? await Task.sleep(for:.milliseconds(280))
            snap(w,"settings-pods")
            openAPISettings()
            precondition(preferences === w && route.page == .api && route.loadedAPI)
            try? await Task.sleep(for:.milliseconds(350))
            snap(w,"settings-api")
            draft.address="https://example.com/v1"
            draft.models=(1...12).map { "example-model-"+String($0) }
            draft.choose("example-model-2")
            try? await Task.sleep(for:.milliseconds(400))
            snap(w,"models")
            openSettings()
            precondition(route.page == .island && draft.modelID=="example-model-2")
            openAPISettings()
            precondition(draft.modelID=="example-model-2")
            w.performClose(nil)
            precondition(!w.isVisible && !route.loadedAPI && draft.key.isEmpty)
            state.settings()
            precondition(w.isVisible && route.page == .island && !route.loadedAPI)
            w.performClose(nil)
            state.tray=false
            state.pods=nil
            player.song=nil
            state.powerEnabled=true
            try? await Task.sleep(for:.milliseconds(420))
            showPower(PowerReading(plugged:true,charging:true,percent:67))
            try? await Task.sleep(for:.milliseconds(450))
            precondition(panel.frame==noticeFrame && state.power?.charging==true)
            snap(panel,"power")
            togglePower()
            precondition(!state.hasNotice && !state.powerEnabled)
            togglePower()
            expand()
            try? await Task.sleep(for:.milliseconds(520))
            precondition(panel.frame==expandedFrame)
            state.ranking = .cpu
            try? await Task.sleep(for:.milliseconds(390))
            precondition(panel.frame.height==state.cutHeight+178)
            snap(panel,"ranking")
            state.ranking = .memory
            try? await Task.sleep(for:.milliseconds(150))
            snap(panel,"memory-top")
            state.openAudio()
            state.outputs.open(preview:[AudioOutput(id:1,uid:"A",name:"MacBook Pro 扬声器",selected:true),
                                       AudioOutput(id:2,uid:"B",name:"外接显示器",selected:false)])
            try? await Task.sleep(for:.milliseconds(400))
            precondition(state.showAudio && state.ranking==nil && state.outputs.level==0.48 && panel.frame==expandedFrame)
            snap(panel,"sound")
            collapse()
            precondition(!state.outputs.visible && state.outputs.rows.isEmpty && state.outputs.level==nil)
            print("Power banner, process rankings and standalone audio panel passed")
            state.settings()
            privacy()
            precondition(!w.isVisible && !panel.isVisible && editor?.isVisible == false)
            print("privacy",hidden,"panel",panel.isVisible,"work",editor?.isVisible ?? false)
            quit()
        }
    }
    func snap(_ window:NSWindow, _ name:String) {
        guard let view=window.contentView, let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else {return}
        view.cacheDisplay(in:view.bounds,to:rep)
        try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"build/"+name+".png"))
    }
}

func waitFor(_ test:()->Bool) {
    let deadline=Date().addingTimeInterval(4)
    while !test() && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
    precondition(test(),"timed out")
}
// Exercise the real settings flow against isolated preferences and a fake
// keychain. A cancelled or denied read must never turn into a public request.
private func checkSavedCredentials(_ port:UInt16) {
    let suite="nest-credential-test-"+UUID().uuidString
    let defaults=UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let base="http://127.0.0.1:\(port)"
    let chat=base+"/v1/chat/completions"
    let catalog=base+"/prefix/v1/chat/completions"
    defaults.set(["url":chat,"model":"initial","remember":true],forKey:"apiProfile")
    var reads=[String](), writes=[String](), removals=[String]()
    var reply:((String?)->Void)?
    let fake=APIProfile.Keychain(read:{ url,completion in reads.append(url); reply=completion },
                                 write:{ _,url in writes.append(url) },remove:{ removals.append($0) })
    let draft=Draft(defaults:defaults,keychain:fake)
    let owner=Organizer(Shelf())
    let route=SettingsRoute()
    APIProfile.restore(owner,defaults:defaults)
    route.select(.api,draft:draft,organizer:owner)
    route.select(.music,draft:draft,organizer:owner)
    route.select(.api,draft:draft,organizer:owner)
    precondition(draft.usesSavedKey && !draft.unlocking && draft.key.isEmpty)
    draft.address=base+"/v1"
    draft.model="probe"
    draft.save(owner)
    precondition(draft.success && owner.model=="probe" && APIProfile.savedKey(at:chat,defaults:defaults))
    precondition(reads.isEmpty && writes.isEmpty && removals.isEmpty)
    draft.test()
    precondition(draft.unlocking && reads==[chat])
    route.select(.island,draft:draft,organizer:owner)
    reply?("obsolete")
    precondition(!draft.unlocking && !draft.testing && owner.key.isEmpty)
    route.select(.api,draft:draft,organizer:owner)
    draft.test()
    reply?(nil)
    precondition(!draft.testing && !draft.success && !draft.message.isEmpty)
    draft.test()
    reply?("local-test")
    waitFor { !draft.testing }
    precondition(draft.success && draft.key.isEmpty && owner.key=="local-test")
    route.reset(draft)
    route.select(.api,draft:draft,organizer:owner)
    draft.save(owner)
    precondition(draft.key.isEmpty && owner.key=="local-test" && writes.isEmpty && removals.isEmpty)
    draft.test()
    waitFor { !draft.testing }
    precondition(draft.success && reads==[chat,chat,chat])
    draft.address=catalog
    precondition(!draft.usesSavedKey && draft.key.isEmpty)
    defaults.set(["url":catalog,"model":"alpha-2","remember":true],forKey:"apiProfile")
    APIProfile.restore(owner,defaults:defaults)
    draft.load(owner)
    draft.fetchModels()
    precondition(draft.unlocking && reads.last==catalog)
    draft.address=chat
    reply?("obsolete")
    precondition(!draft.fetching && owner.key.isEmpty && !draft.usesSavedKey)
    draft.load(owner)
    draft.fetchModels()
    reply?("catalog")
    waitFor { !draft.fetching }
    precondition(draft.models.count==3 && draft.key.isEmpty)
    draft.key="new-key"
    draft.save(owner)
    precondition(writes==[catalog] && removals.isEmpty && owner.key=="new-key")
    draft.load(owner)
    draft.remember=false
    draft.save(owner)
    precondition(removals==[catalog] && owner.key.isEmpty && !draft.hasSavedKey)
    precondition(!String(describing:defaults.dictionary(forKey:"apiProfile")).contains("new-key"))
}

func testLoopback(_ port:UInt16) {
    let s=Shelf()
    s.add(Material(text:"PRIVATE TEXT NOT TO LEAVE APP"))
    let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:tmp) }
    let url=tmp.appendingPathComponent("原图.png")
    try! Data("PRIVATE FILE".utf8).write(to:url)
    s.add(Material(url))
    let o=Organizer(s)
    o.address="http://127.0.0.1:\(port)/v1/chat/completions"
    o.key="local-test"; o.model="sample"; o.need="原图、复现步骤、运行日志"
    o.send(); waitFor { !o.working }
    precondition(o.rows.count == 3 && o.rows[0].file == s.items[0].id && o.rows[1].file == s.items[1].id && o.rows[2].file == nil)
    o.model="redirect"; o.send(); waitFor { !o.working }
    precondition(o.message.contains("307"))
    o.model="slow"; o.send()
    RunLoop.current.run(until:Date().addingTimeInterval(0.15))
    o.invalidate()
    RunLoop.current.run(until:Date().addingTimeInterval(0.55))
    precondition(o.rows.isEmpty && !o.working)
    o.address=""; precondition(o.key.isEmpty)
    let d=Draft()
    d.address="http://127.0.0.1:\(port)/v1"
    d.model="probe"; d.key="local-test"
    d.test(); waitFor { !d.testing }
    precondition(d.success)
    d.address="https://example.org"
    precondition(d.key.isEmpty)
    d.address="http://127.0.0.1:\(port)/prefix/v1/chat/completions"
    func get(_ key:String) {
        d.key=key; d.fetchModels(); waitFor { !d.fetching }
    }
    get("catalog")
    precondition(d.models==["alpha-2","alpha-10","other"] && !d.valid)
    d.search="ALPHA"
    precondition(d.filtered==["alpha-2","alpha-10"])
    d.choose("alpha-10")
    precondition(d.valid && d.modelID=="alpha-10")
    get("reject")
    precondition(d.models.isEmpty && d.manual && d.message.contains("401"))
    get("moved")
    precondition(d.models.isEmpty && d.manual && d.message.contains("重定向"))
    get("empty")
    precondition(d.models.isEmpty && d.manual && d.message.contains("未找到"))
    d.model=""; d.key="wait"; d.fetchModels()
    RunLoop.current.run(until:Date().addingTimeInterval(0.15))
    get("")
    RunLoop.current.run(until:Date().addingTimeInterval(0.45))
    precondition(d.models==["solo"] && d.modelID=="solo" && d.valid)
    d.address="https://example.org"
    precondition(d.models.isEmpty && d.modelID.isEmpty)
    checkSavedCredentials(port)
}
func runTests() {
    do { try checks() } catch { fatalError(error.localizedDescription) }
}
private func checkSpectrum() {
    precondition(SpectrumAnalyzer(sampleRate:0) == nil)
    for rate in [44100.0, 48000.0, 96000.0] {
        for (hz,expected) in [(82.0,0), (440.0,2), (1000.0,3), (8500.0,5)] {
            let analyzer = SpectrumAnalyzer(sampleRate:rate)!
            // More than one window, delivered in partial callbacks to cross the wrap point.
            let input = (0..<5000).map { i in Float(0.009 * sin(2 * .pi * hz * Double(i)/rate)) }
            input.withUnsafeBufferPointer { buf in
                for start in stride(from:0,to:buf.count,by:256) {
                    analyzer.append(UnsafeBufferPointer(rebasing:buf[start..<min(buf.count,start+256)]))
                }
            }
            let full = analyzer.read()
            precondition(full.count == 40 && full.allSatisfy { (0...1).contains($0) })
            let compact = SpectrumAnalyzer.bars(full,count:6)
            precondition(compact.count == 6 && compact[expected] > 0.4 && compact[expected] == full.max())
            let decay = analyzer.read()
            precondition(decay.max()! > 0 && decay.max()! < full.max()!)
            for _ in 0..<30 { _ = analyzer.read() }
            precondition(analyzer.read().allSatisfy { $0 == 0 })
        }
    }
}
private func checkQueuedLyrics() throws {
    let path=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:path) }
    let track=Track(source:"com.netease.163music",title:"Demo Song（Live）",artist:"A/B",duration:123,album:"Live")
    let queue = #"""
    {"list":[
        {"resourceType":"voice","track":{"name":"Demo Song(Live)","id":"11","artists":[{"name":"B"}],"duration":123000}},
        {"resourceType":"track","track":{"name":"Demo Song","id":"12","artists":[{"name":"B"}],"duration":123000}},
        {"resourceType":"track","track":{"name":"Demo Song(Live)","id":"13","artists":[{"name":"C"}],"duration":123000}},
        {"resourceType":"track","track":{"name":"Demo Song(Live)","id":"14","artists":[{"name":"B"}],"duration":140000}},
        {"resourceType":"track","track":{"name":"Demo Song(Live)","id":"15","artists":[{"name":"B"}],"duration":123000,"album":{"name":"Other"}}},
        {"resourceType":"track","track":{"name":"Demo\u00a0Song(Live)","id":16,"artists":[{"name":"A"},{"name":"B"}],"duration":123400,"album":{"name":"Live"}}}
    ]}
    """#
    try Data(queue.utf8).write(to:path)
    precondition(track.queuedNetEaseID(at:path)=="16")
    let unrelated=Track(source:track.source,title:track.title,artist:"Someone else",duration:123)
    precondition(unrelated.queuedNetEaseID(at:path)==nil)
    try Data("{".utf8).write(to:path)
    precondition(track.queuedNetEaseID(at:path)==nil)
    let lines=try LyricFeed.parseNetEase(["code":200,"lrc":["lyric":"[00:05.20]First"]])
    precondition(lines.count==1 && lines.first?.start==5.2)
    do { _=try LyricFeed.parseNetEase(["code":200,"nolyric":true]); preconditionFailure() }
    catch LyricFeed.LookupError.instrumental {}
    do {
        _=try LyricFeed.parseNetEase(["code":200,"lrc":["lyric":"[00:00]作曲：示例\n[00:05]纯音乐，请欣赏"]])
        preconditionFailure()
    } catch LyricFeed.LookupError.instrumental {}
    let flag:[String:Any]=["trackName":track.title,"artistName":track.artist,
                           "duration":123.0,"instrumental":true,"syncedLyrics":NSNull()]
    do { _=try LyricFeed.parseLRCLIB([flag],for:track); preconditionFailure() }
    catch LyricFeed.LookupError.instrumental {}
    var empty=flag
    empty["instrumental"]=false
    let missing=try LyricFeed.parseLRCLIB([empty],for:track)
    let wrongArtist=try LyricFeed.parseLRCLIB([flag],for:unrelated)
    precondition(missing.isEmpty && wrongArtist.isEmpty)
    empty["syncedLyrics"]="[00:01.00]First"
    let timed=try LyricFeed.parseLRCLIB([flag,empty],for:track)
    precondition(timed.count==1 && timed[0].text=="First")
    precondition(!LyricFeed.Status.instrumental.canRetry && LyricFeed.Status.failed.canRetry)
    precondition(LyricFeed.Status.instrumental.label(title:"Demo",compact:true)=="♪ 纯音乐")
    do { _=try LyricFeed.parseNetEase(["code":429]); preconditionFailure() }
    catch is URLError {}
}

private func checkLyricSources() throws {
    func check(_ name:String,_ ok:Bool) {precondition(ok,"Lyric regression: "+name)}
    let track=Track(source:"com.netease.163music",title:"Demo（Live）",artist:"A/B",duration:123,album:"Original")
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
    defer {try? FileManager.default.removeItem(at:folder)}
    let dbPath=folder.appendingPathComponent("library.sqlite")
    let path=folder.appendingPathComponent("playingList")
    var db:OpaquePointer?
    precondition(sqlite3_open(dbPath.path,&db)==SQLITE_OK)
    let query = #"""
    CREATE TABLE historyTracks(jsonStr TEXT);
    INSERT INTO historyTracks VALUES('{"name":"Demo (Live)","id":8,"duration":123000,"artists":[{"name":"A/B"}],"album":{"name":"Original"}}');
    """#
    precondition(sqlite3_exec(db,query,nil,nil,nil)==SQLITE_OK)
    sqlite3_close(db)
    check("SQLite canonical title",track.localNetEaseID(at:dbPath.path)=="8")
    let other = #"{"list":[{"resourceType":"track","track":{"name":"Demo(Live)","id":9,"duration":123000,"artists":[{"name":"A/B"}],"album":{"name":"Other"}}}]}"#
    try Data(other.utf8).write(to:path)
    check("Queue conflicting album",track.queuedNetEaseID(at:path)==nil)
    let fm = #"{"currentIndex":0,"queue":[{"name":"Demo(Live)","id":"10","duration":123000,"artists":[{"name":"A/B"}],"album":{"name":"Original"}}]}"#
    let radio=folder.appendingPathComponent("fmPlay")
    try Data(fm.utf8).write(to:radio)
    check("FM",track.activeNetEaseID(in:folder)=="10")
    try Data(other.replacingOccurrences(of:"Other",with:"Original").utf8).write(to:path)
    try FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSince1970:1)],ofItemAtPath:path.path)
    check("FM newer",track.activeNetEaseID(in:folder)=="10")
    for stale in [fm.replacingOccurrences(of:"Demo",with:"Other"),fm.replacingOccurrences(of:"Index\":0",with:"Index\":-1")] {
        try Data(stale.utf8).write(to:radio)
        check("Stale FM",track.activeNetEaseID(in:folder)=="9")
    }
    do {
        _=try LyricFeed.parseNetEase(["pureMusic":true])
        check("pureMusic",false)
    } catch LyricFeed.LookupError.instrumental {check("pureMusic",true)}
    func parse(_ value:String,_ flag:Bool=false)->[String]? {
        (try? LyricFeed.parseNetEase(["nolyric":flag,"lrc":["lyric":value]]))?.map{$0.text}
    }
    check("credits only",parse("[00:00]作词：测试\n[00:01]作曲 : 测试")==[])
    check("placeholder",parse("[00:00]暂无歌词")==[])
    check("nolyric vs timed",parse("[00:02]Alpha",true)==["Alpha"])
    check("instrumental notice and credits",parse("[00:00]纯音乐，请欣赏\n[00:01]作曲：测试")==nil)
    check("enhanced words",parse("[00:02]<00:02.2>A<00:03>B")==["AB"])
    check("inline words",parse("[00:02]A[00:03]B[00:04]")==["AB"])
    check("repeat tags",parse("[00:02][00:05]A")==["A","A"])
    check("explicit break",TimedLyrics.current(TimedLyrics.parse("[00:02]A\n[00:03]\n[00:09]B"),at:5)==nil)
    func item(_ album:String,_ duration:Double,_ text:String,_ artist:String="A/B")->[String:Any] {
        ["trackName":track.title,"artistName":artist,"albumName":album,"duration":duration,"syncedLyrics":text,"instrumental":text.isEmpty]
    }
    func pick(_ items:[[String:Any]])->String {
        do {return try LyricFeed.parseLRCLIB(items,for:track).first?.text ?? "none"}
        catch LyricFeed.LookupError.instrumental {return "instrumental"}
        catch {preconditionFailure("Unexpected LRCLIB error") }
    }
    let correct=item("Original",123.5,"[00:01]ok")
    check("LRCLIB album",pick([item("Other",123,"[00:01]wrong"),correct])=="ok")
    check("LRCLIB artist",pick([item("Original",123,"[00:01]wrong","A/C"),correct])=="ok")
    check("LRCLIB duration",pick([item("Original",125,"[00:01]wrong"),correct])=="ok")
    check("LRCLIB false instrumental",pick([item("Other",123,"")])=="none")
    check("LRCLIB credits",pick([item("Original",123,"[00:01]编曲：测试"),correct])=="ok")
    check("BOM and CRLF",parse("\u{feff}[00:1.2]A\r\n[00:02]B")==["A","B"])
    check("Only silence",parse("[00:00]\n[00:02]")==[])
    check("Same-time break",TimedLyrics.current(TimedLyrics.parse("[00:02]A\n[00:02]"),at:2)?.text=="A")
    check("Keep real lyrics",parse("[00:01]Alpha\n[00:02]纯音乐，请欣赏")==["Alpha"])
    check("Keep credits with body",parse("[00:00]作曲：示例\n[00:01]Alpha")==["作曲：示例","Alpha"])
    let plus=Track(source:"com.apple.Music",title:"A+B",artist:"C+D",duration:120)
    let url=LyricFeed.lrclibURL(plus)!.absoluteString
    check("Literal plus",url.contains("A%2BB") && url.contains("C%2BD"))

    // Synthetic source only. No preferences, remote requests or actual music.
    let compact = #"""
    {"list":[
      {"resourceType":"track","track":{"name":"Demo(Live)","id":9,"dt":123000,"ar":[{"name":"A/B"}],"al":{"name":"Original"}}},
      {"resourceType":"track","track":{"name":"Demo(Live)","id":11,"dt":123600,"ar":[{"name":"B/A"}],"al":{"name":"Original"}}},
      {"resourceType":"track","track":{"name":"Demo(Live)","id":11,"dt":123600,"ar":[{"name":"B/A"}],"al":{"name":"Original"}}},
      {"resourceType":"track","track":{"name":"Demo(Live)","id":12,"dt":123800,"ar":[{"name":"A/B"}],"al":{"name":"Original"}}},
      {"resourceType":"track","track":{"name":"Demo(Live)","id":13,"dt":123000,"ar":[{"name":"A"}],"al":{"name":"Original"}}},
      {"resourceType":"track","track":{"name":"Demo(Live)","id":14,"dt":123000,"ar":[{"name":"A/B"}],"al":{"name":"Other"}}},
      {"resourceType":"track","track":{"name":"Demo","id":15,"dt":123000,"ar":[{"name":"A/B"}],"al":{"name":"Original"}}}
    ]}
    """#
    try Data(compact.utf8).write(to:path)
    check("Compact fields",track.queuedNetEaseID(at:path)=="9")
    let ids=track.alternateIDs(excluding:"9",folder:folder,database:dbPath.path)
    check("Same recording only",ids==["11","8"])
    var noAlbum=track
    noAlbum.album=""
    check("Missing album",noAlbum.alternateIDs(excluding:"9",folder:folder,database:dbPath.path).isEmpty)
    let local=LyricFeed(resolve:{_ in "9"},alternatives:{_,_ in ids},lookup:{ id in
        if id=="11" {throw LyricFeed.LookupError.instrumental}
        return id=="8" ? [LyricLine(start:0,text:"matched")] : []
    },externalLookup:{_ in preconditionFailure("local match must end search")})
    local.update(track,allowExternal:true)
    waitFor {local.status == .ready && local.lines.first?.text=="matched"}
    let pure=LyricFeed(resolve:{_ in "9"},alternatives:{_,_ in preconditionFailure()},lookup:{_ in
        throw LyricFeed.LookupError.instrumental
    },externalLookup:{_ in preconditionFailure()})
    pure.update(track,allowExternal:true)
    waitFor {pure.status == .instrumental}
    let failed=LyricFeed(resolve:{_ in "9"},alternatives:{_,_ in preconditionFailure()},lookup:{_ in
        throw URLError(.timedOut)
    })
    failed.update(track,allowExternal:false)
    waitFor {failed.status == .failed}
    print("Compact records, alternate ID filtering, local fallback, instrumental and network failure passed")
    let feed=LyricFeed(externalLookup:{ _ in [LyricLine(start:0,text:"remote")] })
    feed.update(plus,allowExternal:true)
    waitFor {feed.status == .ready && feed.lines.first?.text=="remote"}
    feed.update(plus,allowExternal:false)
    waitFor {feed.status == .disabled}
    feed.update(nil,allowExternal:false)
    feed.update(plus,allowExternal:false)
    waitFor {feed.status == .disabled}
    check("External cache revoked",feed.lines.isEmpty)
    feed.update(plus,allowExternal:true)
    feed.update(nil,allowExternal:false)
    RunLoop.current.run(until:Date().addingTimeInterval(0.05))
    check("Cancelled result",feed.status == .ready && feed.lines.isEmpty)
}

// The smoke window and unit tests must never change the user's login items.
final class TestLoginService:LoginItemService {
    var status:SMAppService.Status = .notRegistered
    var registration:SMAppService.Status = .enabled
    var fail=false
    var writes=0
    func register() throws {
        writes+=1
        if fail {throw CocoaError(.fileWriteNoPermission)}
        status=registration
    }
    func unregister() throws {
        writes+=1
        if fail {throw CocoaError(.fileWriteNoPermission)}
        status = .notRegistered
    }
}

private func checkLoginItem() {
    let service=TestLoginService()
    let item=LoginItem(service:service)
    item.refresh()
    precondition(!item.enabled && service.writes==0)
    item.setEnabled(true)
    item.setEnabled(true)
    precondition(item.enabled && service.writes==1)
    service.fail=true
    item.setEnabled(false)
    precondition(item.enabled && item.failure != nil)
    service.fail=false
    item.setEnabled(false)
    precondition(!item.enabled && item.failure==nil)
    service.fail=true
    item.setEnabled(true)
    precondition(!item.enabled && item.failure != nil)
    service.fail=false
    service.registration = .requiresApproval
    item.setEnabled(true)
    precondition(!item.enabled && item.status == .requiresApproval && item.failure==nil)
    let writes=service.writes
    item.setEnabled(true)
    service.status = .enabled
    item.refresh()
    precondition(item.enabled)
    service.status = .notRegistered
    item.refresh()
    precondition(!item.enabled && service.writes==writes)
    service.registration = .notFound
    item.setEnabled(true)
    precondition(!item.enabled && item.failure != nil)
    print("Login item registration, approval, external changes and failure handling passed")
}

private func checkPods() {
    let report=Data(#"""
    {"SPBluetoothDataType":[{"device_connected":[
      {"Keyboard":{"device_batteryLevelMain":"9%"}},
      {"Demo AirPods Pro":{"device_batteryLevelLeft":"63%","device_batteryLevelRight":"51%","device_batteryLevelCase":"0%"}},
      {"Studio":{"device_productID":"0x200A","device_vendorID":"0x004C","device_batteryLevelMain":"32%"}}
    ],"device_not_connected":[{"Old AirPods":{}}]}]}
    """#.utf8)
    let devices=PodsDevice.connected(report)!
    precondition(devices.count==2 && devices[0].lowest==51 && devices[0].box==0 && devices[0].parts.count==3)
    precondition(devices[1].symbol=="airpodsmax" && devices[1].lowest==32 && devices[1].parts.count==1)
    precondition(PodsDevice.connected(Data("{}".utf8))==nil)
    precondition(PodsDevice.level("255%")==nil && PodsDevice.level("-1%")==nil && PodsDevice.level("100%")==100)
    precondition(PodsReading(devices,output:"Studio").device==devices[1])
    let idle=PodsReading([],output:"Speakers")
    var history=PodsHistory()
    precondition(history.accept(idle)==nil)
    var pair=devices[0]
    func reading()->PodsReading { PodsReading([pair],output:"Demo AirPods Pro") }
    precondition(reading().active && history.accept(reading())?.event == .connected)
    precondition(history.accept(reading())==nil)
    pair.box=nil
    precondition(history.accept(reading())==nil && history.last?.device?.box==nil)
    pair.left=20
    precondition(history.accept(reading())==nil)
    pair.left=19
    precondition(history.accept(reading())?.event == .low && history.accept(reading())==nil)
    pair.left=nil
    precondition(history.accept(reading())==nil)
    pair.left=18
    precondition(history.accept(reading())==nil)
    pair.left=26
    precondition(history.accept(reading())==nil)
    pair.left=12
    precondition(history.accept(reading())?.event == .low)
    let external=PodsReading([pair],output:"External Display")
    precondition(!external.active && history.accept(external)?.event == .output)
    precondition(history.accept(idle)?.event == .disconnected && history.accept(idle)==nil)
    precondition(history.accept(PodsReading([],output:"Mac"))==nil)
    var startup=PodsHistory()
    precondition(startup.accept(reading())==nil)
    let target=AudioOutput(id:1,uid:"A",name:"Demo",selected:false)
    let selected=AudioOutput(id:1,uid:"A",name:"Demo",selected:true)
    let reused=AudioOutput(id:1,uid:"B",name:"Demo",selected:false)
    var list=[target],writes=0
    func choose(_ succeeds:Bool,confirm:Bool=false) -> Bool {
        PodsSource.select(target,read:{list},write:{ id in
            precondition(id==target.id)
            writes+=1
            return succeeds
        },wait:{if confirm {list=[selected]}})
    }
    precondition(choose(true,confirm:true) && writes==1)
    precondition(choose(true) && writes==1)
    list=[reused]
    precondition(!choose(true) && writes==1)
    list=[]
    precondition(!choose(true) && writes==1)
    list=[target]
    precondition(!choose(false) && writes==2)
    precondition(!choose(true) && writes==3)
    print("Output switch, stale IDs, disconnect, denial and unconfirmed writes passed")
    print("AirPods parser, connection, routing, missing readings, low charge and quiet startup passed")
}

private func checkPlaybackVisibility() {
    let player=Player(pauseGrace:0.15)
    player.enabled=true
    player.demo=true
    player.includeOther=false
    player.mode = .lyrics
    let music=Song(source:Player.netEaseID,title:"Sample",artist:"Artist",playing:true,cover:nil,pid:10)
    let pause=Song(source:music.source,title:music.title,artist:music.artist,playing:false,cover:nil,pid:10)
    player.accept(pause)
    precondition(player.song==nil)
    player.accept(music)
    precondition(player.lyricTrack != nil)
    player.accept(pause)
    precondition(player.song?.playing==false)
    player.accept(music)
    RunLoop.current.run(until:Date().addingTimeInterval(0.24))
    precondition(player.song?.playing==true)
    player.accept(pause)
    RunLoop.current.run(until:Date().addingTimeInterval(0.10))
    player.accept(pause)
    RunLoop.current.run(until:Date().addingTimeInterval(0.09))
    precondition(player.song==nil)
    player.accept(pause)
    precondition(player.song==nil)
    for id in Song.otherSources.keys {
        let payload:[String:Any]=["title":"Example","parentApplicationBundleIdentifier":id,"playing":true]
        precondition(Song.decode(payload)==nil)
        let other=Song.decode(payload,includingOther:true)!
        precondition(!other.isMusic)
        player.accept(other)
        precondition(player.song==nil)
        player.includeOther=true
        player.accept(other)
        precondition(player.song?.source==id && player.lyricTrack==nil && player.compactMode == .standard)
        player.stop()
        player.includeOther=false
    }
    let browser=Song(source:"com.apple.Safari",title:"Page",artist:"",playing:true,cover:nil)
    let stopped=Song(source:browser.source,title:browser.title,artist:"",playing:false,cover:nil)
    player.includeOther=true
    player.accept(music)
    player.accept(browser)
    player.accept(browser)
    precondition(player.lyricTrack==music.track && player.prefersMusic)
    player.reconcileMusic(music)
    precondition(player.song?.isMusic==true)
    player.accept(Song(source:browser.source,title:"Old page",artist:"",playing:false,cover:nil))
    precondition(player.prefersMusic)
    player.reconcileMusic(nil)
    precondition(player.song?.source==browser.source && !player.prefersMusic && player.lyricTrack==nil)
    player.reconcileMusic(music)
    player.accept(stopped)
    precondition(player.lyricTrack==music.track)
    player.reconcileMusic(nil)
    precondition(player.song==nil)
    player.accept(music)
    player.accept(browser)
    player.accept(pause)
    precondition(player.song?.source==browser.source)
    player.accept(music)
    player.accept(browser)
    player.clientChanged(id:music.source,pid:10,terminated:true)
    precondition(player.song?.source==browser.source)
    player.accept(music)
    player.accept(browser)
    player.clientChanged(id:browser.source,pid:10,terminated:true)
    player.reconcileMusic(nil)
    precondition(player.song==nil && !player.prefersMusic)
    player.stop()
    precondition(Song.decode(["title":"Meeting","bundleIdentifier":"test.call"],includingOther:true)==nil)
    precondition(Song.decode(["title":"   ","bundleIdentifier":"com.apple.podcasts"],includingOther:true)==nil)
    print("Playback visibility, pause expiry, resumption and source filtering passed")
}

private func checkQuickControls() {
    let power=PowerMonitor()
    var notices=[PowerReading]()
    power.changed={notices.append($0)}
    let battery=PowerReading(plugged:false,charging:false,percent:70)
    let ac=PowerReading(plugged:true,charging:false,percent:80)
    power.accept(battery)
    power.accept(battery)
    power.accept(ac)
    power.accept(PowerReading(plugged:true,charging:true,percent:81))
    power.accept(battery)
    power.stop()
    power.accept(ac)
    precondition(notices==[ac,battery] && ac.label.contains("未充电"))
    precondition(MemoryPressure(rawValue:0)==nil && MemoryPressure(rawValue:4) == .critical)
    func sample(_ time:Double,_ mb:UInt64,_ parent:pid_t=1,_ start:UInt64=1)->ResourceSample {
        ResourceSample(start:start,cpu:time*1e9,footprint:mb*1048576,parent:parent)
    }
    let now:[pid_t:ResourceSample]=[10:sample(1,90),11:sample(1,70,10),12:sample(1,120),13:sample(2,20,1,2),14:sample(0.1,4)]
    let before=now.mapValues{_ in sample(0,1)}
    func top(_ kind:ResourceKind)->[ResourceRow] {
        ResourceRow.top(kind,apps:[10:"App",12:"Second",13:"Third",14:"Fourth"],now:now,before:before,seconds:1,cores:8)
    }
    precondition(top(.cpu).map{$0.id}==[10,12,14] && top(.cpu)[0].value==25)
    precondition(top(.memory).map{$0.id}==[10,12,13] && top(.memory)[0].value==160)
    precondition(ProgressLine.position(x:-1,width:80,duration:120)==0)
    precondition(ProgressLine.position(x:40,width:80,duration:120)==60)
    precondition(ProgressLine.position(x:100,width:80,duration:120)==120)
    let song=Song(source:Player.netEaseID,title:"Sample",artist:"A",playing:true,cover:nil,duration:120,pid:44)
    var switched=song
    switched.pid=77
    let other=Song(source:"com.apple.Safari",title:"Sample",artist:"A",playing:true,cover:nil,duration:120)
    let next=Song(source:song.source,title:"Next",artist:"A",playing:true,cover:nil,duration:120,pid:44)
    precondition(Player.seekArguments(song:song,seconds:60.25)==["seek","60250000"])
    precondition(Player.seekArguments(song:song,seconds:.nan)==nil && Player.seekArguments(song:other,seconds:3)==nil)
    precondition(Player.matches(song,active:song,seeking:true))
    for stale in [switched,other,next] {precondition(!Player.matches(song,active:stale,seeking:true))}
    print("Power transitions, pressure, CPU deltas, helper grouping, PID reuse and guarded seeks passed")
}

func checks() throws {
    checkQuickControls()
    checkPlaybackVisibility()
    checkPods()
    checkLoginItem()
    try checkQueuedLyrics()
    try checkLyricSources()
    checkSpectrum()
    let request = URLComponents(url:LyricFeed.netEaseURL("42")!,resolvingAgainstBaseURL:false)!
    precondition(request.queryItems?.contains(URLQueryItem(name:"lv",value:"-1")) == true)
    precondition(LyricFeed.netEaseURL("42&lv=1") == nil)
    let lyric=TimedLyrics.parse("[ar:Test]\n[offset:100]\n[00:05.35][00:12.2]second\n[00:00.100]first\n[bad timestamp]")
    precondition(lyric.count == 3 && lyric[0].text=="first")
    precondition(abs(lyric[1].start-5.25)<0.0001 && abs(lyric[2].start-12.1)<0.0001)
    precondition(TimedLyrics.current(lyric,at:5.24)?.text=="first")
    precondition(TimedLyrics.current(lyric,at:5.25)?.text=="second")
    let base:[String:Any]=["bundleIdentifier":"com.netease.163music","title":"Demo","playing":true,"playbackRate":1.5,"elapsedTimeMicros":20_000_000,"durationMicros":120_000_000,"timestampEpochMicros":1_000_000]
    let demoSong=Song.decode(base)!
    precondition(demoSong.position(at:Date(timeIntervalSince1970:5)) == 26)
    precondition(demoSong.position(at:Date(timeIntervalSince1970:1000)) == 120)
    var paused=base; paused["playing"]=false
    precondition(Song.decode(paused)!.position(at:Date())==20)
    let testFeed=LyricFeed()
    let first=Track(source:"com.apple.Music",title:"One",artist:"Artist",duration:120)
    let next=Track(source:"com.apple.Music",title:"Two",artist:"Artist",duration:120)
    testFeed.update(first,allowExternal:false)
    testFeed.preview(lyric)
    testFeed.update(next,allowExternal:false)
    precondition(testFeed.lines.isEmpty)
    testFeed.update(nil,allowExternal:false)
    precondition(testFeed.lines.isEmpty && testFeed.status == .ready)
    precondition(first.fits(title:"one",artists:["Artist"],seconds:121))
    precondition(!first.fits(title:"One",artists:["Another"],seconds:120))
    precondition(!first.fits(title:"One",artists:["Artist"],seconds:280))
    precondition(TimedLyrics.current(lyric,at:12.25)?.text=="second")
    precondition(TimedLyrics.current(lyric,at:1.1)?.text=="first")
    precondition(TimedLyrics.parse("[00:60.01]invalid").isEmpty)
    let line=LyricLine(start:2,text:"云在山的另一边慢慢走过草地")
    precondition(line.pages.count==2 && line.pages.joined()==line.text)
    precondition(line.page(at:2,until:8)==line.pages.first && line.page(at:7.9,until:8)==line.pages.last)
    precondition(line.page(at:3,until:8)==line.pages.first)
    precondition(LyricLine(start:0,text:"晚风经过").pages==["晚风经过"])
    let comma=LyricLine(start:0,text:"云在山的另一边，慢慢走过草地")
    precondition(comma.pages==["云在山的另一边，","慢慢走过草地"])
    let emoji=LyricLine(start:5,text:"一二三四五六七八九👩‍💻一起散步")
    precondition(emoji.pages.joined()==emoji.text && emoji.pages.contains{$0.contains("👩‍💻")})
    for display in MusicMode.allCases {
        let w=Wings(percentage:false,indicator:false,music:true,shelf:false,mode:display)
        precondition(w.left>0 && (w.right>0)==(display != .standard))
        precondition(w.caption == (display == .lyrics))
        for flags in 0..<8 {
            let bars=Wings(percentage:flags&1 != 0,indicator:flags&2 != 0,music:true,shelf:flags&4 != 0,mode:display)
            for h:CGFloat in [28,32,38] {
                let frame=bars.idleFrame(mid:756,top:982,width:185,height:h)
                precondition(frame.height==h && frame.maxY==982 && frame.minX+bars.left==664)
                precondition(!HoverArea.contains(.init(x:756,y:frame.minY-10),frame:frame,expanded:false))
            }
        }
        let idle=Wings(percentage:false,indicator:false,music:false,shelf:false,mode:display)
        precondition(idle.empty && !idle.caption)
    }
    let runners:[RunnerStyle:(Int,Int)]=[.cat:(5,63),.rabbit:(5,43),.shiba:(8,58),.corgi:(7,61),.fox:(8,65)]
    precondition(runners.count+1==RunnerStyle.allCases.count && RunnerStyle.bars.frames.isEmpty)
    for (style,expected) in runners {
        precondition(style.frames.count==expected.0 && style.frames.allSatisfy{$0.width==expected.1 && $0.height==36})
        precondition(style.menuImage?.isTemplate==true)
    }
    let f=NSRect(x:609,y:950,width:295,height:32)
    precondition(HoverArea.contains(.init(x:756,y:982),frame:f,expanded:false))
    precondition(!HoverArea.contains(.init(x:756,y:983),frame:f,expanded:false))
    precondition(!HoverArea.contains(.init(x:1500,y:982),frame:f,expanded:false))
    let opened=NSRect(x:526,y:698,width:460,height:284)
    precondition(HoverArea.contains(.init(x:519,y:693),frame:opened,expanded:true))
    precondition(!HoverArea.contains(.init(x:519,y:680),frame:opened,expanded:true))
    for speed in HoverSpeed.allCases {
        let open=PanelTransition(from:f,to:opened,duration:speed.opening,spring:true,lastTick:0)
        let close=PanelTransition(from:opened,to:f,duration:speed.closing,spring:false,lastTick:0)
        precondition(open.frame(at:0)==f && open.frame(at:speed.opening)==opened)
        precondition(close.frame(at:0)==opened && close.frame(at:speed.closing)==f)
        var stalled=open
        precondition(stalled.advance(to:0.25)==open.frame(at:0.025))
        var last=opened.height
        for i in 0...100 {
            let t=Double(i)/100
            let growing=open.frame(at:speed.opening*t)
            let shrinking=close.frame(at:speed.closing*t)
            precondition(growing.maxY==982 && growing.height<=opened.height+4 && growing.height>=f.height)
            precondition(shrinking.maxY==982 && shrinking.height<=last && shrinking.height>=f.height)
            last=shrinking.height
        }
    }
    precondition(APIProfile.normalize("https://example.org/v1")?.absoluteString == "https://example.org/v1/chat/completions")
    precondition(APIProfile.normalize("https://example.org/v1/chat/completions")?.absoluteString == "https://example.org/v1/chat/completions")
    precondition(APIProfile.normalize("https://example.org")?.absoluteString == "https://example.org/v1/chat/completions")
    precondition(APIProfile.normalize("http://example.org/v1") == nil)
    for addr in ["https://example.org","https://example.org/v1/","https://example.org/v1/models","https://example.org/v1/chat/completions/"] {
        let catalog=ModelCatalog.endpoint(for:APIProfile.normalize(addr)!)
        precondition(catalog?.absoluteString=="https://example.org/v1/models", "bad endpoint: "+addr+" -> "+String(describing:catalog))
    }
    let alt=try ModelCatalog.parse(Data(#"{"models":[{"name":"demo"}]}"#.utf8))
    precondition(alt==["demo"])
    for flags in 0..<16 {
        let wings=Wings(percentage:flags&1 != 0,indicator:flags&2 != 0,music:flags&4 != 0,shelf:flags&8 != 0)
        let rect=wings.idleFrame(mid:756,top:982,width:185,height:32)
        precondition(rect.minX == (flags&5 == 5 ? 582 : (flags&5 != 0 ? 609:664)) && rect.maxX == (flags&10 != 0 ? 904:849))
        precondition(wings.empty == (flags == 0))
        precondition(HoverArea.contains(.init(x:756,y:982),frame:rect,expanded:false))
    }
    let suite="nest-test-"+UUID().uuidString
    let defaults=UserDefaults(suiteName:suite)!
    defer { defaults.removePersistentDomain(forName:suite) }
    let saved="https://example.org/v1/chat/completions"
    defaults.set(["url":saved,"remember":true,"model":"mock"],forKey:"apiProfile")
    let launch=Organizer(Shelf())
    APIProfile.restore(launch,defaults:defaults)
    precondition(launch.key.isEmpty && launch.address==saved && launch.model=="mock")
    precondition(APIProfile.savedKey(at:saved,defaults:defaults))
    precondition(!APIProfile.savedKey(at:"https://example.net/v1/chat/completions",defaults:defaults))
    defaults.removeObject(forKey:"apiProfile")
    let settings=Organizer(Shelf())
    try APIProfile.save(settings,url:"https://example.org/v1/chat/completions",model:"test-model",key:"test-volatile",remember:false,defaults:defaults)
    let restored=Organizer(Shelf())
    APIProfile.restore(restored,defaults:defaults)
    precondition(restored.key.isEmpty && restored.model=="test-model" && restored.address==settings.address)
    precondition(!String(describing:defaults.dictionary(forKey:"apiProfile")).contains("test-volatile"))
    for flags in 0..<16 {
        let show=Placement.allowed(builtIn:flags&1 != 0,active:flags&2 != 0,mirror:flags&4 != 0,hidden:flags&8 != 0)
        precondition(show == (flags == 3))
    }
    let a=Counters(user:.max,system:1,idle:0,nice:0)
    let b=Counters(user:0,system:2,idle:6,nice:0)
    precondition(b.since(a)==0.25 && a.since(a)==nil)
    precondition(Counters.memory() != nil)
    let monitor=Monitor()
    for (load,expected) in [(0.01,0.45),(0.12,0.95),(0.4,1.55),(0.8,2.3)] {
        monitor.history=[load]; precondition(monitor.speed==Float(expected))
    }
    for id in ["com.netease.163music","com.tencent.QQMusicMac","com.apple.Music"] {
        let song=Song.decode(["bundleIdentifier":id,"title":"示例","playing":true])
        precondition(song?.source == id && song?.playing == true)
    }
    precondition(Song.decode(["bundleIdentifier":"com.apple.Safari","title":"movie"]) == nil)
    precondition(Planner.endpoint("http://remote.invalid/v1/chat/completions")==nil)
    precondition(Planner.endpoint("https://user:pwd@example.org/v1/chat/completions")==nil)
    precondition(Planner.endpoint("https://example.org/v1/chat/completions") != nil)
    precondition((try? Planner.parse(Data("{}".utf8),files:[])) == nil)
    let fm=FileManager.default
    let tmp=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at:tmp,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:tmp) }
    let picture=tmp.appendingPathComponent("原图.png")
    let log=tmp.appendingPathComponent("app.log")
    let link=tmp.appendingPathComponent("symlink")
    try Data("image".utf8).write(to:picture)
    try Data("log".utf8).write(to:log)
    try fm.createSymbolicLink(at:link,withDestinationURL:log)
    precondition(!Material(link).eligible && !Material(tmp).eligible)
    let s=Shelf()
    s.add(Material(picture)); s.add(Material(picture))
    precondition(s.items.count==1)
    let text=Material(text:"复现步骤：接入外屏")
    s.add(text)
    let need="原图、复现步骤、运行日志"
    let empty=Pack.local(need,s.items)
    precondition(empty.count==3 && !Pack.valid(empty,s.items))
    precondition((try? Pack.make(empty,files:s.items,root:tmp)) == nil)
    s.add(Material(log))
    var list=Pack.local(need,s.items)
    list.append(list[0])
    let result=try Pack.make(list,files:s.items,root:tmp)
    let out=tmp.appendingPathComponent("unpacked")
    let p=Process(); p.executableURL=URL(fileURLWithPath:"/usr/bin/ditto")
    p.arguments=["-x","-k",result.path,out.path]
    try p.run(); p.waitUntilExit()
    precondition(p.terminationStatus==0)
    let paths=try fm.contentsOfDirectory(at:out,includingPropertiesForKeys:nil)
    let bytes=try paths.map{try String(contentsOf:$0,encoding:.utf8)}
    precondition(paths.count==3 && Set(bytes)==Set(["image","log",text.text!]))
    let original=try Data(contentsOf:picture)
    precondition(original==Data("image".utf8))
    let drop=Shelf()
    precondition(drop.receive([text.provider,Material(picture).provider,Material(URL(string:"https://example.org/test")!).provider]))
    waitFor { drop.items.count == 3 }
    precondition(drop.items.contains{$0.url==picture} && drop.items.contains{$0.text==text.text} && drop.items.contains{$0.url?.host=="example.org"})
    try fm.removeItem(at:log)
    try fm.createSymbolicLink(at:log,withDestinationURL:picture)
    precondition((try? Pack.make(list,files:s.items,root:tmp)) == nil)
    print("Display, CPU, media fixtures, lyrics, URL rules, drag providers, ZIP round-trip, missing items, symlink tests passed")
}
