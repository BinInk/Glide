import AppKit
import Security
import SwiftUI

enum AIWire: String, Codable, CaseIterable {
    case chat = "OpenAI Chat Completions", responses = "OpenAI Responses", messages = "Anthropic Messages"
    var base: String { self == .messages ? "https://api.anthropic.com/v1" : "https://api.openai.com/v1" }
    var route: String {
        switch self {
        case .chat: return "chat/completions"
        case .responses: return "responses"
        case .messages: return "messages"
        }
    }
    var client: String? { self == .responses ? "Codex" : self == .messages ? "Claude Code" : nil }
}

struct AIModelOption: Codable, Equatable, Identifiable {
    var id: UUID
    var model: String
    var alias: String
    var wire: AIWire
    var label: String { alias.isEmpty ? model : alias }
}

struct AIChannel: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = ""
    var wire: AIWire = .chat
    var base = AIWire.chat.base
    var model = ""
    var bearerForMessages = false
    var hasKey = false
    // Legacy libraries have just model and wire; their original UUID is a stable first model ID.
    var modelOptions: [AIModelOption]?
    var selectedModelID: UUID?
    var options: [AIModelOption] {
        modelOptions ?? [AIModelOption(id: id, model: model, alias: "", wire: wire)]
    }
    var selectedOption: AIModelOption? { options.first { $0.id == (selectedModelID ?? id) } }
    mutating func apply(_ option: AIModelOption) {
        selectedModelID = option.id
        model = option.model
        wire = option.wire
    }
    // Older installations stored credentials under the channel UUID.
    var keyID: UUID?
    var keyAccount: UUID { keyID ?? id }

    func baseURL() throws -> URL {
        guard var parts = URLComponents(string: base), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)),
              parts.port.map({ (1...65535).contains($0) }) ?? true, parts.url != nil else { throw AIError("请输入 HTTPS API 地址。本机服务也支持 HTTP。") }
        var path = parts.percentEncodedPath
        while path.last == "/" { path.removeLast() }
        if let endpoint = AIWire.allCases.first(where: { path.hasSuffix("/" + $0.route) }) {
            guard endpoint == wire else { throw AIError("这个地址属于 " + endpoint.rawValue + "。请修改协议或地址。") }
            path.removeLast(endpoint.route.count + 1)
        }
        if path.isEmpty, ["api.anthropic.com", "api.openai.com"].contains(host.lowercased()) { path = "/v1" }
        parts.percentEncodedPath = path
        guard let url = parts.url else { throw AIError("请输入有效的 API 地址。") }
        return url
    }

    func request(text: String, key: String?) throws -> URLRequest {
        let endpoint = try baseURL().appendingPathComponent(wire.route)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key {
            if wire == .messages && !bearerForMessages {
                request.setValue(key, forHTTPHeaderField: "x-api-key")
            } else { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        }
        var body: [String: Any] = ["model": model]
        if wire == .responses { body["input"] = text; body["store"] = false }
        else { body["messages"] = [["role": "user", "content": text]] }
        if wire == .messages {
            body["max_tokens"] = 4096
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    func readReply(_ data: Data?, response: URLResponse?, error: Error?) throws -> String {
        if let error { throw AIError(AIConnectionDiagnostic.transport(error)) }
        guard let http = response as? HTTPURLResponse else { throw AIError("没有收到 HTTP 响应。") }
        guard (200..<300).contains(http.statusCode) else { throw AIError(AIConnectionDiagnostic.http(http,body:data)) }
        return try self.response(data ?? Data())
    }

    func response(_ data: Data) throws -> String {
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw AIError("响应格式错误 · 未收到 JSON 对象，请检查基础地址是否指向 API。") }
        func texts(_ content: Any?, type: String) -> String {
            (content as? [[String: Any]] ?? []).filter { $0["type"] as? String == type }
                .compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        let reply: String
        switch wire {
        case .chat:
            let message = (body["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]
            reply = message?["content"] as? String ?? texts(message?["content"], type: "text")
        case .messages: reply = texts(body["content"], type: "text")
        case .responses:
            reply = (body["output"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "message" }
                .map { texts($0["content"], type: "output_text") }.joined(separator: "\n")
        }
        guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIError("渠道已响应，但没有可显示的文本。请核对协议和模型 ID。") }
        return reply
    }

    func launchCommand(keyService: String) throws -> String? {
        guard let client = wire.client else { return nil }
        let url = try baseURL()
        var script = ["set +x"]
        if hasKey {
            script.append("channel_key=$(/usr/bin/security find-generic-password -s " + shellQuoted(keyService) + " -a " + shellQuoted(keyAccount.uuidString) + " -w) || { print -u2 -- '无法取得此会话的渠道密钥，请回到工具箱检查渠道并重新启动。'; exit 1; }")
        }
        if client == "Claude Code" {
            guard hasKey else { throw AIError("通过 Claude Code 启动该渠道需要配置凭据。") }
            guard url.lastPathComponent == "v1" else { throw AIError("Claude Code 会自行追加 /v1/messages，请使用以 /v1 结尾的基础地址。") }
            let root = url.deletingLastPathComponent().absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            script.append("unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY")
            script.append("export ANTHROPIC_BASE_URL=" + shellQuoted(root))
            script.append("export " + (bearerForMessages ? "ANTHROPIC_AUTH_TOKEN" : "ANTHROPIC_API_KEY") + "=\"$channel_key\"")
            script.append("exec claude --model " + shellQuoted(model))
        } else {
            var settings = ["model_provider=\"mackit_channel\"", "model_providers.mackit_channel.name=\"Glide\"",
                            "model_providers.mackit_channel.wire_api=\"responses\""]
            let escapedURL = String(decoding: try JSONEncoder().encode(url.absoluteString), as: UTF8.self)
                .replacingOccurrences(of: "\\/", with: "/")
            settings.append("model_providers.mackit_channel.base_url=" + escapedURL)
            if hasKey {
                script.append("export MACKIT_PROVIDER_KEY=\"$channel_key\"")
                settings.append("model_providers.mackit_channel.env_key=\"MACKIT_PROVIDER_KEY\"")
            }
            script.append("exec codex " + settings.map { "-c " + shellQuoted($0) }.joined(separator: " ") + " -m " + shellQuoted(model))
        }
        return "/bin/zsh -f -c " + shellQuoted(script.joined(separator: "\n"))
    }
}

private func shellQuoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

enum AIChannelLauncher {
    static func makeScript(profile: AIChannel, project: URL, keyService: String,
                           temporaryDirectory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let fm = FileManager.default
        var directory: ObjCBool = false
        guard project.isFileURL, fm.fileExists(atPath: project.path, isDirectory: &directory), directory.boolValue else {
            throw AIError("项目文件夹不存在，请重新选择。")
        }
        guard let client = profile.wire.client, let command = try profile.launchCommand(keyService: keyService) else {
            throw AIError("此协议支持应用内测试。Codex 使用 Responses，Claude Code 使用 Messages。")
        }
        let binary = client == "Codex" ? "codex" : "claude"
        let folder = temporaryDirectory.appendingPathComponent("MacKit-Session-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let script = folder.appendingPathComponent("Glide-" + binary + ".command")
        let lines = [
            "#!/bin/zsh -f",
            "/bin/rm -f -- " + shellQuoted(script.path),
            "/bin/rmdir -- " + shellQuoted(folder.path),
            "cd -- " + shellQuoted(project.path) + " || { print -u2 -- '打开项目目录失败。'; exit 1; }",
            "command -v " + binary + " >/dev/null || { print -u2 -- '终端找不到 " + binary + "，请先安装客户端并将其加入 PATH。'; exit 127; }",
            "exec " + command,
            ""
        ]
        do {
            try Data(lines.joined(separator: "\n").utf8).write(to: script, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            return script
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }
}

struct AIError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

protocol AISecretStore {
    var service: String { get }
    func get(_ id: UUID) throws -> String
    func set(_ value: String, for id: UUID) throws
    func remove(_ id: UUID) throws
}

struct AIKeychain: AISecretStore {
    let service = "local.mackit.workbench.AIChannels"
    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: id.uuidString]
    }
    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw AIError("钥匙串：" + ((SecCopyErrorMessageString(status, nil) as String?) ?? String(status))) }
    }
    func get(_ id: UUID) throws -> String {
        var item = query(id)
        item[kSecReturnData as String] = true
        var result: CFTypeRef?
        try check(SecItemCopyMatching(item as CFDictionary, &result))
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else { throw AIError("无法读取渠道密钥。") }
        return value
    }
    func set(_ value: String, for id: UUID) throws {
        var item = query(id)
        let update = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(item as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            item.merge(update) { _, new in new }
            item[kSecAttrLabel as String] = "Glide · AI 渠道"
            try check(SecItemAdd(item as CFDictionary, nil))
        } else { try check(status) }
    }
    func remove(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}

private final class AIEndpointSession: NSObject, URLSessionTaskDelegate {
    // Keep credentials on the endpoint the user explicitly chose.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

final class AIChannelsModel: ObservableObject {
    private struct Library: Codable { var channels: [AIChannel]; var current: UUID? }
    private let libraryKey = "AIChannelLibrary.v1"
    private let prefs: UserDefaults
    let proxy = AIProxyModel()
    let clientProfiles = CLIProfileManager()
    let projectResources = AIResourceManager()
    private let vault: AISecretStore
    private let session: URLSession
    private var task: URLSessionDataTask?
    private var requestID: UUID?
    @Published private(set) var channels: [AIChannel] = []
    @Published private(set) var current: UUID?
    let board: NSPasteboard
    @Published var section: AISection = .providers
    @Published var modelFilter = ""
    @Published var chosenPreset: AIProviderPreset = .custom
    @Published var extraModelIDs = [String]()
    @Published private(set) var favorites: Set<UUID> = []
    @Published private(set) var checks: [UUID:AIProbeReceipt] = [:]
    @Published private(set) var lastFailures = [UUID:AIProbeReceipt]()
    @Published var healthConfirmation: AIChannel?
    @Published private(set) var healthProgress = ""
    private var healthQueue = [AIModelLink]()
    private var healthTotal = 0
    @Published var routeEditor = false
    @Published var promptEditor = false
    @Published var writingOverride: UUID?
    @Published var writingFocusRequest = UUID()
    @Published var writingAction: AIWritingAction?
    @Published var routing: AIWritingRoutes {
        didSet { prefs.set(try? JSONEncoder().encode(routing), forKey:"Glide.AI.WritingRoutes") }
    }
    let privacy = AIContentGuard()
    let comparison = AIComparison()
    let knowledge = AIKnowledgeLibrary()
    let templates: AIPromptLibrary
    @Published private(set) var draftCheck: AIProbeReceipt?
    @Published private(set) var checking: UUID?
    private var probeID: UUID?
    private var probeTask: URLSessionDataTask?
    @Published var draft = AIChannel() {
        didSet {
            if oldValue.base != draft.base || oldValue.wire != draft.wire {
                extraModelIDs = []
                if !newKey.isEmpty, (try? oldValue.baseURL()) != (try? draft.baseURL()) || oldValue.base != draft.base {
                    newKey = ""
                    formError = "地址已更改，请重新填写密钥。"
                }
            }
            if oldValue != draft { invalidateDraftCheck() }
        }
    }
    @Published var draftAlias = ""
    @Published var editingModelOnly = false
    @Published var newKey = "" { didSet { if oldValue != newKey { invalidateDraftCheck() } } }
    @Published var removeKey = false { didSet { if oldValue != removeKey { invalidateDraftCheck() } } }
    @Published var editing = false
    @Published var pendingModelDeletion: AIChannel?
    @Published var diagnostic = ""
    @Published var pendingDeletion: AIChannel?
    @Published var formError = ""
    struct ProjectBinding: Codable {
        let folder: ShelfEntry
        let channel: UUID
        let option: UUID
        let budgetNote: String
    }
    @Published private(set) var projects: [ProjectBinding] = []
    let usage: AIUsageModel
    @Published var prompt = "" {
        didSet {
            if prompt != oldValue {
                privacy.reset()
                if !result.isEmpty { resultOutdated = true }
            }
        }
    }
    @Published private(set) var resultOutdated = false
    var hasWritingInput: Bool {
        let trimmed = prompt.trimmingCharacters(in:.whitespacesAndNewlines)
        return !trimmed.isEmpty && !AIWritingAction.allCases.contains {
            trimmed == $0.prompt("").trimmingCharacters(in:.whitespacesAndNewlines)
        }
    }
    @Published private(set) var working = false
    @Published var result = "" {
        didSet { resultOutdated = false; if result.isEmpty { resultSource = "" } }
    }
    @Published private(set) var resultSource = ""
    @Published var status = ""
    var active: AIChannel? { channels.first { $0.id == current } }
    init(preferences: UserDefaults = .standard, vault: AISecretStore = AIKeychain(), session: URLSession? = nil, board: NSPasteboard = .general) {
        self.board = board
        self.prefs = preferences
        self.usage = AIUsageModel(preferences:preferences)
        self.routing = preferences.data(forKey:"Glide.AI.WritingRoutes").flatMap {
            try? JSONDecoder().decode(AIWritingRoutes.self,from:$0)
        } ?? AIWritingRoutes()
        self.templates = AIPromptLibrary(preferences:preferences)
        self.vault = vault
        projects = prefs.data(forKey:"AIProjectBindings").flatMap { try? JSONDecoder().decode([ProjectBinding].self,from:$0) } ?? []
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        self.session = session ?? URLSession(configuration: config, delegate: AIEndpointSession(), delegateQueue: nil)
        if let data = prefs.data(forKey: libraryKey), let library = try? JSONDecoder().decode(Library.self, from: data) {
            channels = library.channels
            current = library.channels.contains(where: { $0.id == library.current }) ? library.current : library.channels.first?.id
        }
        favorites = Set((prefs.stringArray(forKey: "Glide.AI.Favorites") ?? []).compactMap(UUID.init(uuidString:)))
    }
    deinit { task?.cancel(); probeTask?.cancel() }
    func toggleFavorite(_ id: UUID) {
        guard links.contains(where: { $0.id == id }) else { return }
        if !favorites.insert(id).inserted { favorites.remove(id) }
        persist()
    }

    private func persist() {
        let existing = Set(links.map(\.id))
        if !favorites.isSubset(of:existing) { favorites.formIntersection(existing) }
        prefs.set(favorites.map(\.uuidString),forKey:"Glide.AI.Favorites")
        if let data = try? JSONEncoder().encode(Library(channels: channels, current: current)) { prefs.set(data, forKey: libraryKey) }
    }
    func select(_ id: UUID) {
        guard channels.contains(where: { $0.id == id }) else { return }
        // Keep the last completed reply with its original attribution while switching.
        cancel()
        diagnostic = ""
        status = ""
        current = id
        privacy.reset(); writingOverride = nil
        clientProfiles.cancel()
        persist()
    }
    func selectModel(_ id: UUID) {
        guard let idx = channels.firstIndex(where: { $0.id == current }),
              let option = channels[idx].options.first(where: { $0.id == id }) else { return }
        channels[idx].apply(option)
        select(channels[idx].id)
    }
    func addModel() {
        guard let profile = active else { return }
        edit(profile)
        editingModelOnly = true
        draft.selectedModelID = UUID()
        draft.model = ""
        draftAlias = ""
    }
    func removeModel(_ modelID: UUID, from providerID: UUID) {
        guard let idx = channels.firstIndex(where: { $0.id == providerID }),
              channels[idx].options.count > 1,
              channels[idx].options.contains(where: { $0.id == modelID }) else { return }
        let remaining = channels[idx].options.filter { $0.id != modelID }
        cancelForChange(ids:[modelID])
        stopProbe(); clientProfiles.cancel(); checks.removeValue(forKey:modelID)
        proxy.invalidate(providerID)
        channels[idx].modelOptions = remaining
        if (channels[idx].selectedModelID ?? channels[idx].id) == modelID {
            channels[idx].apply(remaining[0])
            if current == providerID { cancel(); result = ""; diagnostic = ""; status = "" }
        }
        persist()
    }
    func edit(_ profile: AIChannel?) {
        stopProbe()
        chosenPreset = .custom
        extraModelIDs = []
        draftCheck = nil
        draft = profile ?? AIChannel()
        if profile == nil { draft.base = "" }
        editingModelOnly = false
        draftAlias = profile?.selectedOption?.alias ?? ""
        newKey = ""
        removeKey = false
        formError = ""
        editing = true
    }
    func startProxy() {
        guard let primary = active else { return }
        do {
            func endpoint(_ channel: AIChannel) throws -> AIProxyEndpoint {
                AIProxyEndpoint(channel: channel, credential: channel.hasKey ? try vault.get(channel.keyAccount) : nil)
            }
            var fallback: AIProxyEndpoint?
            if let id = proxy.fallbackID {
                guard let channel = channels.first(where: { $0.id == id && id != primary.id && $0.wire == primary.wire })
                else { throw AIError("备用渠道已变化，请重新选择。") }
                fallback = try endpoint(channel)
            }
            try proxy.begin(primary: endpoint(primary), fallback: fallback)
        } catch { proxy.displayError(error) }
    }
    func dismissEditor() { endEditing(); editing = false }
    func endEditing() {
        stopProbe()
        newKey = ""; extraModelIDs = []; draftCheck = nil
    }
    func save() {
        do {
            var profile = draft
            profile.base = profile.base.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = try profile.baseURL()
            let key = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !profile.name.isEmpty, !profile.model.isEmpty, profile.model.utf8.count <= 512, !profile.model.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else { throw AIError("请填写渠道名称和模型 ID。") }
            guard !key.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw AIError("密钥包含无效字符。") }
            let old = channels.first { $0.id == profile.id }
            let option = AIModelOption(id: profile.selectedModelID ?? profile.id, model: profile.model,
                                       alias: draftAlias.trimmingCharacters(in: .whitespacesAndNewlines), wire: profile.wire)
            var options = old?.options ?? []
            if options.contains(where: { $0.id != option.id && $0.model == option.model && $0.wire == option.wire }) {
                throw AIError("已有相同模型 ID 与协议的配置，请编辑已有模型。")
            }
            if let index = options.firstIndex(where: { $0.id == option.id }) { options[index] = option }
            else { options.append(option) }
            guard extraModelIDs.count <= 31 else { throw AIError("一次最多选择 32 个模型。") }
            guard !editingExistingOption || extraModelIDs.isEmpty else { throw AIError("编辑当前模型时只能选择一项。") }
            for rawID in extraModelIDs {
                let name = rawID.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !name.isEmpty, name.utf8.count <= 512, !name.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
                    !options.contains(where: { $0.model == name && $0.wire == profile.wire }) else {
                    throw AIError("模型列表中有重复或无效项，请重新选择。")
                }
                options.append(AIModelOption(id:UUID(),model:name,alias:"",wire:profile.wire))
            }
            profile.modelOptions = options
            profile.apply(option)
            let oldBase = old.flatMap { try? $0.baseURL() }
            let changedDestination = oldBase != url
            profile.base = url.absoluteString
            if old?.hasKey == true, changedDestination, key.isEmpty && !removeKey {
                throw AIError("基础地址已更改，请重新输入用于此地址的密钥，或移除原有密钥。")
            }
            profile.hasKey = !key.isEmpty || (old?.hasKey == true && !removeKey)
            guard profile.hasKey || ["localhost", "127.0.0.1", "::1", "[::1]"].contains(url.host?.lowercased() ?? "") else { throw AIError("远程渠道需要 API Key。") }
            // A command copied for the previous destination must never retrieve its replacement's key.
            if !key.isEmpty {
                let rotate = old?.hasKey != true || changedDestination
                if rotate { profile.keyID = UUID() }
                try vault.set(key, for: profile.keyAccount)
                if rotate, let old, old.hasKey {
                    do { try vault.remove(old.keyAccount) }
                    catch {
                        try? vault.remove(profile.keyAccount)
                        throw error
                    }
                }
            } else if let old, old.hasKey, removeKey {
                try vault.remove(old.keyAccount)
                profile.keyID = nil
            }
            cancelForChange(ids: Set(options.map(\.id)))
            stopProbe()
            if changedDestination || !key.isEmpty || removeKey || old?.bearerForMessages != profile.bearerForMessages {
                for item in options { checks[item.id] = nil }
            } else if old?.options.first(where:{ $0.id == option.id }) != option { checks[option.id] = nil }
            if let draftCheck { checks[option.id] = draftCheck }
            proxy.invalidate(profile.id)
            if let i = channels.firstIndex(where: { $0.id == profile.id }) { channels[i] = profile } else { channels.append(profile) }
            select(profile.id)
            modelFilter = ""
            status = extraModelIDs.isEmpty ? "已切换至 " + profile.name + " / " + option.label : "已添加 \(extraModelIDs.count + 1) 个模型，当前使用 " + option.label
            dismissEditor()
        } catch { formError = error.localizedDescription }
    }
    func delete(_ id: UUID) {
        guard let profile = channels.first(where: { $0.id == id }) else { return }
        do {
            if profile.hasKey { try vault.remove(profile.keyAccount) }
            proxy.invalidate(profile.id)
            cancelForChange(ids:Set(profile.options.map(\.id)))
            stopProbe()
            for item in profile.options { checks[item.id] = nil }
            channels.removeAll { $0.id == profile.id }
            if current == id {
                clientProfiles.cancel()
                cancel()
                result = ""
                diagnostic = ""
                current = channels.first?.id
            }
            status = "已删除 " + profile.name
            persist()
        } catch { status = error.localizedDescription }
    }
    func cancel() {
        task?.cancel()
        task = nil
        requestID = nil
        working = false
    }
    private func cancelForChange(ids: Set<UUID>) {
        privacy.reset()
        comparison.invalidate(ids)
        for id in ids { lastFailures[id] = nil }
        if let id = writingProfile?.selectedOption?.id, ids.contains(id) { cancel() }
    }
    func send(allowOriginal: Bool = false) {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasWritingInput, !working else { return }
        guard let profile = writingProfile else { status = "目标模型已移除，请重新选择。"; return }
        guard privacy.allow(prompt, profiles:[profile], confirmed:allowOriginal) else { return }
        result = ""
        diagnostic = ""
        status = ""
        do {
            let key = profile.hasKey ? try vault.get(profile.keyAccount) : nil
            let request = try profile.request(text: text, key: key)
            let id = UUID()
            requestID = id
            working = true
            let start = Date()
            task = session.dataTask(with: request) { [weak self] data, response, error in
                let reply = Result { try profile.readReply(data, response:response, error:error) }
                let receipt = AIRequestReceipt(model:profile.name + " / " + profile.model,elapsed:Date().timeIntervalSince(start),data:data,success:(try? reply.get()) != nil)
                DispatchQueue.main.async {
                    guard let self, self.requestID == id else { return }
                    self.working = false
                    self.requestID = nil
                    self.task = nil
                    do {
                        self.result = try reply.get()
                        self.resultSource = profile.name + " / " + profile.model
                        if let action = self.writingAction, text.hasPrefix(action.prompt("")),
                           self.result.trimmingCharacters(in:.whitespacesAndNewlines) == text.dropFirst(action.prompt("").count).trimmingCharacters(in:.whitespacesAndNewlines) {
                            self.status = "模型原样返回了输入，可修改要求或换个模型重试。"
                        } else { self.status = String(format: "已收到回复 · %.1f 秒",receipt.elapsed) }
                    } catch { self.status = error.localizedDescription }
                    self.recordResponse(receipt, profile:profile, error: receipt.success ? nil : self.status)
                    self.diagnostic = profile.wire.rawValue + "\n" + self.status
                }
            }
            task?.resume()
        } catch { status = error.localizedDescription }
    }
    func bindProject() {
        guard let profile = active, let option = profile.selectedOption else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.prompt = "绑定项目"
        guard panel.runModal() == .OK, let url = panel.url, let folder = ShelfEntry(url.standardizedFileURL) else { return }
        let alert = NSAlert()
        alert.messageText = "将 " + folder.url.lastPathComponent + " 绑定到 " + profile.name + " / " + option.label + "？"
        let field = NSTextField(frame:NSRect(x:0,y:0,width:320,height:24))
        field.placeholderString = "预算备注，例如本周最多 5 美元（可选）"
        field.stringValue = projects.first { $0.folder == folder }?.budgetNote ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle:"保存绑定"); alert.addButton(withTitle:"取消"); alert.addButton(withTitle:"移除绑定")
        let choice = alert.runModal()
        guard choice != .alertSecondButtonReturn else { return }
        projects.removeAll { $0.folder.url == folder.url }
        if choice == .alertFirstButtonReturn {
            projects.append(ProjectBinding(folder:folder,channel:profile.id,option:option.id,budgetNote:field.stringValue))
        }
        prefs.set(try? JSONEncoder().encode(projects),forKey:"AIProjectBindings")
        status = choice == .alertFirstButtonReturn ? "已保存项目绑定。" : "已移除项目绑定。"
    }
    func sessionProfile(for directory: URL, default profile: AIChannel) throws -> (AIChannel, String) {
        guard let binding = projects.first(where: { $0.folder.url == directory.standardizedFileURL }) else { return (profile,"") }
        guard binding.folder.stillAtPath, var saved = channels.first(where:{ $0.id == binding.channel }),
              let option = saved.options.first(where: { $0.id == binding.option }) else { throw AIError("原项目或模型已变更。请重新绑定目录。") }
        saved.apply(option)
        return (saved,binding.budgetNote)
    }
    func chooseProjectAndLaunch() {
        guard let profile = active, let client = profile.wire.client else { return }
        let panel = NSOpenPanel()
        panel.title = "选择 " + client + " 的项目目录"
        panel.prompt = "在此启动"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let project = panel.url else { return }
        launch(at:project,defaultProfile:profile)
    }
    func launch(at project: URL, defaultProfile profile: AIChannel) {
        do {
            guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
                throw AIError("未找到 Terminal。可复制启动命令，在其他终端中运行。")
            }
            let (sessionProfile, note) = try self.sessionProfile(for:project, default:profile)
            guard let client = sessionProfile.wire.client else { throw AIError("绑定的模型没有可用的终端客户端。") }
            let alert = NSAlert()
            alert.messageText = "启动 " + client + "？"
            alert.informativeText = project.path + "\n" + sessionProfile.name + " / " + sessionProfile.model + (note.isEmpty ? "" : "\n预算备注：" + note)
            alert.addButton(withTitle:"启动本次会话"); alert.addButton(withTitle:"取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            guard let latest = active,
                  try self.sessionProfile(for:project,default:latest).0 == sessionProfile else {
                throw AIError("项目或模型已变更，请重新选择。")
            }
            let script = try AIChannelLauncher.makeScript(profile: sessionProfile, project: project, keyService: vault.service)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: configuration) { [weak self] _, error in
                if error != nil { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.status = error.map { "打开终端失败：" + $0.localizedDescription }
                        ?? "已将 " + project.lastPathComponent + " 交给 Terminal 启动 " + client + "（" + sessionProfile.name + " / " + sessionProfile.model + "）。"
                }
            }
        } catch { status = error.localizedDescription }
    }
    func copyCommand(to board: NSPasteboard = .general) {
        guard let profile = active else { return }
        do {
            guard let command = try profile.launchCommand(keyService: vault.service) else { return }
            board.clearContents()
            status = board.setString(command, forType: .string) ? "启动命令已复制。在项目目录的终端粘贴运行，钥匙串可能会请求授权。" : "无法复制启动命令。"
        } catch { status = error.localizedDescription }
    }
}

extension AIChannelsModel {
    // Temporary requests can reuse Keychain credentials only for the saved destination.
    private func pendingConnection() throws -> (AIChannel, String?) {
        var profile = draft
        profile.base = profile.base.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = try profile.baseURL()
        let explicit = removeKey ? "" : newKey.trimmingCharacters(in:.whitespacesAndNewlines)
        var key: String?
        if !explicit.isEmpty {
            key = explicit
        } else if !removeKey, let saved = channels.first(where: { $0.id == profile.id && $0.hasKey }) {
            guard try saved.baseURL() == url else { throw AIError("地址已更改，请重新填写用于此地址的密钥。") }
            key = try vault.get(saved.keyAccount)
        }
        guard key?.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) != true else {
            throw AIError("密钥包含无效字符。")
        }
        guard key != nil || ["localhost","127.0.0.1","[::1]","::1"].contains(url.host?.lowercased() ?? "") else {
            throw AIError("请先填写此渠道的 API Key。")
        }
        return (profile, key)
    }
    func discoveryRequest() throws -> URLRequest {
        let (profile, key) = try pendingConnection()
        return try AIModelDiscovery.request(profile:profile,key:key)
    }
    private func invalidateDraftCheck() {
        if editing && checking != nil { stopProbe() }
        if draftCheck != nil { draftCheck = nil }
    }
    func preparedRequest(_ profile: AIChannel, text: String) throws -> URLRequest {
        let key = profile.hasKey ? try vault.get(profile.keyAccount) : nil
        return try profile.request(text:text,key:key)
    }
    func comparisonTask(_ request: URLRequest, completion: @escaping (Data?,URLResponse?,Error?) -> Void) -> URLSessionDataTask {
        session.dataTask(with:request,completionHandler:completion)
    }
    func recordResponse(_ receipt: AIRequestReceipt, profile: AIChannel, error: String?) {
        let id = profile.selectedModelID ?? profile.id
        usage.record(receipt,option:id)
        let note = error ?? String(format:"请求成功 · %.0f ms", receipt.elapsed * 1000)
        updateHealth(AIProbeReceipt(success:receipt.success,message:note,wire:profile.wire,elapsed:receipt.elapsed), id:id)
    }
    private func updateHealth(_ outcome: AIProbeReceipt, id: UUID) {
        checks[id] = outcome
        if !outcome.success { lastFailures[id] = outcome }
    }
    func checkChannel(_ profile: AIChannel) {
        guard !editing, channels.contains(profile) else { return }
        stopProbe()
        healthQueue = links.filter { $0.channel.id == profile.id }
        healthTotal = healthQueue.count
        checkNext()
    }
    private func checkNext() {
        guard healthTotal > 0 else { return }
        guard let first = healthQueue.first else {
            healthProgress = ""; status = "已检查 \(healthTotal) 个模型。"
            healthTotal = 0
            return
        }
        healthProgress = "检查中 · \(healthTotal - healthQueue.count + 1)/\(healthTotal)"
        healthQueue.removeFirst()
        testConnection(draftMode:false,link:first,queued:true)
    }
    func stopProbe() {
        healthQueue = []
        healthTotal = 0
        healthProgress = ""
        finishProbe()
    }
    private func finishProbe() {
        probeTask?.cancel()
        probeTask = nil
        probeID = nil
        checking = nil
    }
    func testConnection(draftMode: Bool, link: AIModelLink? = nil, queued: Bool = false) {
        guard draftMode == editing, let profile = draftMode ? draft : (link?.profile ?? active) else { return }
        if let link, !links.contains(where:{ $0.id == link.id && $0.profile == profile }) { stopProbe(); return }
        if !queued { stopProbe() }
        let option = profile.selectedModelID ?? profile.id
        if draftMode { formError = ""; draftCheck = nil } else { checks[option] = nil; status = "" }
        do {
            guard !profile.model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw AIError("先选择或填写模型 ID。") }
            let endpoint: AIChannel
            let key: String?
            if draftMode { (endpoint,key) = try pendingConnection() }
            else { endpoint = profile; key = profile.hasKey ? try vault.get(profile.keyAccount) : nil }
            // Intentionally independent of prompt, result and the user's text selection.
            var request = try endpoint.request(text:"Reply only OK.",key:key)
            request.timeoutInterval = 20
            if endpoint.wire == .messages, let data = request.httpBody,
               var body = try JSONSerialization.jsonObject(with:data) as? [String:Any] {
                body["max_tokens"] = 64
                request.httpBody = try JSONSerialization.data(withJSONObject:body)
            }
            let token = UUID()
            probeID = token
            checking = option
            let start = ProcessInfo.processInfo.systemUptime
            probeTask = session.dataTask(with:request) { [weak self] data, response, error in
                let duration = ProcessInfo.processInfo.systemUptime - start
                let outcome: AIProbeReceipt
                do {
                    _ = try endpoint.readReply(data,response:response,error:error)
                    outcome = AIProbeReceipt(success:true, message:String(format:"测试通过 · %.0f ms",duration*1000), wire:endpoint.wire, elapsed:duration)
                } catch {
                    outcome = AIProbeReceipt(success:false,message:error.localizedDescription,wire:endpoint.wire,elapsed:duration)
                }
                let receipt = AIRequestReceipt(model:"连接测试 · " + endpoint.model, elapsed:duration, data:data, success:outcome.success)
                DispatchQueue.main.async {
                    guard let self, self.probeID == token else { return }
                    self.finishProbe()
                    if draftMode { self.draftCheck = outcome }
                    else { self.updateHealth(outcome,id:option) }
                    self.usage.record(receipt, option:draftMode ? AIUsageModel.draftOption : option)
                    self.checkNext()
                }
            }
            probeTask?.resume()
        } catch {
            let outcome = AIProbeReceipt(success:false,message:error.localizedDescription,wire:profile.wire)
            if draftMode { draftCheck = outcome } else { updateHealth(outcome,id:option) }
            if queued { checkNext() }
        }
    }

    func unbind(_ directory: URL) {
        projects.removeAll { $0.folder.url == directory }
        prefs.set(try? JSONEncoder().encode(projects),forKey:"AIProjectBindings")
        status = "已移除项目绑定，项目内容未改动。"
    }
}
