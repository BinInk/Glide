import AppKit
import SwiftUI
import Security

final class AIProxyModel: ObservableObject {
    @Published var fallbackID: UUID?
    @Published private(set) var port: UInt16?
    @Published private(set) var starting = false
    @Published private(set) var activeDescription = ""
    @Published private(set) var modelName = ""
    @Published private(set) var message = ""
    @Published private(set) var lastSwitch = ""
    @Published var expanded = false
    private var token = ""
    private var ids = Set<UUID>()
    private var run = UUID()
    private var server: AIProxyServer?
    private var termination: NSObjectProtocol?
    init() {
        termination = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                             object: nil, queue: .main) { [weak self] _ in self?.stop() }
    }
    var running: Bool { port != nil || starting }

    func begin(primary: AIProxyEndpoint, fallback: AIProxyEndpoint?) throws {
        guard !running else { return }
        var random = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else { throw AIError("无法生成本地凭据。") }
        let secret = Data(random).base64EncodedString()
        let id = UUID()
        run = id
        let server = try AIProxyServer(primary: primary, fallback: fallback, token: secret) { [weak self] event in
            DispatchQueue.main.async {
                guard let self, self.run == id else { return }
                self.message = event
                if event.contains(" 连接未建立，改用 ") { self.lastSwitch = event }
            }
        }
        ids = Set([primary.channel.id, fallback?.channel.id].compactMap { $0 })
        self.server = server; token = secret; starting = true
        activeDescription = primary.display + (fallback.map { " → " + $0.display } ?? "")
        modelName = primary.channel.model
        message = ""; lastSwitch = ""
        server.start { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.run == id else { return }
                self.starting = false
                switch result {
                case .success(let port): self.port = port
                case .failure: self.stop(); self.message = "无法启动 127.0.0.1 监听，请重试。"
                }
            }
        }
    }
    func displayError(_ error: Error) { message = error.localizedDescription }
    func invalidate(_ id: UUID) {
        if ids.contains(id) { stop(); message = "渠道配置已更新，重新开启可使用新配置。" }
    }
    func stop() {
        run = UUID(); server?.stop(); server = nil
        ids = []; port = nil; starting = false; token = ""; activeDescription = ""; modelName = ""
        message = "本地代理已停止。"
    }
    func copyCredential(to board: NSPasteboard = .general) {
        guard port != nil, !token.isEmpty else { return }
        let item = NSPasteboardItem()
        item.setString(token, forType: .string)
        item.setString("1", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        board.clearContents()
        if board.writeObjects([item]) { message = "本次启动的本地凭据已复制，停止后失效。" }
    }
    deinit {
        if let termination { NotificationCenter.default.removeObserver(termination) }
        server?.stop()
    }
}

struct AIProxyPanel: View {
    @ObservedObject var channels: AIChannelsModel
    @ObservedObject private var proxy: AIProxyModel
    init(channels: AIChannelsModel) {
        self.channels = channels; self.proxy = channels.proxy
    }
    var body: some View {
        DisclosureGroup("本地代理", isExpanded: $proxy.expanded) {
            VStack(alignment: .leading, spacing: 8) {
                if proxy.running {
                    Text(proxy.activeDescription).font(.headline)
                    if let port = proxy.port {
                        LabeledContent("基础地址") { Text("http://127.0.0.1:\(port)/v1").textSelection(.enabled) }
                        LabeledContent("模型 ID") { Text(proxy.modelName).textSelection(.enabled) }
                    }
                    HStack { Button("复制本地凭据") { proxy.copyCredential() }.disabled(proxy.port == nil); Button("停止代理") { proxy.stop() } }
                } else if let active = channels.active {
                    Picker("连接失败时", selection: $proxy.fallbackID) {
                        Text("停止请求").tag(Optional<UUID>.none)
                        ForEach(channels.channels.filter { $0.id != active.id && $0.wire == active.wire }) {
                            Text($0.name + " / " + $0.model).tag(Optional($0.id))
                        }
                    }
                    Text("本机客户端发送的内容会交给当前渠道。可选择同协议备用渠道，只有未建立连接的普通请求会切换一次。限流、工具调用和已经开始的响应由客户端处理。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("在本机启动代理") { channels.startProxy() }
                }
                if proxy.running && !proxy.lastSwitch.isEmpty && proxy.lastSwitch != proxy.message { Text(proxy.lastSwitch).font(.caption).foregroundStyle(.secondary) }
                if !proxy.message.isEmpty { Text(proxy.message).font(.caption).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
        }.onChange(of: channels.active) { _, active in
            if !channels.channels.contains(where: { $0.id == proxy.fallbackID && $0.id != active?.id && $0.wire == active?.wire }) { proxy.fallbackID = nil }
        }
    }
}
