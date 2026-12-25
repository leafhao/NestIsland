import SwiftUI

enum SettingsPage:String,CaseIterable {
    case island = "显示与负载"
    case music = "音乐与歌词"
    case api = "AI 与 API"
    var symbol:String {
        switch self {
        case .island: return "rectangle.topthird.inset.filled"
        case .music: return "music.note"
        case .api: return "sparkles"
        }
    }
    var tint:Color {
        switch self {
        case .island: return .blue
        case .music: return .pink
        case .api: return .purple
        }
    }
}

final class SettingsRoute:ObservableObject {
    @Published var page:SettingsPage = .island
    private(set) var loadedAPI=false
    func select(_ page:SettingsPage,draft:Draft,organizer:Organizer) {
        if page != .api && draft.unlocking { draft.cancel() }
        if page == .api && !loadedAPI {
            loadedAPI=true
            draft.load(organizer)
        }
        self.page=page
    }
    func reset(_ draft:Draft) {
        draft.cancel()
        draft.key=""
        loadedAPI=false
        page = .island
    }
}

struct PreferencesView:View {
    unowned let app:App
    @ObservedObject var route:SettingsRoute
    static let sidebar:CGFloat=174
    static let size=CGSize(width:sidebar+1+APISettings.size.width,height:APISettings.size.height)

    var body:some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:7) {
                    Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:36,height:36)
                    Text("NestIsland").font(.headline)
                }.padding(.leading,3).padding(.bottom,15)
                ForEach(SettingsPage.allCases,id:\.self) { page in
                    let selected=page==route.page
                    Button {
                        route.select(page,draft:app.draft,organizer:app.organizer)
                    } label: {
                        HStack(spacing:10) {
                            Image(systemName:page.symbol).font(.system(size:13,weight:.semibold))
                                .foregroundStyle(.white).frame(width:24,height:24)
                                .background(page.tint,in:RoundedRectangle(cornerRadius:6))
                            Text(page.rawValue).fontWeight(selected ? .semibold : .regular)
                            Spacer()
                        }.padding(.horizontal,9).frame(height:40)
                        .background(selected ? Color.accentColor.opacity(0.15) : .clear,in:RoundedRectangle(cornerRadius:9))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer()
                Text("版本 " + App.version).font(.caption).foregroundStyle(.secondary).padding(.leading,10)
            }.padding(.horizontal,12).padding(.vertical,20).frame(width:Self.sidebar)
                .background(Color.primary.opacity(0.035))
            Divider().frame(width:1)
            Group {
                switch route.page {
                case .island: DisplayOptions(app:app,meter:app.meter,state:app.state)
                case .music: MusicOptions(app:app,player:app.player,state:app.state)
                case .api: APISettings(d:app.draft,o:app.organizer,close:{ [weak app] in app?.preferences?.performClose(nil) })
                }
            }.frame(width:APISettings.size.width,height:APISettings.size.height)
        }.frame(width:Self.size.width,height:Self.size.height)
        .background(Color(nsColor:.windowBackgroundColor))
    }
}

private struct SettingsGroup<Content:View>:View {
    let title:String
    @ViewBuilder let content:()->Content
    init(_ title:String,@ViewBuilder content:@escaping ()->Content) {
        self.title=title; self.content=content
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text(title).font(.headline)
            VStack(alignment:.leading,spacing:13) {content()}
                .padding(15).frame(maxWidth:.infinity,alignment:.leading)
                .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(Color.primary.opacity(0.08)))
        }
    }
}

private struct SettingSwitch:View {
    let title:String, detail:String, enabled:Bool
    let change:()->Void
    init(_ title:String,_ detail:String,_ enabled:Bool,change:@escaping ()->Void) {
        self.title=title; self.detail=detail; self.enabled=enabled; self.change=change
    }
    var body:some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:4) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
            Toggle(title,isOn:Binding(get:{enabled},set:{if $0 != enabled {change()}}))
                .labelsHidden().toggleStyle(.switch).accessibilityLabel(title)
        }
    }
}

private struct DisplayOptions:View {
    unowned let app:App
    @ObservedObject var meter:Monitor
    @ObservedObject var state:IslandState
    private var styleHint:String {
        if state.reduce {return "系统已开启「减少动态效果」，负载样式暂时隐藏。"}
        if !meter.runner {return "已隐藏。开启后，所选样式将在刘海右侧显示。"}
        return meter.style == .bars ? "亮起的条数随 CPU 占用率变化。" : "在刘海右侧显示，动画速度随 CPU 占用率变化。"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Text(SettingsPage.island.rawValue).font(.title2.bold())
                Spacer()
                LoginItemSwitch(item:app.loginItem)
            }
            SettingsGroup("收起时显示") {
                SettingSwitch("CPU 占比","在刘海左侧显示。展开后，概览始终显示占比和趋势。",meter.percentage,change:app.percentage)
                Divider()
                SettingSwitch("负载样式",styleHint,meter.runner,change:app.runner)
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:8) {
                    ForEach(RunnerStyle.allCases,id:\.self) { style in
                        let selected=meter.style==style
                        Button { app.chooseStyle(style) } label: {
                            HStack(spacing:9) {
                                ZStack {
                                    Capsule().fill(.black).frame(width:56,height:29)
                                    if state.reduce && style != .bars {
                                        RunnerIcon(style:style).foregroundStyle(.white).frame(width:33,height:18)
                                    } else {
                                        LoadIndicator(style:style,rate:1,usage:0.6).frame(width:33,height:18)
                                    }
                                }
                                Text(style.title).font(.callout).fontWeight(selected ? .semibold : .regular)
                            }.frame(maxWidth:.infinity).padding(.vertical,8)
                                .background(selected ? Color.accentColor.opacity(0.075) : Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:10))
                                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(selected ? Color.accentColor : .clear,lineWidth:1.5))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(style.title).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                HStack {
                    Text("动画来自 Takuto Nakamura（Kyome22）").foregroundStyle(.secondary)
                    Spacer()
                    Link("RunCat Runner Gallery ↗",destination:URL(string:"https://github.com/runcat-dev/RunnerGallery")!)
                }.font(.caption)
            }
            HStack(spacing:12) {
                Text("悬停展开").font(.headline)
                Picker("悬停展开",selection:Binding(get:{state.hoverSpeed},set:{ speed in
                    state.hoverSpeed=speed
                    if !app.testing { UserDefaults.standard.set(speed.rawValue,forKey:"hoverSpeed") }
                })) {
                    ForEach(HoverSpeed.allCases,id:\.self) { speed in
                        Text(speed.title).tag(speed)
                    }
                }.labelsHidden().pickerStyle(.segmented).accessibilityLabel("悬停展开")
                    .help("调节鼠标停留时间与展开速度。点击可直接展开。")
            }
            SettingsGroup("屏幕与隐私") {
                Label("仅在 MacBook 内屏显示，镜像投屏时自动隐藏。",systemImage:"laptopcomputer")
                Divider()
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Text("演示模式").fontWeight(.medium)
                        Text(app.key == nil ? "隐藏灵动岛和所有窗口，在菜单栏恢复。" : "隐藏灵动岛和所有窗口，通过菜单栏或 ⌃⌥⌘I 恢复。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("开启演示模式",action:app.privacy)
                }
            }
            Spacer(minLength:0)
            Toggle("插拔电源时显示电量与充电状态",isOn:Binding(get:{state.powerEnabled},set:{if $0 != state.powerEnabled {app.togglePower()}}))
                .toggleStyle(.switch).controlSize(.small)
        }.padding(24)
    }
}

private struct MusicOptions:View {
    unowned let app:App
    @ObservedObject var player:Player
    @ObservedObject var state:IslandState
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(SettingsPage.music.rawValue).font(.title2.bold())
            SettingsGroup("播放器") {
                SettingSwitch("播放展示","播放时自动显示，暂停 30 秒后收起。支持网易云音乐、QQ 音乐等。",player.enabled,change:app.music)
                Divider()
                SettingSwitch("其他媒体","显示播客、网页和视频等。音乐优先，其他媒体不查歌词、不采集音频。",player.includeOther,change:app.toggleOtherMedia)
                    .disabled(!player.enabled)
                Divider()
                Text("音乐显示模式").fontWeight(.medium)
                Picker("显示模式",selection:Binding(get:{player.mode},set:app.mode)) {
                    ForEach(MusicMode.allCases,id:\.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }.labelsHidden().pickerStyle(.segmented).accessibilityLabel("显示模式")
                Text(modeHint).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            SettingsGroup("频谱与歌词") {
                SettingSwitch("实时频谱","需系统音频权限。仅本机分析播放器频谱，不保存或上传音频。",player.live,change:app.toggleAudio)
                Divider()
                SettingSwitch("允许 LRCLIB 补充歌词","未匹配到歌词时，将曲名和歌手发送给 LRCLIB，仅适用于音乐播放器。",player.external,change:app.toggleExternal)
            }
            VStack(alignment:.leading,spacing:10) {
                SettingSwitch("AirPods 动态提醒","连接、断开、切换输出或耳机电量低于 20% 时提示。点耳机查看电量、切换输出。",state.podsEnabled,change:app.togglePods)
                if state.podsEnabled, let reading=state.pods, let device=reading.device {
                    Button("预览连接提醒") {
                        app.showPods(PodsNotice(event:.connected,device:device,output:reading.output))
                    }.buttonStyle(.link).font(.callout)
                }
            }
            Spacer(minLength:0)
        }.padding(24)
    }
    private var modeHint:String {
        switch player.mode {
        case .standard: return "收起时显示封面，展开后查看曲目信息和播放进度。"
        case .wave: return "音柱从左到右对应低音到高音。关闭实时频谱时显示播放动画。"
        case .lyrics: return "按歌曲编号向网易云查询歌词。长句在刘海右侧分段显示，展开查看整句。"
        }
    }
}
