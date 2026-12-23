import SwiftUI
import UniformTypeIdentifiers

struct Material: Identifiable {
    let id = UUID()
    let url: URL?
    let text: String?
    let isFile: Bool
    var result = false
    init(_ url: URL, result: Bool = false) {
        self.url = url; text = nil; self.result = result
        let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        isFile = url.isFileURL && v?.isRegularFile == true && v?.isSymbolicLink != true
    }
    init(text: String) { self.text = text; url = nil; isFile = false }
    var title: String {
        if let url { return url.isFileURL ? url.lastPathComponent : url.absoluteString }
        return String((text ?? "").prefix(60)).replacingOccurrences(of:"\n",with:" ")
    }
    var icon: String { result ? "doc.zipper" : text != nil ? "text.alignleft" : url?.isFileURL == true ? (isFile ? "doc" : "folder") : "link" }
    var eligible: Bool { !result && (isFile || text != nil) }
    var provider: NSItemProvider {
        if let url { return NSItemProvider(object:url as NSURL) }
        return NSItemProvider(object:(text ?? "") as NSString)
    }
}

final class Shelf: ObservableObject {
    @Published var items: [Material] = []
    @Published var note = ""
    static let types: [UTType] = [.fileURL, .url, .plainText]
    func add(_ m: Material) {
        if items.contains(where: { $0.url == m.url && $0.text == m.text }) { note = "已在暂存中"; return }
        if !m.result && items.filter({!$0.result}).count >= 40 { note = "最多暂存 40 份材料"; return }
        if let s=m.text, s.isEmpty || s.utf8.count > 1_048_576 { note = "仅接收 1 MB 内的非空文字"; return }
        if let u=m.url, !u.isFileURL && !["http","https"].contains(u.scheme?.lowercased()) { note = "仅支持网页链接"; return }
        note = ""; items.insert(m,at:0)
    }
    func receive(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers.prefix(40) {
            guard let type = Self.types.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) else { continue }
            accepted = true
            if type == .plainText {
                provider.loadObject(ofClass: NSString.self) { object, _ in
                    DispatchQueue.main.async {
                        if let value = object as? String { self.add(Material(text:value)) }
                        else { self.note = "无法读取文字" }
                    }
                }
            } else {
                provider.loadDataRepresentation(forTypeIdentifier:type.identifier) { data,_ in
                    DispatchQueue.main.async {
                        if let data, let url = URL(dataRepresentation:data,relativeTo:nil) { self.add(Material(url)) }
                        else { self.note = "无法读取地址，请从 Finder 拖入" }
                    }
                }
            }
        }
        return accepted
    }
}

struct Match: Identifiable {
    let id = UUID()
    var label: String
    var file: UUID?
}
struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
enum Pack {
    static func local(_ requirement:String, _ files:[Material]) -> [Match] {
        let labels = requirement.components(separatedBy:CharacterSet(charactersIn:"\n、，,;；。"))
            .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return labels.map { label in
            var keywords = [label.lowercased()]
            for family in [["运行日志","日志",".log"],["复现步骤","复现说明","重现步骤"],["原图","原始图片","原始截图"],["截图","截屏","screenshot"]] {
                if family.contains(where: { label.contains($0) }) { keywords += family }
            }
            let found = files.filter { file in keywords.contains { file.title.lowercased().contains($0) } }
            return Match(label:label,file:found.count == 1 ? found[0].id : nil)
        }
    }
    static func valid(_ rows:[Match], _ files:[Material]) -> Bool {
        !rows.isEmpty && rows.allSatisfy { row in
            !row.label.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && files.contains { $0.id == row.file && $0.eligible }
        }
    }
    static func make(_ rows:[Match], files:[Material], root:URL) throws -> URL {
        guard valid(rows, files) else { throw Failure("请先补齐所有要求") }
        let fm = FileManager.default
        let target = root.appendingPathComponent(UUID().uuidString)
        let stage = target.appendingPathComponent("材料")
        try fm.createDirectory(at:stage,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var done = false
        defer { try? fm.removeItem(at: done ? stage : target) }
        var total = 0, seen = Set<UUID>()
        for row in rows {
            guard let item = files.first(where:{$0.id == row.file}), seen.insert(item.id).inserted else { continue }
            let prefix = String(format:"%02d-",seen.count)
            if let url = item.url {
                let fd = open(url.path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
                guard fd >= 0 else { throw Failure("无法读取「\(item.title)」，请重新拖入") }
                let input = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
                defer { try? input.close() }
                var st = stat()
                guard fstat(fd,&st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { throw Failure("只打包普通文件") }
                let dst = stage.appendingPathComponent(prefix + url.lastPathComponent)
                guard fm.createFile(atPath:dst.path, contents:nil) else { throw Failure("无法创建文件副本") }
                let output = try FileHandle(forWritingTo:dst)
                defer { try? output.close() }
                while let data = try input.read(upToCount:1_048_576), !data.isEmpty {
                    total += data.count
                    guard total <= 512*1024*1024 else { throw Failure("单包不能超过 512 MiB") }
                    try output.write(contentsOf:data)
                }
                guard output.offsetInFile == st.st_size else { throw Failure("源文件大小已变，请重试") }
            } else if let text = item.text {
                total += text.utf8.count
                guard total <= 512*1024*1024 else { throw Failure("单包不能超过 512 MiB") }
                try Data(text.utf8).write(to:stage.appendingPathComponent(prefix+"文字.txt"))
            }
        }
        let result = target.appendingPathComponent("材料-"+String(target.lastPathComponent.prefix(6))+".zip")
        let p = Process()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/ditto")
        p.arguments = ["-c","-k","--norsrc","--noextattr",stage.path,result.path]
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure("压缩失败，请检查磁盘空间") }
        done = true
        return result
    }
}
