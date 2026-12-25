import SwiftUI
import Darwin

enum MemoryPressure:Int32 {
    case normal=1, warning=2, critical=4
    var label:String {
        switch self {case .normal:return "正常";case .warning:return "偏高";case .critical:return "紧张"}
    }
    var color:Color {
        switch self {case .normal:return mint;case .warning:return .yellow;case .critical:return .red}
    }
    static func read() -> Self? {
        var value:Int32=0, size=MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level",&value,&size,nil,0)==0 else {return nil}
        return Self(rawValue:value)
    }
}

enum ResourceKind {case cpu,memory}

struct ResourceSample {
    let start:UInt64
    private static let nanosPerTick:Double = {
        var info=mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer)/Double(info.denom)
    }()
    let cpu:Double
    let footprint:UInt64
    let parent:pid_t
    static func snapshot() -> [pid_t:Self] {
        let n=proc_listallpids(nil,0)
        guard n>0 else {return [:]}
        var pids=[pid_t](repeating:0,count:Int(n)+128)
        let count=pids.withUnsafeMutableBytes {proc_listallpids($0.baseAddress,Int32($0.count))}
        var result=[pid_t:Self]()
        for pid in pids.prefix(max(0,Int(count))) where pid>1 {
            var usage=rusage_info_v2()
            let status=withUnsafeMutablePointer(to:&usage) {
                $0.withMemoryRebound(to:rusage_info_t?.self,capacity:1) {proc_pid_rusage(pid,RUSAGE_INFO_V2,$0)}
            }
            guard status==0 else {continue}
            var info=proc_bsdshortinfo()
            let size=Int32(MemoryLayout.size(ofValue:info))
            let ok=proc_pidinfo(pid,PROC_PIDT_SHORTBSDINFO,0,&info,size)==size
            result[pid]=Self(start:usage.ri_proc_start_abstime,cpu:Double(usage.ri_user_time+usage.ri_system_time)*nanosPerTick,
                             footprint:usage.ri_phys_footprint,parent:ok ? pid_t(info.pbsi_ppid) : 0)
        }
        return result
    }
    static func name(_ pid:pid_t) -> String {
        var buffer=[CChar](repeating:0,count:256)
        guard proc_name(pid,&buffer,UInt32(buffer.count))>0 else {return "PID \(pid)"}
        return String(cString:buffer)
    }
}

struct ResourceRow:Identifiable {
    let id:pid_t
    let name:String
    let value:Double
    func label(_ kind:ResourceKind) -> String {
        if kind == .cpu {return String(format:"%.1f%%",value)}
        if value>=1024 {return String(format:"%.2f GiB",value/1024)}
        return String(format:"%.0f MiB",value)
    }
    // Group helper processes with their nearest running app. Keep standalone
    // processes separate. CPU uses the same whole-machine scale as the chart.
    static func top(_ kind:ResourceKind,apps:[pid_t:String],now:[pid_t:ResourceSample],
                    before:[pid_t:ResourceSample],seconds:Double,cores:Int) -> [Self] {
        var totals=[pid_t:Double]()
        for (pid,sample) in now {
            let value:Double
            if kind == .cpu {
                guard let old=before[pid],old.start==sample.start,sample.cpu>old.cpu,seconds>0 else {continue}
                value=100*Double(sample.cpu-old.cpu)/1e9/seconds/Double(max(1,cores))
            } else {value=Double(sample.footprint)/1048576}
            var root=pid
            for _ in 0..<12 {
                if apps[root] != nil {break}
                guard let parent=now[root]?.parent,parent>1,parent != root else {break}
                root=parent
            }
            totals[apps[root]==nil ? pid : root,default:0]+=value
        }
        return totals.sorted{$0.value>$1.value}.prefix(3).map {pid,value in
            Self(id:pid,name:apps[pid] ?? ResourceSample.name(pid),value:value)
        }
    }
}

struct RankingStrip:View {
    let kind:ResourceKind
    let preview:Bool
    private typealias Rows=SwiftUI.State<[ResourceRow]?>
    @Rows private var rows:[ResourceRow]?
    var body:some View {
        HStack(spacing:8) {
            if let rows,!rows.isEmpty {
                ForEach(rows) { row in
                    VStack(alignment:.leading,spacing:3) {
                        Text(verbatim:row.name).lineLimit(1).truncationMode(.middle).help(row.name)
                        Text(row.label(kind)).monospacedDigit().foregroundStyle(kind == .cpu ? mint : lilac)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,10).frame(height:44)
                        .background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:11))
                }
            } else {
                Text(rows==nil ? "正在采样…" : "暂无可用的进程数据").foregroundStyle(.secondary)
            }
        }.frame(height:44).font(.system(size:11,weight:.medium))
            .accessibilityLabel(kind == .cpu ? "CPU 占用前三" : "内存占用前三")
            .task(id:kind) {await sample()}
    }
    @MainActor private func sample() async {
        rows=nil
        if preview {
            rows=["Safari","Xcode","终端"].enumerated().map {i,name in
                ResourceRow(id:Int32(i),name:name,value:kind == .cpu ? [12.3,8.2,4.1][i] : [2250,1841,557][i])
            }
            return
        }
        var before=[pid_t:ResourceSample](), last=0.0
        while !Task.isCancelled {
            let time=ProcessInfo.processInfo.systemUptime
            let current=await Task.detached(priority:.utility) { ResourceSample.snapshot() }.value
            guard !Task.isCancelled else {return}
            if kind == .memory || last>0 {
                var apps=[pid_t:String]()
                for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
                    apps[app.processIdentifier]=app.localizedName
                }
                rows=ResourceRow.top(kind,apps:apps,now:current,before:before,seconds:time-last,cores:ProcessInfo.processInfo.activeProcessorCount)
            }
            let first=last==0 && kind == .cpu
            if kind == .cpu {before=current}
            last=time
            do {try await Task.sleep(for:.milliseconds(first ? 460 : 2000))} catch {return}
        }
    }
}
