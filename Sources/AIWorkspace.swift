import SwiftUI

enum AISection: String, CaseIterable {
    case providers = "渠道与模型", writing = "写作", compare = "对比", knowledge = "知识库", usage = "用量", clients = "客户端"
}

/// Presets contain routing information only. Model availability is account-specific.
enum AIProviderPreset: String, CaseIterable {
    case openAI = "OpenAI", claude = "Anthropic", deepSeek = "DeepSeek", gemini = "Gemini"
    case qwen = "阿里云百炼", silicon = "硅基流动", router = "OpenRouter"
    case ollama = "Ollama", studio = "LM Studio", llama = "llama.cpp", custom = "自定义"

    var local: Bool { self == .ollama || self == .studio || self == .llama }
    var wire: AIWire {
        switch self {
        case .openAI: return .responses
        case .claude: return .messages
        default: return .chat
        }
    }
    var base: String {
        switch self {
        case .openAI, .claude: return wire.base
        case .deepSeek: return "https://api.deepseek.com"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .qwen: return ""
        case .silicon: return "https://api.siliconflow.cn/v1"
        case .router: return "https://openrouter.ai/api/v1"
        case .ollama: return "http://127.0.0.1:11434/v1"
        case .studio: return "http://127.0.0.1:1234/v1"
        case .llama: return "http://127.0.0.1:8080/v1"
        case .custom: return ""
        }
    }
    var hint: String {
        switch self {
        case .llama: return "先启动本机 llama-server，核对端口后获取模型。无需密钥时可留空。"
        case .ollama, .studio: return "先在本机启动服务，再获取已安装的模型。本机可以不填密钥。"
        case .qwen: return "填入百炼工作空间的完整兼容地址，结尾为 /compatible-mode/v1。"
        case .custom: return "可填基础地址或完整请求地址。自建网关请核对协议和路径。"
        default: return "只向下方地址请求模型列表。若服务不支持，请手动填写模型 ID。"
        }
    }
}

extension AIWire {
    var shortName: String {
        switch self {
        case .messages: return "Messages"
        case .responses: return "Responses"
        case .chat: return "Chat"
        }
    }
}

struct AIModelLink: Identifiable {
    let channel: AIChannel
    let option: AIModelOption
    var id: UUID { option.id }
    var title: String { channel.name + " / " + option.label }
    var subtitle: String {
        [option.alias.isEmpty ? nil : option.model, option.wire.shortName,
         (try? channel.baseURL())?.host].compactMap { $0 }.joined(separator: "   ·   ")
    }
    func matches(_ query: String) -> Bool {
        let text = [channel.name, option.label, option.wire.rawValue, option.model, channel.base].joined(separator:" ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedCaseInsensitiveContains(String($0)) }
    }
}

struct AIProbeReceipt {
    let success: Bool
    let message: String
    let wire: AIWire
    let date = Date()
    var elapsed: Double? = nil
    var diagnostic: String { wire.rawValue + "\n" + message }
}

extension AIChannelsModel {
    var links: [AIModelLink] {
        channels.flatMap { profile in
            profile.options.map { AIModelLink(channel: profile, option: $0) }
        }
    }
    var activeOptionID: UUID? { active?.selectedModelID ?? active?.id }
    var visibleLinks: [AIModelLink] {
        let list = links.filter { $0.matches(modelFilter) }
        return list.filter { favorites.contains($0.id) } + list.filter { !favorites.contains($0.id) }
    }
    func switchTo(_ link: AIModelLink) {
        guard let profile = channels.first(where: { $0.id == link.channel.id }),
              profile.options.contains(link.option) else { status = "模型已变化，请重新选择。"; return }
        guard activeOptionID != link.id else { return }
        if current != profile.id { select(profile.id) }
        if activeOptionID != link.id { selectModel(link.id) }
        status = "已切换至 " + link.title + "，仅对后续请求生效。"
    }
    func beginAdding(_ template: AIProviderPreset) {
        edit(nil)
        applyPreset(template)
    }
    func applyPreset(_ template: AIProviderPreset) {
        guard !channels.contains(where: { $0.id == draft.id }) else { return }
        chosenPreset = template
        newKey = ""; draftAlias = ""; formError = ""; extraModelIDs = []
        var next = AIChannel()
        next.name = template == .custom ? "" : template.rawValue
        next.base = template.base
        next.wire = template.wire
        draft = next
    }
    func editOption(_ link: AIModelLink) {
        guard var profile = channels.first(where: { $0.id == link.channel.id }),
              profile.options.contains(link.option) else { return }
        profile.apply(link.option)
        edit(profile)
    }
    var editingExistingOption: Bool {
        !editingModelOnly && channels.contains { $0.id == draft.id }
    }
    func prepareWriting(_ text: String, action: AIWritingAction) {
        prepareWriting(action.prompt(text))
    }
    func prepareWriting(_ text: String) {
        writingFocusRequest = UUID()
        writingOverride = nil
        writingAction = AIWritingAction.allCases.first { text.hasPrefix($0.prompt("")) }
        privacy.reset()
        cancel()
        prompt = text
        result = ""; status = ""; diagnostic = ""
        section = .writing
    }
    func applyWritingAction(_ action: AIWritingAction) {
        guard !working else { return }
        var content = prompt
        for known in AIWritingAction.allCases {
            let prefix = known.prompt("")
            if content.hasPrefix(prefix) { content.removeFirst(prefix.count); break }
        }
        prepareWriting(action.prompt(content))
    }
    func copyText(_ text: String, success: String) {
        guard !text.isEmpty else { return }
        board.clearContents()
        status = board.setString(text, forType:.string) ? success : "未能复制，请重试。"
    }
}
