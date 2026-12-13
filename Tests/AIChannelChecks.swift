import AppKit
import Foundation

private final class ProbeVault: AISecretStore {
    let service = "local.mackit.test-only"
    var values = [UUID: String]()
    var deniesRead = false
    var refusesRemoval: UUID?
    func get(_ id: UUID) throws -> String {
        guard !deniesRead, let key = values[id] else { throw AIError("测试钥匙串拒绝读取") }
        return key
    }
    func set(_ value: String, for id: UUID) throws { values[id] = value }
    func remove(_ id: UUID) throws {
        guard id != refusesRemoval else { throw AIError("测试钥匙串拒绝删除") }
        values.removeValue(forKey: id)
    }
}

private final class ChannelProbeProtocol: URLProtocol {
    static let delivered = DispatchSemaphore(value: 0)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let client, url.host == "new.example" else { fatalError("Unexpected probe URL") }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let body = Data(#"{"output":[{"type":"message","content":[{"type":"output_text","text":"fixture reply"}]}]}"#.utf8)
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: body)
        client.urlProtocolDidFinishLoading(self)
        Self.delivered.signal()
    }
    override func stopLoading() {}
}

private final class DiagnosticProbeProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { fatalError("Missing diagnostic URL") }
        let scenario = url.pathComponents[1]
        if scenario == "dns" || scenario == "tls" {
            client?.urlProtocol(self, didFailWithError: URLError(scenario == "dns" ? .dnsLookupFailed : .serverCertificateUntrusted))
            return
        }
        let (status, code): (Int, String)
        switch scenario {
        case "auth": (status, code) = (403, "permission_denied")
        case "model": (status, code) = (404, "model_not_found")
        case "path": (status, code) = (404, "missing")
        case "limit": (status, code) = (429, "rate_limit")
        case "format": (status, code) = (200, "")
        default: fatalError("Unknown diagnostic case")
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        let bytes = try! JSONSerialization.data(withJSONObject: ["error": ["code": code, "message": "PRIVATE_BODY_CANARY"]])
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: bytes)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func checkAIConnectionDiagnostics(preferences: UserDefaults, vault: ProbeVault) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [DiagnosticProbeProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let model = AIChannelsModel(preferences: preferences, vault: vault, session: session)
    for (scenario, category) in [("auth", "鉴权"), ("model", "模型不可用"), ("path", "路径"),
                                  ("limit", "限流"), ("dns", "DNS"), ("tls", "TLS"), ("format", "协议")] {
        model.edit(model.active)
        model.draft.name = "诊断通道"
        model.draft.model = "PRIVATE_MODEL_CANARY"
        model.draft.base = "http://127.0.0.1:8001/" + scenario
        model.save()
        precondition(!model.editing)
        model.prompt = "PRIVATE_PROMPT_CANARY"
        model.send()
        let deadline = Date().addingTimeInterval(2)
        while model.working && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(!model.working && model.status.contains(category) && model.diagnostic.contains(category))
        precondition(!model.diagnostic.contains("CANARY") && !model.diagnostic.contains("127.0.0.1"))
    }
}

func checkAIChannelFlows(in scratch: URL) throws {
    let suite = "MacKit.Channels.Check." + UUID().uuidString
    let preferences = UserDefaults(suiteName: suite)!
    defer { preferences.removePersistentDomain(forName: suite) }
    let vault = ProbeVault()
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ChannelProbeProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }

    // Installed channels initially used the channel ID as the keychain account.
    let id = UUID()
    let initialKey = "fixture-initial-credential"
    let replacement = "fixture-replacement-credential"
    let legacy: [String: Any] = [
        "id": id.uuidString, "name": "原渠道", "wire": AIWire.responses.rawValue,
        "base": "https://old.example/v1", "model": "fixture-model", "bearerForMessages": false, "hasKey": true
    ]
    let data = try JSONSerialization.data(withJSONObject: ["channels": [legacy], "current": id.uuidString])
    preferences.set(data, forKey: "AIChannelLibrary.v1")
    vault.values[id] = initialKey
    let model = AIChannelsModel(preferences: preferences, vault: vault, session: session)
    guard let old = model.active else { fatalError("Lost a legacy profile") }
    precondition(old.keyAccount == id)
    let firstCommand = try old.launchCommand(keyService: vault.service)!
    precondition(firstCommand.contains(id.uuidString) && !firstCommand.contains(initialKey))

    model.edit(old)
    model.draft.base = "https://new.example/v1/responses/"
    model.save()
    precondition(model.editing && !model.formError.isEmpty && model.draft.base.contains("new.example"))
    precondition(model.active == old && vault.values[id] == initialKey)
    model.newKey = replacement
    vault.refusesRemoval = id
    model.save()
    precondition(model.editing && model.newKey == replacement && vault.values.count == 1 && model.active == old)
    vault.refusesRemoval = nil
    model.save()
    guard let renewed = model.active else { fatalError("Missing edited profile") }
    precondition(!model.editing && model.newKey.isEmpty && renewed.id == id && renewed.keyAccount != id)
    precondition(renewed.base == "https://new.example/v1" && vault.values[id] == nil)
    precondition(vault.values[renewed.keyAccount] == replacement && !firstCommand.contains(renewed.keyAccount.uuidString))
    let persisted = String(decoding: preferences.data(forKey: "AIChannelLibrary.v1")!, as: UTF8.self)
    precondition(!persisted.contains(initialKey) && !persisted.contains(replacement))

    // An upgraded provider keeps one credential while its three protocols vary independently.
    for (wire, name) in [(AIWire.chat, "对话"), (.messages, "消息")] {
        model.addModel()
        model.draft.model = "model-" + name
        model.draft.wire = wire
        model.draftAlias = name
        model.save()
        precondition(!model.editing && model.active?.selectedOption?.label == name)
    }
    let expanded = model.active!
    precondition(expanded.options.count == 3 && vault.values.count == 1)
    for option in expanded.options {
        model.selectModel(option.id)
        let profile = model.active!
        precondition(profile.id == renewed.id && profile.keyAccount == renewed.keyAccount)
        let req = try profile.request(text: "request", key: try vault.get(profile.keyAccount))
        let payload = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
        precondition(payload["model"] as? String == option.model && req.url?.path.hasSuffix(option.wire.route) == true)
    }
    let reloaded = AIChannelsModel(preferences: preferences, vault: vault, session: session)
    precondition(reloaded.active?.options == expanded.options && reloaded.active?.selectedOption == expanded.options.last)
    model.selectModel(renewed.selectedOption!.id)
    let cases: [(Int, String, String)] = [
        (401, "auth", "鉴权"), (404, "model_not_found", "模型不可用"), (404, "missing", "路径"),
        (429, "rate_limit", "等待 17 秒"), (400, "bad_request", "协议"), (503, "error", "服务异常")
    ]
    for (code, category, expected) in cases {
        let http = HTTPURLResponse(url: URL(string: "https://test.invalid/v1")!, statusCode: code,
                                   httpVersion: nil, headerFields: ["Retry-After": "17"])!
        let body = try JSONSerialization.data(withJSONObject: ["error": ["code": category, "message": replacement]])
        let message = AIConnectionDiagnostic.http(http, body: body)
        precondition(message.contains(expected) && !message.contains(replacement))
    }
    precondition(AIConnectionDiagnostic.transport(URLError(.dnsLookupFailed)).contains("DNS"))
    precondition(AIConnectionDiagnostic.transport(URLError(.serverCertificateUntrusted)).contains("TLS"))

    for wire in AIWire.allCases {
        var profile = AIChannel()
        profile.wire = wire
        profile.model = "example"
        profile.base = "https://test.example/team/v1/" + wire.route + "/"
        let request = try profile.request(text: "test", key: "fixture")
        precondition(request.url?.path == "/team/v1/" + wire.route)
        precondition(request.value(forHTTPHeaderField: wire == .messages ? "x-api-key" : "Authorization") ==
                     (wire == .messages ? "fixture" : "Bearer fixture"))
    }
    var mismatch = renewed
    mismatch.base = "https://new.example/v1/messages"
    do { _ = try mismatch.baseURL(); fatalError("Accepted mismatching protocol") } catch {}

    model.edit(nil)
    model.draft.name = "本机渠道"
    model.draft.wire = .responses
    model.draft.model = "test 'quoted' model"
    model.draft.base = "http://127.0.0.1:8001/v1"
    model.save()
    guard let local = model.active else { fatalError("Lost local provider") }
    model.select(id)
    precondition(model.prompt.isEmpty)
    model.send()
    precondition(!model.working, "A blank writing desk must not send a test prompt")
    model.prompt = "request"
    model.send()
    precondition(ChannelProbeProtocol.delivered.wait(timeout: .now() + 2) == .success)
    model.select(local.id)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    precondition(model.result.isEmpty && !model.working && model.active == local)
    model.select(id)
    model.send()
    precondition(ChannelProbeProtocol.delivered.wait(timeout: .now() + 2) == .success)
    let deadline = Date().addingTimeInterval(2)
    while model.working && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(model.result == "fixture reply")
    vault.deniesRead = true
    model.send()
    precondition(!model.working && model.result.isEmpty && model.status.contains("拒绝读取"))
    model.pendingDeletion = renewed
    model.select(local.id)
    model.delete(renewed.id)
    precondition(model.active == local && model.channels == [local] && vault.values.isEmpty)

    let project = scratch.appendingPathComponent("测试项目 'with spaces'", isDirectory: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
    let fakeCLI = scratch.appendingPathComponent("codex")
    try Data("#!/bin/sh\npwd\nprintf '%s\\n' \"$@\"\n".utf8).write(to: fakeCLI, options: .withoutOverwriting)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeCLI.path)
    let script = try AIChannelLauncher.makeScript(profile: local, project: project, keyService: vault.service, temporaryDirectory: scratch)
    let output = Pipe()
    let process = Process()
    process.executableURL = script
    process.environment = ["PATH": scratch.path + ":/usr/bin:/bin", "ZDOTDIR": scratch.path]
    process.standardOutput = output
    try process.run()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    precondition(process.terminationStatus == 0 && text.contains(project.lastPathComponent) && text.contains(local.model))
    precondition(!FileManager.default.fileExists(atPath: script.path))
    checkAIConnectionDiagnostics(preferences: preferences, vault: vault)
    try checkLocalAIProxy()
}
