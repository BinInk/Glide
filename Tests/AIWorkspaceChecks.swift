import AppKit
import Network
import SwiftUI
import Carbon

private final class WorkspaceSecrets: AISecretStore {
    let service = "Glide.test.ai"
    var values = [UUID:String]()
    var reads = 0
    func get(_ id: UUID) throws -> String {
        reads += 1
        guard let key = values[id] else { throw AIError("No credential for test") }
        return key
    }
    func set(_ value: String, for id: UUID) throws { values[id] = value }
    func remove(_ id: UUID) throws { values[id] = nil }
}

/// Loopback only. Exercise the production HTTP session, including the redirect delegate.
private final class WorkspaceServer {
    let listener: NWListener
    let queue = DispatchQueue(label:"Glide.test.models")
    private var calls = [String]()
    var history: [String] { queue.sync { calls } }
    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any)
        listener = try NWListener(using:params)
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { c.cancel(); return }
            c.start(queue:self.queue)
            self.read(c, Data())
        }
        listener.start(queue: queue)
    }
    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength:1,maximumLength:8192) { [weak self] data,_,finished,error in
            guard let self, let data, error == nil, !data.isEmpty else { c.cancel(); return }
            let b = buffer + data
            guard b.count <= 32768 else { c.cancel(); return }
            guard let end = b.range(of:Data("\r\n\r\n".utf8))?.upperBound else {
                if !finished { self.read(c,b) }; return
            }
            let head = String(decoding:b.prefix(end),as:UTF8.self).lowercased()
            let field = head.components(separatedBy:"\r\n").first { $0.hasPrefix("content-length:") }
            let length = field.flatMap { Int($0.dropFirst(15).trimmingCharacters(in:.whitespaces)) } ?? 0
            if b.count-end < length { if !finished { self.read(c,b) }; return }
            let path = head.components(separatedBy:" ")[1]
            self.calls.append(path)
            let body = String(decoding:b.suffix(from:end),as:UTF8.self)
            let payload: String
            var code = "200 OK", extra = ""
            switch path {
            case "/v1/models":
                precondition(head.contains("authorization: bearer demo-credential") && body.isEmpty && head.hasPrefix("get "))
                payload = #"{"data":[{"id":"demo-first"},{"id":"demo-second"}]}"#
            case "/v1/chat/completions":
                precondition(head.contains("authorization: bearer demo-credential") && body.contains("Reply only OK.") && !body.contains("PRIVATE"))
                payload = #"{"choices":[{"message":{"content":"OK"}}],"usage":{"prompt_tokens":4,"completion_tokens":1}}"#
            case "/v1/messages":
                precondition(head.contains("x-api-key: demo-credential") && !head.contains("authorization: bearer"))
                payload = #"{"content":[{"type":"text","text":"OK"}]}"#
            case "/v1/responses":
                precondition(head.contains("authorization: bearer demo-credential") && body.contains("PRIVATE"))
                payload = #"{"output":[{"type":"message","content":[{"type":"output_text","text":"模拟回复"}]}]}"#
            case "/error/responses":
                code = "401 Unauthorized"
                payload = #"{"error":{"message":"PRIVATE demo-credential"}}"#
            case "/redirect/responses":
                code = "302 Found"; extra = "Location: /never\r\n"
                payload = "{}"
            default: fatalError("Unexpected redirect or route \(path)")
            }
            let header = "HTTP/1.1 \(code)\r\n\(extra)Content-Type: application/json\r\nContent-Length: \(payload.utf8.count)\r\nConnection: close\r\n\r\n"
            c.send(content:Data((header+payload).utf8),completion:.contentProcessed { _ in c.cancel() })
        }
    }
}

private func checkProviderMarks() {
    let expected: [AIProviderPreset: String] = [
        .openAI:"openai", .claude:"anthropic", .deepSeek:"deepseek", .gemini:"gemini",
        .qwen:"bailian", .silicon:"siliconcloud", .router:"openrouter",
        .ollama:"ollama", .studio:"lmstudio", .llama:"llamacpp"
    ]
    precondition(AIProviderPreset.custom.markImage == nil)
    precondition(expected.count + 1 == AIProviderPreset.allCases.count)
    for scale in [1, 2] {
        let size = 16 * scale
        var masks = Set<Data>()
        for (preset, name) in expected {
            precondition(preset.markName == name)
            guard let image = preset.markImage, image.isTemplate,
                  image.size == NSSize(width:16,height:16),
                  let context = CGContext(data:nil, width:size, height:size, bitsPerComponent:8, bytesPerRow:size*4,
                                          space:CGColorSpaceCreateDeviceRGB(), bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
            else { fatalError("Missing preset template: " + name) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:false)
            image.draw(in:NSRect(x:0,y:0,width:size,height:size))
            NSGraphicsContext.restoreGraphicsState()
            let bytes = context.data!.assumingMemoryBound(to:UInt8.self)
            let alpha = Data((0..<(size*size)).map { bytes[4*$0+3] })
            let ink = alpha.filter { $0 > 64 }.count
            precondition(ink > size*size/12 && ink < size*size*9/10, "Blank or opaque mark: " + name)
            precondition(masks.insert(alpha).inserted, "Duplicate mark: " + name)
        }
    }
    print("PASS: 10 provider marks, distinct 1x and 2x masks, custom fallback")
}

func checkAIWorkspace(in scratch: URL) throws {
    checkProviderMarks()
    let suite = "Glide.workspace.tests." + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    let vault = WorkspaceSecrets()
    let board = NSPasteboard.withUniqueName()
    defer { prefs.removePersistentDomain(forName:suite); board.releaseGlobally() }
    func wait(_ label:String, _ predicate:()->Bool) {
        let deadline = Date().addingTimeInterval(6)
        while !predicate() && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
        precondition(predicate(),label)
    }
    let server = try WorkspaceServer()
    defer { server.listener.cancel() }
    wait("loopback") { (server.listener.port?.rawValue ?? 0) > 0 }
    let root = "http://127.0.0.1:\(server.listener.port!.rawValue)"
    let m = AIChannelsModel(preferences:prefs,vault:vault,board:board)
    for preset in AIProviderPreset.allCases {
        m.beginAdding(preset)
        precondition(m.chosenPreset == preset && m.draft.name == (preset == .custom ? "" : preset.rawValue))
        if !preset.base.isEmpty {
            let url = try m.draft.baseURL()
            precondition(url.absoluteString == preset.base && m.draft.wire == preset.wire)
        }
        m.newKey = "draft-only"
        m.dismissEditor()
        precondition(m.newKey.isEmpty && m.active == nil && vault.values.isEmpty)
    }
    m.beginAdding(.ollama)
    m.draft.base = root + "/v1/chat/completions"
    m.newKey = "demo-credential"
    m.prompt = "PRIVATE unsent"
    m.result = "上次回复"
    let discovery = AIModelDiscovery()
    discovery.fetch(make:m.discoveryRequest,initial:[])
    wait("real model list") { !discovery.loading }
    precondition(discovery.listing?.ids == ["demo-first","demo-second"],discovery.error + " history=" + server.history.description + " root=" + root)
    discovery.choose("demo-first",in:m,excluding:[])
    discovery.choose("demo-second",in:m,excluding:[])
    precondition(m.draft.model == "demo-first" && m.extraModelIDs == ["demo-second"] && m.channels.isEmpty)
    discovery.choose("demo-first",in:m,excluding:[])
    precondition(m.draft.model == "demo-second" && m.extraModelIDs.isEmpty)
    discovery.choose("demo-second",in:m,excluding:[])
    precondition(m.draft.model.isEmpty && m.extraModelIDs.isEmpty)
    discovery.choose("demo-first",in:m,excluding:[])
    discovery.choose("demo-second",in:m,excluding:[])
    discovery.close()
    precondition(m.draft.model == "demo-first" && m.extraModelIDs == ["demo-second"])
    m.extraModelIDs = ["demo-second","demo-first"]
    m.save()
    precondition(!m.formError.isEmpty && m.channels.isEmpty && vault.values.isEmpty)
    m.extraModelIDs = ["demo-second"]
    m.testConnection(draftMode:true)
    wait("probe") { m.checking == nil }
    precondition(m.draftCheck?.success == true && m.result == "上次回复" && m.prompt == "PRIVATE unsent")
    precondition(m.channels.isEmpty && vault.values.isEmpty)
    m.save()
    let original = m.active!
    precondition(original.options.count == 2 && vault.values.count == 1 && m.checks[original.id]?.success == true)
    m.toggleFavorite(original.options.last!.id)
    m.edit(original)
    m.draft.base = "https://different.invalid/v1"
    let reads = vault.reads
    do { _ = try m.discoveryRequest(); preconditionFailure("reused credential for new host") } catch {}
    m.testConnection(draftMode:true)
    precondition(m.draftCheck?.success == false && vault.reads == reads)
    m.newKey = "transient"
    m.draft.base = root + "/v1"
    precondition(m.newKey.isEmpty && m.draftCheck == nil)
    m.dismissEditor()
    m.addModel()
    m.draft.wire = .messages
    m.draft.model = "for-messages"
    m.save()
    m.testConnection(draftMode:false)
    wait("Messages auth") { m.checking == nil }
    precondition(m.checks[m.activeOptionID!]?.success == true)
    m.addModel()
    m.draft.wire = .responses
    m.draft.model = "for-responses"
    m.save()
    m.prepareWriting("",action:.translate)
    precondition(!m.hasWritingInput)
    m.send()
    precondition(!m.working)
    m.prepareWriting("PRIVATE 文字")
    m.applyWritingAction(.polish); m.applyWritingAction(.summarize)
    precondition(m.section == .writing && m.prompt == AIWritingAction.summarize.prompt("PRIVATE 文字"))
    m.send()
    wait("responses result") { !m.working }
    precondition(m.result == "模拟回复" && m.resultSource == "Ollama / for-responses")
    precondition(!m.resultOutdated)
    let originalPrompt = m.prompt
    m.prompt = "新问题"
    precondition(m.resultOutdated && m.result == "模拟回复")
    m.prompt = originalPrompt
    let resultModel = m.activeOptionID!
    m.switchTo(m.links.first!)
    precondition(m.result == "模拟回复" && m.resultSource == "Ollama / for-responses" && m.clientProfiles.message.isEmpty)
    precondition(m.prompt == AIWritingAction.summarize.prompt("PRIVATE 文字"))
    m.selectModel(resultModel)
    for issue in ["error","redirect"] {
        m.edit(m.active)
        m.draft.base = root + "/" + issue
        m.newKey = "demo-credential"
        m.testConnection(draftMode:true)
        wait("safe diagnosis") { m.checking == nil }
        guard let report = m.draftCheck else { preconditionFailure() }
        precondition(!report.success && !report.diagnostic.contains("PRIVATE") && !report.diagnostic.contains("demo-credential"))
        precondition(report.message.contains(issue == "error" ? "401" : "302"))
        m.dismissEditor()
    }
    precondition(server.history == ["/v1/models","/v1/chat/completions","/v1/messages","/v1/responses","/error/responses","/redirect/responses"])
    precondition(!String(decoding:prefs.data(forKey:"AIChannelLibrary.v1")!,as:UTF8.self).contains("credential"))
    let bench = Workbench(board:board,preferences:prefs,recorder:ScreenRecorder(draftFolder:scratch.appendingPathComponent("workspace-drafts")))
    bench.show = { bench.page = $0 }
    func submitCommand(_ query:String) {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:850,height:570),styleMask:[.titled],backing:.buffered,defer:false)
        window.contentView = NSHostingView(rootView:Panel(model:bench))
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until:Date().addingTimeInterval(0.15))
        bench.openCommands()
        RunLoop.main.run(until:Date().addingTimeInterval(0.22))
        defer { window.orderOut(nil); window.contentView = nil }
        wait("command search has keyboard focus") { (window.firstResponder as? NSTextView)?.isFieldEditor == true }
        let editor = window.firstResponder as! NSTextView
        editor.insertText(query,replacementRange:editor.selectedRange())
        wait("query is bound") { bench.commandQuery == query }
        RunLoop.main.run(until:Date().addingTimeInterval(0.16))
        let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:window.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",
            isARepeat:false,keyCode:UInt16(kVK_Return))!
        window.sendEvent(event)
        wait("Return accepted the selected command") { !bench.commandOpen }
    }
    let boardBeforeSwitch = board.changeCount
    submitCommand("ai demo-second")
    precondition(bench.channels.visibleLinks.first?.option.model == "demo-second")
    precondition(bench.channels.active?.model == "demo-second" && board.changeCount == boardBeforeSwitch)
    submitCommand("1.5 GiB 转 MiB")
    precondition(board.string(forType:.string) == "1536")
    print("PASS: AppKit command field focus, model switch and conversion via Return")
    for (q,cmd) in [("时间戳",ToolCommand.timeStamp),("base64 解码",.baseDecode),("格式化 JSON",.jsonPretty),("用量",.aiUsage),("MCP",.aiClients)] {
        precondition(ToolCommand.matching(q).first == cmd)
        cmd.run(in:bench)
        precondition(bench.page == cmd.page)
    }
    precondition(bench.channels.section == .clients && bench.textTools.mode == .json)
    print("PASS: loopback HTTP GET /models + Chat + Messages + Responses, draft isolation, 401/302, model batch, stars, palette routing")
}
