import AppKit
import UniformTypeIdentifiers

enum AIConfigImport {
    static func profile(data: Data, filename: String) throws -> AIChannel {
        guard data.count < 1024 * 1024 else { throw AIError("配置文件过大。") }
        var result = AIChannel()
        if filename.lowercased().hasSuffix(".json") {
            guard let config = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AIError("请选择 Claude Code 的 settings.json。") }
            let env = config["env"] as? [String: Any] ?? [:]
            guard let model = (env["ANTHROPIC_MODEL"] ?? config["model"]) as? String, !model.isEmpty else { throw AIError("配置中没有指定模型。") }
            result.wire = .messages
            let root = env["ANTHROPIC_BASE_URL"] as? String ?? "https://api.anthropic.com"
            result.base = root.trimmingCharacters(in: CharacterSet(charactersIn:"/")) + (root.trimmingCharacters(in:CharacterSet(charactersIn:"/")).hasSuffix("/v1") ? "" : "/v1")
            result.model = model
            result.name = "Claude Code · " + model
            result.bearerForMessages = env["ANTHROPIC_AUTH_TOKEN"] != nil
        } else {
            guard filename.lowercased().hasSuffix(".toml"), let text = String(data:data,encoding:.utf8),
                  !text.contains("\"\"\""), !text.contains("'''") else { throw AIError("请选择含标准字符串配置的 config.toml。") }
            var section = ""
            var values: [String:String] = [:]
            for raw in text.components(separatedBy:.newlines) {
                let line = raw.trimmingCharacters(in:.whitespaces)
                if line.hasPrefix("[") {
                    guard let end = line.firstIndex(of:"]") else { throw AIError("无法解析 TOML 配置区段。") }
                    section = String(line[line.index(after:line.startIndex)..<end])
                    continue
                }
                guard !line.hasPrefix("#"), let equals = line.firstIndex(of:"=") else { continue }
                let key = String(line[..<equals]).trimmingCharacters(in:.whitespaces)
                guard ["model","model_provider","base_url","wire_api","name"].contains(key) else { continue }
                let rhs = String(line[line.index(after:equals)...]).trimmingCharacters(in:.whitespaces)
                let regex = try NSRegularExpression(pattern:#"^("(?:\\.|[^"\\])*"|'[^']*')\s*(?:#.*)?$"#)
                guard let match = regex.firstMatch(in:rhs,range:NSRange(rhs.startIndex...,in:rhs)),
                      let range = Range(match.range(at:1),in:rhs) else { throw AIError("此导入入口支持标准 TOML 字符串。") }
                let quoted = String(rhs[range])
                let value = quoted.hasPrefix("'") ? String(quoted.dropFirst().dropLast()) : try JSONDecoder().decode(String.self,from:Data(quoted.utf8))
                let path = section.isEmpty ? key : section + "." + key
                guard values[path] == nil else { throw AIError("配置有重复字段。") }
                values[path] = value
            }
            guard let model = values["model"], let provider = values["model_provider"],
                  let base = values["model_providers." + provider + ".base_url"] else { throw AIError("没有找到当前自定义供应商的基础地址和模型。") }
            let wire = values["model_providers." + provider + ".wire_api"]
            guard wire == nil || wire == "responses" else { throw AIError("此 Codex 配置的协议不受支持。") }
            result.wire = .responses; result.model = model; result.base = base
            result.name = values["model_providers." + provider + ".name"] ?? provider
        }
        _ = try result.baseURL()
        return result
    }
}
extension AIChannelsModel {
    func importProfile() {
        let panel = NSOpenPanel()
        panel.title = "导入 Claude Code 或 Codex 渠道"
        panel.message = "选择 settings.json 或 config.toml，检查地址和模型，然后在渠道编辑器里单独填写密钥。"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            guard (try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) < 1024 * 1024 else { throw AIError("配置文件过大。") }
            let profile = try AIConfigImport.profile(data:Data(contentsOf:file),filename:file.lastPathComponent)
            edit(nil); draft = profile
        } catch { status = error.localizedDescription }
    }
}
