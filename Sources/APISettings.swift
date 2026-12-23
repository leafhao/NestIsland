import SwiftUI
import Security

enum APIProfile {
    static func normalize(_ value:String) -> URL? {
        let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard var u=URL(string:text), u.query == nil, u.fragment == nil else { return nil }
        if u.path.hasSuffix("/models") { u.deleteLastPathComponent() }
        if u.path.isEmpty || u.path == "/" { u.appendPathComponent("v1") }
        if !u.path.hasSuffix("/chat/completions") { u.appendPathComponent("chat/completions") }
        return Planner.endpoint(u.absoluteString)
    }
    // A saved token is scoped to the exact resolved URL. It is never put into defaults.
    static func attributes(_ url:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"local.nestisland.preview.chat",
         kSecAttrAccount as String:url]
    }
    static func token(_ url:String) -> String? {
        var q=attributes(url)
        q[kSecReturnData as String]=true
        var result:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&result)==errSecSuccess, let data=result as? Data else {return nil}
        return String(data:data,encoding:.utf8)
    }
    static func store(_ secret:String, at address:String) throws {
        var q=attributes(address)
        let data=Data(secret.utf8)
        let change=[kSecValueData as String:data]
        var status=SecItemUpdate(q as CFDictionary,change as CFDictionary)
        if status==errSecItemNotFound {
            q[kSecValueData as String]=data
            q[kSecAttrLabel as String]="NestIsland API"
            status=SecItemAdd(q as CFDictionary,nil)
        }
        if status != errSecSuccess { throw Failure("钥匙串写入失败（\(status)），取消勾选后可仅本次使用。") }
    }
    static func erase(_ url:String) throws {
        let status=SecItemDelete(attributes(url) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound { throw Failure("无法移除原密钥，请检查钥匙串权限。") }
    }
    static func restore(_ o:Organizer, defaults:UserDefaults = .standard) {
        guard let record=defaults.dictionary(forKey:"apiProfile"), let url=record["url"] as? String, Planner.endpoint(url) != nil else { return }
        o.address=url; o.model=record["model"] as? String ?? ""
        // Startup must not wait for a Keychain authorization dialog.
        o.key = ""
    }
    static func savedKey(at address:String, defaults:UserDefaults = .standard) -> Bool {
        guard !address.isEmpty, let record=defaults.dictionary(forKey:"apiProfile") else {return false}
        return record["url"] as? String == address && record["remember"] as? Bool == true
    }
    static func readKey(at address:String, completion:@escaping (String?)->Void) {
        DispatchQueue.global(qos:.userInitiated).async {
            let value=token(address)
            DispatchQueue.main.async {completion(value)}
        }
    }
    struct Keychain {
        var read: (String, @escaping (String?) -> Void) -> Void = APIProfile.readKey
        var write: (String, String) throws -> Void = APIProfile.store
        var remove: (String) throws -> Void = APIProfile.erase
    }
    static func save(_ o:Organizer, url:String, model:String, key:String, remember:Bool,
                     defaults:UserDefaults = .standard, keychain:Keychain = Keychain()) throws {
        let old=defaults.dictionary(forKey:"apiProfile")
        // An untouched replacement field means "keep" only on the same endpoint.
        let reuse=remember && key.isEmpty && savedKey(at:url,defaults:defaults)
        let persist=reuse || (remember && !key.isEmpty && !url.isEmpty)
        if persist && !reuse { try keychain.write(key,url) }
        if let prior=old?["url"] as? String, old?["remember"] as? Bool == true, !persist || prior != url {
            try keychain.remove(prior)
        }
        if url.isEmpty { defaults.removeObject(forKey:"apiProfile") }
        else { defaults.set(["url":url,"model":model,"remember":persist],forKey:"apiProfile") }
        o.address=url; o.model=model
        if !reuse { o.key=key }
    }
}

final class Draft:ObservableObject {
    private let defaults:UserDefaults
    private let keychain:APIProfile.Keychain
    private weak var owner:Organizer?

    init(defaults:UserDefaults = .standard, keychain:APIProfile.Keychain = .init()) {
        self.defaults=defaults
        self.keychain=keychain
    }

    @Published var address="" {
        didSet {
            if oldValue != address {
                resetCatalog()
                if APIProfile.normalize(oldValue) != url { key=""; model="" }
            }
        }
    }
    @Published var model="" { didSet { message="" } }
    @Published var key="" { didSet { if key != oldValue { resetCatalog() } } }
    @Published var models=[String]()
    @Published var search=""
    @Published var manual=false
    @Published var fetching=false
    var filtered:[String] {
        let term=search.trimmingCharacters(in:.whitespacesAndNewlines)
        return term.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(term) }
    }
    var canChoose:Bool { manual || models.contains(modelID) || (models.isEmpty && !modelID.isEmpty) }
    func choose(_ id:String) {
        guard models.contains(id) else { return }
        model=id; manual=false
    }
    func resetCatalog() {
        cancel()
        models=[]; search=""; manual=false; message=""; success=false
    }
    @Published var remember=false {
        didSet { if remember != oldValue && hasSavedKey && key.isEmpty {resetCatalog()} }
    }
    @Published var unlocking=false
    @Published var message=""
    @Published var success=false
    @Published var testing=false
    private var task:URLSessionDataTask?
    private var token=UUID()
    private let session=URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
    var url:URL? { APIProfile.normalize(address) }
    var modelID:String { model.trimmingCharacters(in:.whitespacesAndNewlines) }
    var valid:Bool { url != nil && canChoose && !modelID.isEmpty && !key.contains(where:{$0.isNewline}) }
    var hasSavedKey:Bool {
        guard let url else {return false}
        return APIProfile.savedKey(at:url.absoluteString,defaults:defaults)
    }
    var usesSavedKey:Bool { remember && key.isEmpty && hasSavedKey }
    var keyHint:String {
        if usesSavedKey { return "已保存。留空保留原密钥，输入新密钥可替换。" }
        if hasSavedKey && !remember { return "保存后将移除钥匙串中的密钥。新输入的密钥仅本次有效。" }
        return "未勾选时密钥仅本次有效。获取列表只请求模型名称，不发送材料。"
    }
    func load(_ o:Organizer) {
        resetCatalog()
        owner=o
        address=o.address
        remember=hasSavedKey
        key=remember ? "" : o.key
        model=o.model
    }

    // Resolve credentials only for an explicit request. Never copy a stored
    // secret into the editable field, even when already available in memory.
    private func withRequestKey(_ url:URL, perform:@escaping (Draft,String)->Void) {
        guard !testing, !fetching, !unlocking else {return}
        cancel(); success=false; message=""
        guard usesSavedKey else {perform(self,key);return}
        let saved=url.absoluteString
        guard let owner, owner.address==saved else {message="接口已改变，请重新打开设置。";return}
        if !owner.key.isEmpty {perform(self,owner.key);return}
        let id=token
        unlocking=true
        keychain.read(saved) { [weak self, weak owner] value in
            guard let self, self.token==id else {return}
            self.unlocking=false
            guard let owner, owner.address==saved, self.url?.absoluteString==saved, self.usesSavedKey,
                  let value, !value.isEmpty else {
                self.message="未读取到已保存的密钥，请重试或输入新密钥。"
                return
            }
            owner.key=value
            perform(self,value)
        }
    }
    func cancel() {
        token=UUID(); task?.cancel(); task=nil; testing=false; fetching=false; unlocking=false
    }
    func fetchModels() {
        guard let url else {return}
        withRequestKey(url) { draft,key in draft.startFetch(url,key:key) }
    }
    private func startFetch(_ url:URL,key:String) {
        search=""
        do {
            let request=try ModelCatalog.request(for:url,key:key)
            let id=token
            fetching=true
            task=session.dataTask(with:request) { [weak self] data,response,error in
                DispatchQueue.main.async {
                    guard let self,self.token==id else {return}
                    self.cancel()
                    do {
                        guard error==nil, let http=response as? HTTPURLResponse else {
                            throw Failure("连接失败，请检查地址与网络，或手动输入模型 ID。")
                        }
                        guard (200...299).contains(http.statusCode) else {
                            throw Failure(ModelCatalog.error(http.statusCode))
                        }
                        self.models=try ModelCatalog.parse(data ?? Data())
                        self.manual=false
                        if self.modelID.isEmpty && self.models.count == 1 { self.choose(self.models[0]) }
                        if !self.modelID.isEmpty && !self.models.contains(self.modelID) {
                            self.message="当前模型未出现在列表中，请重新选择，或切换到手动输入。"
                        }
                    } catch {
                        self.models=[]; self.manual=true
                        self.message=error.localizedDescription
                    }
                }
            }
            task?.resume()
        } catch { message=error.localizedDescription }
    }
    func save(_ o:Organizer, clear:Bool=false) {
        guard clear || valid, !testing, !fetching, !unlocking else {return}
        do {
            try APIProfile.save(o,url:clear ? "" : url!.absoluteString,model:clear ? "" : modelID,key:clear ? "" : key,remember:remember,defaults:defaults,keychain:keychain)
            if clear { load(o) }
            success=true; message=clear ? "配置已清除" : "设置已保存"
        } catch { success=false; message=error.localizedDescription }
    }
    func test() {
        guard let url, valid else {return}
        withRequestKey(url) { draft,key in draft.startTest(url,key:key) }
    }
    private func startTest(_ url:URL,key:String) {
        do {
            var r=try Planner.request(url,model:modelID,key:key,payload:"")
            r.timeoutInterval=18
            r.httpBody=try JSONSerialization.data(withJSONObject:["model":modelID,"stream":false,"messages":[["role":"user","content":"Reply with OK."]]])
            let id=token
            testing=true
            task=session.dataTask(with:r) { [weak self] data,response,error in
                DispatchQueue.main.async {
                    guard let self,self.token==id else {return}
                    self.cancel()
                    guard error==nil,let status=(response as? HTTPURLResponse)?.statusCode else {
                        self.message="连接失败，请检查地址与网络"; return
                    }
                    guard (200...299).contains(status) else { self.message="HTTP \(status) · 请检查地址、模型及密钥"; return }
                    guard let data,let obj=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
                          let choices=obj["choices"] as? [[String:Any]],let msg=choices.first?["message"] as? [String:Any],
                          let text=msg["content"] as? String,!text.isEmpty else { self.message="服务可达，但响应不含 Chat Completions 文本";return }
                    self.success=true;self.message="连接成功 · 模型已返回文本"
                }
            }
            task?.resume()
        } catch { message=error.localizedDescription }
    }
}

struct APISettings:View {
    @ObservedObject var d:Draft
    @ObservedObject var o:Organizer
    let close:()->Void
    static let size=CGSize(width:580,height:590)

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:10) {
                Image(systemName:"slider.horizontal.3").font(.title2).foregroundStyle(Color.accentColor)
                Text("AI 与 API").font(.title2.bold())
                Spacer()
                Text("备齐材料 → 用 AI 清点").font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment:.leading,spacing:8) {
                Text("接口地址 · Chat Completions").fontWeight(.medium)
                TextField(text:$d.address,prompt:Text(verbatim:"https://example.com/v1 或完整的 /chat/completions 地址")) {Text("接口地址")}
                Text(d.url?.absoluteString ?? "请使用 HTTPS，本机 localhost 或 127.0.0.1 也可以使用 HTTP。")
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(d.address.isEmpty || d.url != nil ? Color.secondary : Color.orange).font(.caption)
                HStack {
                    Text("API Key").fontWeight(.medium)
                    Spacer()
                    Toggle("将密钥保存在本机钥匙串",isOn:$d.remember).font(.callout)
                }.padding(.top,4)
                HStack {
                    SecureField(d.usesSavedKey ? "已保存到钥匙串" : "无需鉴权时留空",text:$d.key)
                    if d.fetching {
                        ProgressView().controlSize(.small)
                        Button("取消获取") { d.cancel() }
                    } else {
                        Button(d.models.isEmpty ? "获取模型" : "刷新模型") { d.fetchModels() }
                            .disabled(d.url == nil)
                            .help(d.url.flatMap { ModelCatalog.endpoint(for:$0)?.absoluteString } ?? "请先填写接口地址")
                    }
                }
                Text(d.keyHint)
                    .font(.caption).foregroundStyle(.secondary)
            }.textFieldStyle(.roundedBorder).disabled(d.testing)
            Divider()
            HStack {
                Text("模型").fontWeight(.medium)
                if !d.models.isEmpty { Text("\(d.models.count) 个").foregroundStyle(.secondary).font(.callout) }
                Spacer()
                Toggle("手动输入 ID",isOn:$d.manual).font(.callout)
            }.disabled(d.testing || d.fetching)
            modelArea.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .disabled(d.testing || d.fetching)
            if d.testing {
                HStack { ProgressView().controlSize(.small); Text("等待模型响应…") }.frame(height:24)
            } else if !d.message.isEmpty {
                Text(d.message).foregroundStyle(d.success ? Color.green : Color.orange).lineLimit(2).frame(height:28)
            } else {
                Text("列表中的模型可能不支持对话。测试连接会发送 “Reply with OK.”，可能计费。")
                    .font(.caption).foregroundStyle(.secondary).frame(height:24)
            }
            Divider()
            HStack {
                Button("清除配置",role:.destructive) { d.save(o,clear:true) }.disabled(d.fetching || d.testing || o.working || o.address.isEmpty)
                Spacer()
                if d.testing { Button("取消测试") { d.cancel() } }
                else { Button("测试连接") { d.test() }.disabled(!d.valid || d.fetching) }
                Button("取消") { close() }.keyboardShortcut(.cancelAction)
                Button("保存") { d.save(o); if d.success { close() } }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!d.valid || d.testing || d.fetching || o.working)
            }
        }.disabled(d.unlocking)
        .overlay {
            if d.unlocking {
                VStack(spacing:10) {
                    ProgressView().controlSize(.small)
                    Text("等待钥匙串授权…")
                    Button("取消") { d.cancel() }
                }.padding(20).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
            }
        }
        .padding(24).frame(width:Self.size.width,height:Self.size.height).background(Color(nsColor:.windowBackgroundColor))
    }
    @ViewBuilder var modelArea:some View {
        if d.manual {
            TextField("输入完整的模型 ID",text:$d.model).textFieldStyle(.roundedBorder)
        } else if d.models.isEmpty {
            VStack(spacing:10) {
                Image(systemName:d.modelID.isEmpty ? "rectangle.stack" : "checkmark.circle").font(.title2)
                if !d.modelID.isEmpty { Text(verbatim:d.modelID).lineLimit(1).truncationMode(.middle).fontWeight(.medium) }
                Text(d.fetching ? "正在获取模型…" : d.modelID.isEmpty ? "填写地址和密钥后，点「获取模型」选择。" : "当前模型 · 点「获取模型」可重新选择")
                    .foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(.quaternary,in:RoundedRectangle(cornerRadius:10))
        } else {
            VStack(alignment:.leading,spacing:6) {
                HStack {
                    TextField("搜索模型",text:$d.search).textFieldStyle(.roundedBorder)
                    if !d.search.isEmpty { Button("清除") { d.search="" } }
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:2) {
                            if d.filtered.isEmpty { Text("没有匹配的模型").padding(10).foregroundStyle(.secondary) }
                            ForEach(d.filtered,id:\.self) { name in
                                let selected=d.modelID==name
                                Button { d.choose(name) } label:{
                                    HStack {
                                        Image(systemName:selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                        Text(verbatim:name).lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                    }.padding(.horizontal,9).frame(height:28)
                                    .background(selected ? Color.accentColor.opacity(0.14) : .clear,in:RoundedRectangle(cornerRadius:6))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain).help(name).id(name)
                            }
                        }.padding(4)
                    }.background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:8))
                    .onAppear { if d.models.contains(d.modelID) {proxy.scrollTo(d.modelID,anchor:.center)} }
                    .onChange(of:d.search) { _,_ in if let first=d.filtered.first {proxy.scrollTo(first,anchor:.top)} }
                }
                Text(d.modelID.isEmpty || !d.canChoose ? "请选择一个模型" : "已选　"+d.modelID)
                    .font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
        }
    }
}
