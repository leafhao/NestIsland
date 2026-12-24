import SwiftUI
import ServiceManagement

protocol LoginItemService {
    var status:SMAppService.Status {get}
    func register() throws
    func unregister() throws
}

extension SMAppService:LoginItemService {}

final class LoginItem:ObservableObject {
    private let service:LoginItemService
    @Published private(set) var status:SMAppService.Status
    @Published var failure:String?
    var enabled:Bool {status == .enabled}

    init(service:LoginItemService = SMAppService.mainApp) {
        self.service=service
        status=service.status
    }

    // System Settings can change the item while our settings window is open.
    func refresh() {
        let current=service.status
        if current != status {status=current}
    }

    func setEnabled(_ requested:Bool) {
        failure=nil
        refresh()
        guard requested != enabled, status != .requiresApproval else {return}
        do {
            if requested {try service.register()} else {try service.unregister()}
        } catch {
            refresh()
            guard enabled != requested, status != .requiresApproval else {return}
            failure=error.localizedDescription
            return
        }
        refresh()
        if enabled != requested && status != .requiresApproval {
            failure="系统未确认更改，请在「系统设置」的登录项中检查 NestIsland。"
        }
    }
}

struct LoginItemSwitch:View {
    @ObservedObject var item:LoginItem

    var body:some View {
        HStack(spacing:10) {
            if item.status == .requiresApproval {
                Button("前往登录项") { SMAppService.openSystemSettingsLoginItems() }
                    .controlSize(.small).help("请在系统设置中允许 NestIsland 登录时启动。")
            }
            Toggle("登录时自动启动",isOn:Binding(get:{item.enabled},set:item.setEnabled))
                .toggleStyle(.switch)
                .disabled(item.status == .requiresApproval)
                .help("登录 Mac 后在菜单栏启动 NestIsland，不打开设置窗口。")
        }
        .onAppear {item.refresh()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            item.refresh()
        }
        .alert("无法更改登录项",isPresented:Binding(get:{item.failure != nil},set:{if !$0 {item.failure=nil}})) {
            Button("前往登录项") { SMAppService.openSystemSettingsLoginItems() }
            Button("好",role:.cancel) {}
        } message: {
            Text(item.failure ?? "")
        }
    }
}
