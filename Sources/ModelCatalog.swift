import Foundation

enum ModelCatalog {
    static func endpoint(for chat:URL) -> URL? {
        guard Planner.endpoint(chat.absoluteString) != nil else { return nil }
        return chat.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("models")
    }
    static func request(for chat:URL, key:String) throws -> URLRequest {
        guard let url = endpoint(for:chat), !key.contains(where:{$0.isNewline}) else {
            throw Failure("请检查接口地址和密钥。")
        }
        var r=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:15)
        r.httpMethod="GET"
        r.setValue("application/json",forHTTPHeaderField:"Accept")
        if !key.isEmpty { r.setValue("Bearer "+key,forHTTPHeaderField:"Authorization") }
        return r
    }
    static func parse(_ data:Data) throws -> [String] {
        guard data.count < 8_000_000, let json=try? JSONSerialization.jsonObject(with:data) else {
            throw Failure("无法读取模型列表，请手动输入模型 ID。")
        }
        let envelope=json as? [String:Any]
        guard let items=(envelope?["data"] ?? envelope?["models"] ?? json) as? [Any] else {
            throw Failure("服务未返回模型列表，请手动输入模型 ID。")
        }
        var names=Set<String>()
        for row in items {
            let fields=row as? [String:Any]
            guard let name=(fields?["id"] ?? fields?["name"] ?? row) as? String else { continue }
            let clean=name.trimmingCharacters(in:.whitespacesAndNewlines)
            if !clean.isEmpty && clean.count <= 512 && clean.rangeOfCharacter(from:.controlCharacters)==nil {
                names.insert(clean)
            }
        }
        guard !names.isEmpty else { throw Failure("未找到可选模型，请检查权限或手动输入 ID。") }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    static func error(_ status:Int) -> String {
        switch status {
        case 401,403: return "无法获取列表（\(status)），请检查密钥和列出模型的权限。"
        case 404,405: return "服务不支持列出模型（\(status)），请检查地址或手动输入 ID。"
        case 429: return "请求过于频繁，请稍后重试。"
        case 300..<400: return "未跟随重定向，请填写服务的最终地址。"
        default: return "获取模型失败（HTTP \(status)），可手动输入 ID。"
        }
    }
}
