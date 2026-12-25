import SwiftUI
import Darwin

struct Counters {
    private static let host = mach_host_self()
    var user, system, idle, nice: UInt32
    static func read() -> Self? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        return Self(user: t.0, system: t.1, idle: t.2, nice: t.3)
    }
    func since(_ last: Self) -> Double? {
        let busy = Double(user &- last.user) + Double(system &- last.system) + Double(nice &- last.nice)
        let total = busy + Double(idle &- last.idle)
        return total > 0 ? busy / total : nil
    }
    static func memory() -> Double? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / 4)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let app = max(0, Int(vm.internal_page_count) - Int(vm.purgeable_count))
        return Double(app + Int(vm.wire_count) + Int(vm.compressor_page_count)) * Double(vm_kernel_page_size) / 1073741824
    }
}
final class Monitor: ObservableObject {
    @Published var history: [Double] = []
    @Published var used: Double?
    @Published var pressure:MemoryPressure?
    @Published var percentage = !UserDefaults.standard.bool(forKey:"hideCPUPercent")
    @Published var runner = !UserDefaults.standard.bool(forKey: "still")
    @Published var style = RunnerStyle(rawValue:UserDefaults.standard.string(forKey:"runnerStyle") ?? "") ?? .cat
    var total: Double { Double(ProcessInfo.processInfo.physicalMemory) / 1073741824 }
    var cpu: String { history.last.map { String(format: "%.0f%%", $0 * 100) } ?? "—" }
    var speed: Float {
        let a = history.suffix(3)
        let mean = a.reduce(0,+) / Double(max(1,a.count))
        return mean < 0.10 ? 0.45 : mean < 0.35 ? 0.95 : mean < 0.65 ? 1.55 : 2.3
    }
    private var last: Counters?
    private var timer: Timer?
    func tick() {
        if let c = Counters.read() {
            if let last, let n = c.since(last) { history = Array((history + [n]).suffix(30)) }
            last = c
        }
        used = Counters.memory()
        let level=MemoryPressure.read()
        if pressure != level {pressure=level}
    }
    func start() {
        guard timer == nil else { return }
        tick()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { [weak self, weak t] in
            guard let self, let t, self.timer === t else {return}
            self.tick()
        }
    }
    func stop() { timer?.invalidate(); timer = nil; last = nil; history = [] }
}

let mint = Color(red: 0.49, green: 0.95, blue: 0.80)
let lilac = Color(red: 0.75, green: 0.68, blue: 1)

