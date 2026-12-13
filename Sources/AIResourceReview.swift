import AppKit
import SwiftUI
import Darwin

enum ResourceClient: String, CaseIterable { case claude = "Claude Code", codex = "Codex" }
enum ResourceKind: String, CaseIterable { case prompt = "项目提示词", skill = "技能", mcp = "MCP 服务" }
enum ResourceTransport: String, CaseIterable { case stdio = "本地命令", http = "HTTPS 地址" }

struct ResourceDraft {
    var client: ResourceClient = .claude
    var kind: ResourceKind = .prompt
    var name = ""
    var description = ""
    var body = ""
    var transport: ResourceTransport = .stdio
    var command = ""
    var arguments = ""
    var address = ""
    var permission: String {
        switch kind {
        case .prompt: return "新会话可把项目提示词加入上下文。"
        case .skill: return "客户端可发现技能。其正文在调用时为模型提供指令。"
        case .mcp where transport == .stdio: return "客户端加载服务时可按本机用户权限启动所列程序。请核对程序和每个参数。"
        case .mcp: return "客户端使用该服务时会联系所列 HTTPS 地址，并可能向服务发送工具参数。"
        }
    }
    var file: String {
        switch (client, kind) {
        case (.claude, .prompt): return "CLAUDE.md"
        case (.codex, .prompt): return "AGENTS.md"
        case (.claude, .mcp): return ".mcp.json"
        case (.codex, .mcp): return ".codex/config.toml"
        case (.claude, .skill): return ".claude/skills/" + name + "/SKILL.md"
        case (.codex, .skill): return ".agents/skills/" + name + "/SKILL.md"
        }
    }
    func validate() throws {
        guard name.range(of: #"^[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil,
              name.count <= 64, !["synced", "anthropic-skills"].contains(name) else { throw ResourceReviewError("名称请用小写英文、数字和连字符，最长 64 字符。") }
        if kind == .mcp {
            if transport == .http {
                guard let url = URLComponents(string: address), url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
                      url.user == nil && url.password == nil && url.query == nil && url.fragment == nil else { throw ResourceReviewError("请填写 HTTPS 服务地址，凭据和查询参数请留在客户端单独配置。") }
            } else if command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || command.contains("\n") || command.utf8.contains(0) {
                throw ResourceReviewError("请填写启动程序，将参数逐行填写。")
            }
        } else if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || body.utf8.count > 128 * 1024 || body.contains("<!-- mackit:") {
            throw ResourceReviewError("请填写正文，最多 128 KB，避开工具箱区块标签。")
        } else if kind == .skill, description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || description.count > 1024 || description.contains("\n") {
            throw ResourceReviewError("技能需要单行用途描述，最多 1024 字符。")
        }
    }
    var args: [String] { arguments.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) }
}
struct ResourceReviewError: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct ResourceChange {
    let file: ResourceTarget
    var target: URL { file.url }
    let original: ResourceFileState?
    let after: String
    let removed: String
    let added: String
    let permission: String
    func apply() throws -> ResourceUndo {
        guard let result = try file.commit(expected: original, replacement: Data(after.utf8)) else { throw ResourceReviewError("未找到写入结果。") }
        return ResourceUndo(file: file, written: result, previous: original?.data)
    }
}
struct ResourceUndo {
    let file: ResourceTarget
    let written: ResourceFileState
    let previous: Data?
    func apply() throws { _ = try file.commit(expected: written, replacement: previous) }
}
enum ClientResources {
    static func target(root: URL, relative: String) throws -> URL {
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        guard root.isFileURL, (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { throw ResourceReviewError("请选择项目目录。") }
        var url = root
        let parts = relative.components(separatedBy: "/")
        for (idx, part) in parts.enumerated() {
            guard !part.isEmpty && part != "." && part != ".." else { throw ResourceReviewError("资源路径无效。") }
            url.appendPathComponent(part)
            var info = stat()
            if lstat(url.path, &info) == 0 {
                let kind = info.st_mode & S_IFMT
                guard kind == (idx < parts.count - 1 ? S_IFDIR : S_IFREG) else { throw ResourceReviewError("路径中含符号链接或非普通文件，请选择项目里的实际路径。") }
            } else if errno != ENOENT { throw ResourceReviewError("无法检查目标路径。") }
        }
        return url
    }
    static func prepare(root: URL, draft: ResourceDraft) throws -> ResourceChange {
        try draft.validate()
        let file = try ResourceTarget(root: root, path: draft.file)
        let original = try file.read()
        let bytes = original?.data
        guard let old = String(data: bytes ?? Data(), encoding: .utf8) else { throw ResourceReviewError("目标文件不是 UTF-8。") }
        let change: (String, String, String)
        switch draft.kind {
        case .prompt:
            let marker = "<!-- mackit:prompt:\(draft.name) -->"
            let end = "<!-- mackit:end:\(draft.name) -->"
            change = try managed(old, begin: marker, end: end, insert: marker + "\n" + draft.body + "\n" + end)
        case .skill:
            let header = "---\nname: " + draft.name + "\ndescription: " + (try quote(draft.description)) + "\n---\n\n"
            let new = header + draft.body + "\n"
            change = (new, old, new)
        case .mcp:
            change = draft.client == .claude ? try claudeMCP(old, draft: draft) : try codexMCP(old, draft: draft)
        }
        guard change.0 != old else { throw ResourceReviewError("配置与目标文件一致。") }
        return ResourceChange(file: file, original: original,
                              after: change.0, removed: change.1, added: change.2, permission: draft.permission)
    }
    private static func quote(_ value: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
    private static func managed(_ old: String, begin: String, end: String, insert: String) throws -> (String, String, String) {
        if let start = old.range(of: begin) {
            guard let last = old.range(of: end, range: start.upperBound..<old.endIndex),
                  old.components(separatedBy: begin).count == 2,
                  old.components(separatedBy: end).count == 2 else { throw ResourceReviewError("原有区块标记不完整，请先在编辑器中检查。") }
            let range = start.lowerBound..<last.upperBound
            return (old.replacingCharacters(in: range, with: insert), String(old[range]), insert)
        }
        guard !old.contains(end) else { throw ResourceReviewError("发现未配对的结束标签。") }
        return (old + (old.isEmpty || old.hasSuffix("\n") ? "" : "\n") + (old.isEmpty ? "" : "\n") + insert + "\n", "", insert)
    }
    private static func codexMCP(_ old: String, draft: ResourceDraft) throws -> (String, String, String) {
        let begin = "# mackit:mcp:" + draft.name + " begin"
        let end = "# mackit:mcp:" + draft.name + " end"
        let header = "[mcp_servers." + draft.name + "]"
        let value = draft.transport == .http ? "url = " + (try quote(draft.address))
            : "command = " + (try quote(draft.command)) + "\nargs = [" + (try draft.args.map(quote)).joined(separator: ", ") + "]"
        // Appending a table is unambiguous for common TOML section syntax. Inline, multiline,
        // quoted and dotted definitions require a full TOML parser and are left for the editor.
        let simpleHeader = #"^\[[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*\]\s*(?:#.*)?$"#
        guard !old.contains("\"\"\"") && !old.contains("'''") else { throw ResourceReviewError("配置含多行 TOML 字符串，请在客户端编辑此项。") }
        var found = 0
        for line in old.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("[") {
                guard line.range(of: simpleHeader, options: .regularExpression) != nil else { throw ResourceReviewError("配置含复杂 TOML 区段，请在客户端编辑此项。") }
                if line.hasPrefix("[mcp_servers]") { throw ResourceReviewError("配置使用服务总表，请在客户端编辑此项。") }
                if line.hasPrefix(header) { found += 1 }
                if line.hasPrefix("[mcp_servers." + draft.name + ".") { throw ResourceReviewError("服务使用附加配置区段，请在客户端编辑。") }
            } else if line.hasPrefix("mcp_servers") || line.hasPrefix("\"mcp_servers\"") || line.hasPrefix("'mcp_servers'") {
                throw ResourceReviewError("配置使用内联 MCP 定义，请在客户端编辑此项。")
            }
        }
        guard found == 0 || found == 1 && old.contains(begin) else { throw ResourceReviewError("项目里已有同名服务，请另选名称。") }
        let insert = begin + "\n" + header + "\n" + value + "\n" + end
        if old.contains(begin) {
            guard let l = old.range(of: begin), let r = old.range(of: end, range: l.upperBound..<old.endIndex) else { throw ResourceReviewError("服务区块不完整。") }
            let lines = old[l.upperBound..<r.lowerBound].split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard lines.allSatisfy({ $0 == header || $0.hasPrefix("command = ") || $0.hasPrefix("args = ") || $0.hasPrefix("url = ") }) else {
                throw ResourceReviewError("现有区块含额外选项，请在客户端编辑。")
            }
        }
        return try managed(old, begin: begin, end: end, insert: insert)
    }
    private static func claudeMCP(_ before: String, draft: ResourceDraft) throws -> (String, String, String) {
        let old = before.isEmpty ? "{}" : before
        var layout = JSONLayout(old)
        _ = try layout.formatted()
        let bytes = Array(old.utf8)
        guard let start = bytes.firstIndex(where: { ![9, 10, 13, 32].contains($0) }), bytes[start] == 123 else { throw ResourceReviewError(".mcp.json 根值需要是对象。") }
        let top = try JSONFields.object(bytes, at: start)
        let newValue = draft.transport == .http
            ? "{\"type\": \"http\", \"url\": " + (try quote(draft.address)) + "}"
            : "{\"type\": \"stdio\", \"command\": " + (try quote(draft.command)) + ", \"args\": [" + (try draft.args.map(quote)).joined(separator: ", ") + "]}"
        let pair = try quote(draft.name) + ": " + newValue
        let change: (Range<Int>, String)
        if let services = top.fields["mcpServers"] {
            let servers = try JSONFields.object(bytes, at: services.lowerBound)
            if let existing = servers.fields[draft.name] {
                let options = try JSONFields.object(bytes, at: existing.lowerBound)
                guard Set(options.fields.keys).isSubset(of: ["type", "command", "args", "url"]) else {
                    throw ResourceReviewError("同名服务含环境变量、请求头或其他设置，请另选名称或在客户端编辑。")
                }
                change = (existing, newValue)
            } else { change = (servers.end..<servers.end, (servers.fields.isEmpty ? "" : ",") + "\n    " + pair + "\n  ") }
        } else { change = (top.end..<top.end, (top.fields.isEmpty ? "" : ",") + "\n  \"mcpServers\": {\n    " + pair + "\n  }\n") }
        var output = bytes
        output.replaceSubrange(change.0, with: change.1.utf8)
        return (String(decoding: output, as: UTF8.self), String(decoding: bytes[change.0], as: UTF8.self), change.1)
    }
}

/// Find exact value spans in already validated JSON, preserving unknown fields and numeric lexemes.
enum JSONFields {
    static func object(_ bytes: [UInt8], at start: Int) throws -> (fields: [String: Range<Int>], end: Int) {
        guard start < bytes.count, bytes[start] == 123 else { throw ResourceReviewError("需要 JSON 对象。") }
        var i = start + 1, fields: [String: Range<Int>] = [:]
        func skip() { while i < bytes.count && [9, 10, 13, 32].contains(bytes[i]) { i += 1 } }
        func stringEnd() {
            i += 1
            while i < bytes.count {
                let c = bytes[i]; i += 1
                if c == 34 { return }
                if c == 92 { i += 1 }
            }
        }
        skip()
        while i < bytes.count && bytes[i] != 125 {
            let keyStart = i
            stringEnd()
            let key = try JSONDecoder().decode(String.self, from: Data(bytes[keyStart..<i]))
            skip(); i += 1; skip()
            let first = i
            var depth = 0
            while i < bytes.count {
                let c = bytes[i]
                if c == 34 { stringEnd(); continue }
                if depth == 0 && (c == 44 || c == 125 || [9, 10, 13, 32].contains(c)) { break }
                if c == 123 || c == 91 { depth += 1 } else if c == 125 || c == 93 { depth -= 1 }
                i += 1
            }
            guard fields[key] == nil else { throw ResourceReviewError("对象含重复字段，无法确定要修改哪项。") }
            fields[key] = first..<i
            skip()
            if i < bytes.count && bytes[i] == 44 { i += 1; skip() }
        }
        return (fields, i)
    }
}
