import SwiftUI
import Combine
import Carbon

struct Placement {
    static func allowed(builtIn:Bool, active:Bool, mirror:Bool, hidden:Bool) -> Bool {
        builtIn && active && !mirror && !hidden
    }
    static func screen(hidden:Bool, testAsleep:Bool = false) -> NSScreen? {
        NSScreen.screens.first { s in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {return false}
            let id = n.uint32Value
            return allowed(builtIn:CGDisplayIsBuiltin(id) != 0,active:CGDisplayIsActive(id) != 0 || (testAsleep && CGDisplayIsAsleep(id) != 0),
                           mirror:CGDisplayIsInMirrorSet(id) != 0 || CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay,hidden:hidden)
        }
    }
}

final class IslandHost: NSHostingView<Island> {
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
}
final class NotchPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
    var pair: ((Bool)->Void)?
    override func mouseEntered(with event:NSEvent) { pair?(true) }
    override func mouseExited(with event:NSEvent) { pair?(false) }
}
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let shelf = Shelf(), state = IslandState(), meter = Monitor(), player = Player()
    lazy var organizer = Organizer(shelf)
    let panel = NotchPanel(contentRect:.init(x:0,y:0,width:300,height:32),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    let pods=PodsMonitor()
    let power=PowerMonitor()
    var noticeTimeout:DispatchWorkItem?
    var editor:NSWindow?
    var preferences:NSWindow?
    static let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.2.17"
    let route=SettingsRoute()
    lazy var loginItem = testing ? LoginItem(service:TestLoginService()) : LoginItem()
    let draft=Draft()
    var status:NSStatusItem!
    var key:HotKey?
    var hidden = UserDefaults.standard.bool(forKey:"presentation")
    var asleep = false
    var motion=[Any]()
    var wasInside:Bool?
    var suppressed=false
    var pending:DispatchWorkItem?
    var hint:DispatchWorkItem?
    var displayLink:CADisplayLink?
    var transition:PanelTransition?
    var sink:AnyCancellable?
    var songSink:AnyCancellable?
    var layoutSink:AnyCancellable?
    var testing = CommandLine.arguments.contains("--smoke")
    var screen:NSScreen? { Placement.screen(hidden:hidden || asleep, testAsleep:testing) }
    var top:CGFloat = 0, mid:CGFloat = 0

    func applicationDidFinishLaunching(_ n:Notification) {
        let mainMenu=NSMenu()
        let edit=NSMenu(title:"编辑")
        for (title, action, key) in [("撤销","undo:","z"),("重做","redo:","Z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:title,action:Selector(action),keyEquivalent:key)
        }
        mainMenu.addItem(NSMenuItem())
        mainMenu.items[0].submenu=NSMenu(title:"NestIsland")
        mainMenu.addItem(NSMenuItem())
        mainMenu.items[1].submenu=edit
        NSApp.mainMenu=mainMenu
        // Setting isFloatingPanel changes the level to .floating, so set the level last.
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue:NSWindow.Level.statusBar.rawValue+1)
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = false
        panel.isMovable = false; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        let v = IslandHost(rootView:Island(state:state,meter:meter,shelf:shelf,player:player))
        v.sizingOptions = []
        panel.contentView = v
        v.addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect,.enabledDuringMouseDrag],owner:panel,userInfo:nil))
        panel.pair = { [weak self] _ in self?.pointerMoved() }
        power.changed = { [weak self] reading in self?.showPower(reading) }
        state.openAudio = { [weak self] in
            guard let self else {return}
            self.state.resetPages()
            self.state.tray=false
            self.state.showAudio=true
            self.state.outputs.open(preview:self.testing ? [] : nil)
        }
        pods.changed = { [weak self] reading,event in self?.receivePods(reading,event:event) }
        state.openDevice = { [weak self] in self?.showPodsDetails() }
        state.pane = { [weak self] name in
            guard let self,!self.testing,let url=URL(string:"x-apple.systempreferences:"+name) else {return}
            self.collapse()
            NSWorkspace.shared.open(url)
        }
        state.expand = { [weak self] in self?.expand() }
        state.openActivityMonitor = { [weak self] in self?.openActivityMonitor() }
        state.togglePercentage = { [weak self] in self?.percentage() }
        state.toggle = { [weak self] in self?.runner() }
        state.leave = { [weak self] in self?.pointerMoved(force:true) }
        state.selectMode = { [weak self] in self?.mode($0) }
        state.settings = { [weak self] in self?.openSettings() }
        state.work = { [weak self] item in self?.work(item) }
        sink = shelf.$items.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.organizer.changed(); self?.updateWings() }
        }
        songSink=player.$song.map { $0?.isMusic }.removeDuplicates()
            .receive(on:DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateWings()
                self?.refreshHeight()
            }
        layoutSink=state.$tray.combineLatest(state.$showDevice,state.$pods.map { $0?.device != nil },state.$inlinePods.map { $0 != nil })
            .map { $0 || $1 ? 2 : ($2 || $3 ? 1 : 0) }
            .removeDuplicates().combineLatest(state.$ranking,state.$showAudio).receive(on:DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshHeight() }
        NotificationCenter.default.addObserver(self,selector:#selector(reposition),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self,selector:#selector(reposition),name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        center.addObserver(self,selector:#selector(sleepNow),name:NSWorkspace.screensDidSleepNotification,object:nil)
        center.addObserver(self,selector:#selector(wake),name:NSWorkspace.screensDidWakeNotification,object:nil)
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        if testing { player.demo=true; player.mode = .standard }
        if !testing {
            APIProfile.restore(organizer)
            let shortcut = HotKey(id:1) { [weak self] in self?.privacy() }
            if shortcut.install(key:kVK_ANSI_I,modifiers:controlKey|optionKey|cmdKey) { key = shortcut }
        }
        reposition()
        if testing { smoke() }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        if testing { return true }
        if !hidden { expand() }
        else { status.button?.performClick(nil) }
        return true
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        if sender === preferences { route.reset(draft) }
        else { organizer.cancel() }
        return true
    }
    @objc func openSettings() { showSettings(.island) }
    @objc func openAPISettings() { showSettings(.api) }
    func showSettings(_ page:SettingsPage) {
        guard let s=screen else { return }
        collapse()
        if preferences == nil {
            let w=NSWindow(contentRect:NSRect(origin:.zero,size:PreferencesView.size),styleMask:[.titled,.closable],backing:.buffered,defer:false)
            w.title="NestIsland · 设置"; w.isReleasedWhenClosed=false
            w.isMovable=false; w.delegate=self
            let host=NSHostingView(rootView:PreferencesView(app:self,route:route))
            host.sizingOptions=[]; w.contentView=host
            preferences=w
        }
        guard let w=preferences else {return}
        if page == .island {loginItem.refresh()}
        route.select(page,draft:draft,organizer:organizer)
        w.setFrameOrigin(.init(x:s.visibleFrame.midX-w.frame.width/2,y:s.visibleFrame.midY-w.frame.height/2))
        if !testing { NSApp.activate(ignoringOtherApps:true) }
        w.makeKeyAndOrderFront(nil)
    }
    func applicationWillTerminate(_ n:Notification) {
        pods.stop(); power.stop(); noticeTimeout?.cancel()
        stopMotion(); draft.cancel(); organizer.cancel(); player.stop(); meter.stop(); key?.uninstall()
        try? FileManager.default.removeItem(at:organizer.temp)
    }
    func menu() {
        let icon = hidden ? "eye.slash" : "rectangle.topthird.inset.filled"
        status.button?.image = NSImage(systemSymbolName:icon,accessibilityDescription:"NestIsland") ?? NSImage(systemSymbolName:"hare",accessibilityDescription:"NestIsland")
        status.button?.toolTip = hidden ? "NestIsland · 演示模式" : "NestIsland"
        let m=NSMenu()
        func add(_ title:String, _ action:Selector?, _ checked:Bool = false) {
            let i = NSMenuItem(title:title,action:action,keyEquivalent:"")
            i.target = self; i.state = checked ? .on : .off; m.addItem(i)
        }
        add("NestIsland  ·  " + Self.version,nil)
        if screen != nil {
            add("设置…",#selector(openSettings))
            add("API 设置…",#selector(openAPISettings))
            add("打开暂存",#selector(openShelf))
            add("按要求备齐材料…",#selector(openWork))
            add("体验材料清点示例",#selector(demo))
        } else if !hidden { add("内屏不可用或正在镜像",nil) }
        m.addItem(.separator())
        add("演示模式" + (key == nil ? "" : "    ⌃⌥⌘I"),#selector(privacy),hidden)
        add("打开活动监视器",#selector(openActivityMonitor))
        add("收起时显示 CPU 占比",#selector(percentage),meter.percentage)
        add("显示负载样式",#selector(runner),meter.runner)
        let look=NSMenuItem(title:"负载样式",action:nil,keyEquivalent:"")
        let choices=NSMenu()
        for style in RunnerStyle.allCases {
            let item=choices.addItem(withTitle:style.title,action:#selector(changeStyle(_:)),keyEquivalent:"")
            item.target=self; item.representedObject=style.rawValue
            item.image=style.menuImage
            item.state = meter.style == style ? .on : .off
        }
        m.addItem(look); look.submenu=choices
        m.addItem(.separator())
        add("播放展示",#selector(music),player.enabled)
        let musicMenu=NSMenuItem(title:"音乐模式 · " + player.mode.label,action:nil,keyEquivalent:"")
        let modes=NSMenu()
        for mode in MusicMode.allCases {
            let item=modes.addItem(withTitle:mode.label,action:#selector(pickMode(_:)),keyEquivalent:"")
            item.representedObject=mode.rawValue; item.target=self
            item.image=NSImage(systemSymbolName:mode.symbol,accessibilityDescription:nil)
            item.state = player.mode == mode ? .on : .off
            if mode == .lyrics {item.toolTip="网易云音乐将按当前曲目 ID 从网易云获取同步歌词"}
        }
        modes.addItem(.separator())
        let audio=modes.addItem(withTitle:"实时频谱",action:#selector(toggleAudio),keyEquivalent:"")
        audio.target=self; audio.state = player.live ? .on : .off
        audio.toolTip="需要系统音频权限，仅在本机分析当前播放器的频谱。关闭后使用播放动画"
        let lyrics=modes.addItem(withTitle:"允许 LRCLIB 补充歌词",action:#selector(toggleExternal),keyEquivalent:"")
        lyrics.target=self; lyrics.state = player.external ? .on : .off
        lyrics.toolTip="缺少网易云歌词或使用其他播放器时，按曲名和歌手向 LRCLIB 查询"
        m.addItem(musicMenu); musicMenu.submenu=modes
        m.addItem(.separator())
        add("退出 NestIsland",#selector(quit))
        m.delegate=self; status.menu = m
    }
    func menuWillOpen(_ menu:NSMenu) {
        menu.items.first(where:{$0.action == #selector(demo)})?.isHidden = !shelf.items.isEmpty || !organizer.need.isEmpty
    }
    @objc func demo() {
        guard screen != nil, shelf.items.isEmpty, organizer.need.isEmpty else { return }
        let message = Material(text:"原图、复现步骤、运行日志")
        shelf.add(message)
        shelf.add(Material(text:"复现步骤：连接外屏，将外屏设为主屏，再切回内屏。"))
        shelf.add(Material(text:"运行日志：示例记录，内屏已连接。"))
        work(message); organizer.local()
        organizer.message = "示例缺一张原图。拖入任意测试图片，再手动为「原图」选择附件。"
    }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func changeStyle(_ sender:NSMenuItem) {
        guard let name=sender.representedObject as? String,let choice=RunnerStyle(rawValue:name) else { return }
        chooseStyle(choice)
    }
    func chooseStyle(_ choice:RunnerStyle) {
        meter.style=choice
        if !testing { UserDefaults.standard.set(choice.rawValue,forKey:"runnerStyle") }
        menu()
    }
    @objc func percentage() {
        meter.percentage.toggle()
        if !testing { UserDefaults.standard.set(!meter.percentage,forKey:"hideCPUPercent") }
        updateWings(); menu()
    }
    @objc func runner() {
        meter.runner.toggle()
        if !testing { UserDefaults.standard.set(!meter.runner,forKey:"still") }
        updateWings(); menu()
    }
    @objc func pickMode(_ item:NSMenuItem) {
        if let raw=item.representedObject as? String, let value=MusicMode(rawValue:raw) {mode(value)}
    }
    func mode(_ value:MusicMode) {
        player.mode=value
        if !testing {UserDefaults.standard.set(value.rawValue,forKey:"musicMode")}
        player.sync()
        updateWings(); menu()
    }
    @objc func toggleAudio() {
        player.live.toggle()
        if !testing { UserDefaults.standard.set(player.live,forKey:"liveMusicWave") }
        player.sync(); menu()
    }
    @objc func toggleExternal() {
        player.external.toggle()
        if !testing { UserDefaults.standard.set(player.external,forKey:"externalLyrics") }
        if !testing && player.mode == .lyrics {player.lyrics.update(player.lyricTrack,allowExternal:player.external,retry:true)}
        menu()
    }
    func toggleOtherMedia() {
        player.includeOther.toggle()
        guard !testing else {return}
        UserDefaults.standard.set(player.includeOther,forKey:"includeOtherMedia")
        // Re-subscribe so the current Now Playing snapshot uses the new filter.
        player.stop()
        if player.enabled && screen != nil {player.start()}
    }
    @objc func music() {
        player.enabled.toggle()
        if testing {menu(); return}
        UserDefaults.standard.set(!player.enabled,forKey:"mutePlayer")
        if player.enabled && screen != nil { player.start() } else { player.stop() }
        menu()
    }
    @objc func privacy() {
        hidden.toggle()
        if !testing { UserDefaults.standard.set(hidden,forKey:"presentation") }
        reposition()
    }
    @objc func wake() {
        asleep=false; reposition()
        DispatchQueue.main.asyncAfter(deadline:.now()+1) { [weak self] in
            if let self, !self.panel.isVisible { self.reposition() }
        }
    }
    @objc func sleepNow() { asleep=true; reposition() }
    @objc func reposition() {
        stopMotion()
        panel.orderOut(nil)
        cancelPodsNotice()
        state.resetPages()
        syncPods()
        syncPower()
        editor?.orderOut(nil); preferences?.orderOut(nil); route.reset(draft)
        state.expanded=false; state.targeting=false
        state.reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        menu()
        guard let s=screen else {
            meter.stop(); player.stop(); organizer.cancel(); return
        }
        mid = s.frame.midX; top=s.frame.maxY
        if let l=s.auxiliaryTopLeftArea, let r=s.auxiliaryTopRightArea {
            mid = (l.maxX+r.minX)/2
            state.cutWidth = max(100,r.minX-l.maxX)
        }
        state.cutHeight = max(28,s.safeAreaInsets.top)
        updateWings()
        panel.setFrame(compactFrame,display:true)
        panel.orderFrontRegardless()
        meter.start(); if !testing { player.start(); player.sync() }; listenForMotion()
    }
    var compactFrame:NSRect {
        state.wings.idleFrame(mid:mid,top:top,width:state.cutWidth,height:state.cutHeight)
    }
    func updateWings() {
        let wings=Wings(percentage:meter.percentage, indicator:meter.runner && !state.reduce,
                        music:player.song != nil, shelf:!shelf.items.isEmpty,mode:player.compactMode)
        guard wings != state.wings else { return }
        state.wings=wings
        if panel.isVisible && !state.expanded && !state.hasNotice {
            resize(to:compactFrame,duration:0.18)
            pointerMoved(force:true)
        }
    }
    private func refreshHeight() {
        guard state.expanded,panel.isVisible, (transition?.to ?? panel.frame) != expandedFrame else {return}
        resize(to:expandedFrame,duration:0.22)
        pointerMoved(force:true)
    }
    func expand() {
        guard screen != nil, panel.isVisible else { return }
        cancelHover()
        wasInside=true; suppressed=false
        state.expanded=true
        cancelPodsNotice()
        resize(to:expandedFrame,duration:state.hoverSpeed.opening,spring:true)
    }
    func collapse() {
        cancelHover()
        state.expanded=false
        state.resetPages()
        cancelPodsNotice()
        suppressed=insideIsland()
        wasInside=suppressed
        resize(to:compactFrame,duration:state.hoverSpeed.closing)
    }
    @objc func openActivityMonitor() {
        if state.expanded {collapse()}
        guard !testing else {return}
        let workspace=NSWorkspace.shared
        guard let url=workspace.urlForApplication(withBundleIdentifier:"com.apple.ActivityMonitor") else {
            let alert=NSAlert()
            alert.messageText="找不到活动监视器"
            alert.informativeText="请检查「应用程序」中的「实用工具」文件夹。"
            alert.runModal()
            return
        }
        let config=NSWorkspace.OpenConfiguration()
        config.activates=true
        config.createsNewApplicationInstance=false
        workspace.openApplication(at:url,configuration:config) { _,error in
            if let error {DispatchQueue.main.async {NSApp.presentError(error)}}
        }
    }
    @objc func openShelf() { state.resetPages(); state.tray=true; expand() }
    @objc func openWork() { work(nil) }
    func work(_ item:Material?) {
        guard let s=screen else {return}
        if !organizer.working { organizer.config=false }
        if let item, !organizer.packing { organizer.use(item) }
        collapse()
        if editor == nil {
            let w=NSWindow(contentRect:NSRect(x:0,y:0,width:740,height:560),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            w.title="NestIsland"; w.isReleasedWhenClosed=false
            w.isMovable=false; w.styleMask.remove(.resizable); w.delegate=self
            let host=NSHostingView(rootView:Workbench(o:organizer,shelf:shelf,settings:{ [weak self] in self?.openAPISettings() }))
            host.sizingOptions=[]; w.contentView=host
            editor=w
        }
        guard let w=editor else {return}
        let area=s.visibleFrame
        w.setFrameOrigin(NSPoint(x:area.midX-w.frame.width/2,y:area.midY-w.frame.height/2))
        if !testing { NSApp.activate(ignoringOtherApps:true) }
        w.makeKeyAndOrderFront(nil)
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments.contains("--test") { runTests(); exit(0) }
if CommandLine.arguments.contains("--api-test"), let port = UInt16(CommandLine.arguments.last!) {
    testLoopback(port); exit(0)
}
let delegate = App()
app.delegate=delegate
app.run()
