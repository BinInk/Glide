import AppKit
import CryptoKit
import Security

struct CLIBackup: Codable {
    let version: Int
    let destination: String
    let original: Data?
    let appliedDigest: Data
    var writtenDevice: Int64?
    var writtenInode: UInt64?
    static func digest(_ bytes: Data) -> Data { Data(SHA256.hash(data: bytes)) }

    func encrypted(with key: SymmetricKey) throws -> Data {
        let blob = try PropertyListEncoder().encode(self)
        guard let cipher = try AES.GCM.seal(blob, using: key).combined else { throw ResourceReviewError("无法加密配置备份。") }
        return Data("MACKITCLI1".utf8) + cipher
    }
    static func open(_ data: Data, key: SymmetricKey) throws -> CLIBackup {
        let header = Data("MACKITCLI1".utf8)
        guard data.starts(with: header), data.count < 2 * 1024 * 1024 else { throw ResourceReviewError("请选择工具箱生成的 CLI 配置备份。") }
        do {
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(header.count))
            let value = try PropertyListDecoder().decode(CLIBackup.self, from: AES.GCM.open(box, using: key))
            guard value.version == 1 && value.appliedDigest.count == 32 else { throw ResourceReviewError("备份格式无效。") }
            return value
        } catch { throw ResourceReviewError("备份未通过本机密钥验证，或内容已损坏。") }
    }
}
enum CLIBackupVault {
    static func key(create: Bool) throws -> SymmetricKey {
        let identity: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                        kSecAttrService as String: "local.mackit.cli-profile-backup.v1",
                                        kSecAttrAccount as String: "encryption-key"]
        var request = identity
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let code = SecItemCopyMatching(request as CFDictionary, &result)
        if code == errSecSuccess, let raw = result as? Data, raw.count == 32 { return SymmetricKey(data: raw) }
        guard create && code == errSecItemNotFound else { throw ResourceReviewError("无法从本机钥匙串取得配置备份密钥。") }
        let fresh = SymmetricKey(size: .bits256)
        var item = identity
        item[kSecValueData as String] = fresh.withUnsafeBytes { Data($0) }
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let added = SecItemAdd(item as CFDictionary, nil)
        if added == errSecDuplicateItem { return try key(create: false) }
        guard added == errSecSuccess else { throw ResourceReviewError("无法在本机钥匙串保存备份密钥。") }
        return fresh
    }
}

enum CLIProfileExport {
    static func prepare(profile: AIChannel, file: ResourceTarget) throws -> ResourceChange {
        let input = try file.read()
        guard let old = String(data: input?.data ?? Data(), encoding: .utf8) else { throw ResourceReviewError("CLI 配置需要是 UTF-8。") }
        let base = try profile.baseURL()
        guard !profile.model.isEmpty else { throw ResourceReviewError("渠道需要指定模型。") }
        let change: (String, String, String, String)
        switch profile.wire {
        case .messages:
            guard file.url.lastPathComponent == "settings.json" || file.url.lastPathComponent == "settings.local.json" else { throw ResourceReviewError("请选择 Claude Code 的 settings.json 或 settings.local.json。") }
            change = try claude(old: old, base: base, model: profile.model)
        case .responses:
            guard file.url.lastPathComponent == "config.toml" else { throw ResourceReviewError("请选择 Codex 的 config.toml。") }
            change = try codex(old: old, base: base, profile: profile)
        case .chat: throw ResourceReviewError("Codex 配置使用 Responses，Claude Code 配置使用 Messages。")
        }
        guard change.0 != old else { throw ResourceReviewError("目标已使用相同的配置。") }
        return ResourceChange(file: file, original: input, after: change.0, removed: change.1, added: change.2, permission: change.3)
    }
    private static func quoted(_ text: String) throws -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try e.encode(text), as: UTF8.self)
    }
    private static func claude(old: String, base: URL, model: String) throws -> (String, String, String, String) {
        let text = old.isEmpty ? "{}" : old
        var validator = JSONLayout(text)
        _ = try validator.formatted()
        let bytes = Array(text.utf8)
        let start = bytes.firstIndex { ![9,10,13,32].contains($0) } ?? 0
        let top = try JSONFields.object(bytes, at: start)
        let env = try top.fields["env"].map { try JSONFields.object(bytes, at: $0.lowerBound) }
        let decode: (Range<Int>) throws -> String = { try JSONDecoder().decode(String.self, from: Data(bytes[$0])) }
        guard base.lastPathComponent == "v1" else { throw ResourceReviewError("此 Claude Code 配置入口需要以 /v1 结尾的基础地址。") }
        let expectedRoot = base.deletingLastPathComponent().absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let configured = try env?.fields["ANTHROPIC_BASE_URL"].map(decode) ?? "https://api.anthropic.com"
        guard configured.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == expectedRoot else {
            throw ResourceReviewError("所选文件中的 Claude 端点与渠道不同。为避免把既有凭据交给另一个地址，请使用渠道的独立启动会话。")
        }
        // Top-level model and environment model may both be present. Keep them consistent.
        var edits: [(Range<Int>, String)] = []
        var removed: [String] = [], added: [String] = []
        let encoded = try quoted(model)
        if let range = top.fields["model"] {
            removed.append("model = " + (try decode(range)))
            added.append("model = " + model)
            edits.append((range, encoded))
        }
        if let existing = env?.fields["ANTHROPIC_MODEL"] {
            removed.append("ANTHROPIC_MODEL = " + (try decode(existing)))
            edits.append((existing, encoded))
        } else if let env {
            edits.append((env.end..<env.end, (env.fields.isEmpty ? "" : ",") + "\n    \"ANTHROPIC_MODEL\": " + encoded + "\n  "))
        } else {
            edits.append((top.end..<top.end, (top.fields.isEmpty ? "" : ",") + "\n  \"env\": {\"ANTHROPIC_MODEL\": " + encoded + "}\n"))
        }
        added.append("ANTHROPIC_MODEL = " + model)
        var output = bytes
        for (range, value) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) { output.replaceSubrange(range, with: value.utf8) }
        return (String(decoding: output, as: UTF8.self), removed.joined(separator: "\n"), added.joined(separator: "\n"),
                "当前文件只更新模型。Claude Code 的端点和凭据继续使用客户端原有设置。")
    }
    private static func codex(old: String, base: URL, profile: AIChannel) throws -> (String, String, String, String) {
        guard !old.contains("\"\"\"") && !old.contains("'''") else { throw ResourceReviewError("配置使用多行 TOML 字符串，请在客户端编辑模型。") }
        let identifier = "mackit_" + CLIBackup.digest(Data((profile.id.uuidString + "|" + base.absoluteString).utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
        let key = "MACKIT_KEY_" + identifier.dropFirst("mackit_".count).uppercased()
        let section = "model_providers." + identifier
        let options: [(String, String)] = [("name", "MacKit"), ("base_url", base.absoluteString), ("wire_api","responses"), ("env_key",key)]
        let newProvider = "[" + section + "]\n" + (try options.map { $0.0 + " = " + (try quoted($0.1)) }).joined(separator: "\n")
        let updates = ["model":profile.model, "model_provider":identifier]
        let basicSection = #"^\[([A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*)\]\s*(?:#.*)?$"#
        let stringField = #"^(\s*([A-Za-z0-9_-]+)\s*=\s*)("(?:\\.|[^"\\])*"|'[^']*')(\s*(?:#.*)?)$"#
        let sectionPattern = try NSRegularExpression(pattern: basicSection)
        let fieldPattern = try NSRegularExpression(pattern: stringField)
        var current = "", defined = false, firstTable: Int?, encountered = Set<String>(), foundOptions: [String: String] = [:]
        var removed: [String] = [], added: [String] = []
        let style = old.contains("\r\n") ? "\r\n" : "\n"
        var lines = old.components(separatedBy: style)
        for i in lines.indices {
            let line = lines[i], trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if trimmed.hasPrefix("[") {
                guard let match = sectionPattern.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                      let range = Range(match.range(at: 1), in: trimmed) else { throw ResourceReviewError("此配置含复杂 TOML 表名，请使用客户端编辑。") }
                current = String(trimmed[range])
                if firstTable == nil { firstTable = i }
                if current == section {
                    guard !defined else { throw ResourceReviewError("配置含有重复供应商表。") }
                    defined = true
                }
                if current == "model_providers" || current.hasPrefix(section + ".") { throw ResourceReviewError("存在可能冲突的供应商定义，请在客户端编辑。") }
                continue
            }
            if current.isEmpty && (trimmed.hasPrefix("model_providers") || trimmed.hasPrefix("\"") || trimmed.hasPrefix("'") ||
                                   trimmed.range(of: #"^model(?:_provider)?\s*\."#, options: .regularExpression) != nil) {
                throw ResourceReviewError("根配置中含内联或带引号的字段，请在客户端编辑。")
            }
            let keyName = trimmed.components(separatedBy: "=").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard (current.isEmpty && updates[keyName] != nil) || current == section else { continue }
            guard let match = fieldPattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let range = Range(match.range(at: 3), in: line) else { throw ResourceReviewError("模型配置中有无法安全编辑的值。") }
            let encoded = String(line[range])
            let value = encoded.hasPrefix("'") ? String(encoded.dropFirst().dropLast()) : try JSONDecoder().decode(String.self, from: Data(encoded.utf8))
            if current == section {
                guard foundOptions[keyName] == nil else { throw ResourceReviewError("供应商配置含重复字段。") }
                foundOptions[keyName] = value
            } else {
                guard encountered.insert(keyName).inserted else { throw ResourceReviewError("模型配置含重复字段。") }
                let new = updates[keyName]!
                if new != value {
                    lines[i].replaceSubrange(range, with: try quoted(new))
                    removed.append(keyName + " = " + value)
                    added.append(keyName + " = " + new)
                }
            }
        }
        let missing = try ["model", "model_provider"].filter { !encountered.contains($0) }.map { $0 + " = " + (try quoted(updates[$0]!)) }
        if !missing.isEmpty {
            lines.insert(contentsOf: missing, at: firstTable ?? 0)
            added.append(contentsOf: missing)
        }
        if defined {
            guard foundOptions == Dictionary(uniqueKeysWithValues: options) else { throw ResourceReviewError("同名供应商已有其他凭据、地址或选项，保留原配置。") }
        } else { lines.append(newProvider.replacingOccurrences(of: "\n", with: style)); lines.append(""); added.append(newProvider) }
        return (lines.joined(separator: style), removed.joined(separator: "\n"), added.joined(separator: "\n"),
                "该供应商从独立环境变量 " + key + " 取凭据。启动客户端前请在其环境中配置该变量。")
    }
}

final class CLIProfileManager: ObservableObject {
    @Published var selected: ResourceTarget? { didSet { plan = nil; restore = nil; message = "" } }
    @Published private(set) var plan: ResourceChange?
    @Published private(set) var restore: (CLIBackup, ResourceFileState)?
    @Published private(set) var message = ""
    private let getKey: (Bool) throws -> SymmetricKey
    init(key: @escaping (Bool) throws -> SymmetricKey = CLIBackupVault.key(create:)) { self.getKey = key }

    func choose(profile: AIChannel?, project: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !project
        panel.canChooseDirectories = project
        panel.prompt = project ? "选择项目" : "选择 CLI 配置"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if project {
                guard let profile, profile.wire.client != nil else { throw ResourceReviewError("请选择可用于 Claude Code 或 Codex 的渠道模型。") }
                selected = try ResourceTarget(root: url, path: profile.wire == .messages ? ".claude/settings.local.json" : ".codex/config.toml")
            } else {
                guard ["settings.local.json","settings.json","config.toml"].contains(url.lastPathComponent) else { throw ResourceReviewError("请选择 CLI 客户端配置。") }
                selected = try ResourceTarget(root: url.deletingLastPathComponent(), path: url.lastPathComponent)
            }
        } catch { message = error.localizedDescription }
    }
    func review(_ profile: AIChannel?) {
        restore = nil
        plan = nil
        guard let selected, let profile else { message = "请先选择渠道与目标配置。"; return }
        do { plan = try CLIProfileExport.prepare(profile: profile, file: selected); message = "" }
        catch { message = error.localizedDescription }
    }
    func cancel() {
        guard plan != nil || restore != nil else { return }
        plan = nil; restore = nil; message = "已取消此次变更。"
    }
    func backUpAndApply(to backupFile: ResourceTarget) {
        guard let plan else { return }
        do {
            guard backupFile.url.pathExtension == "mackitbackup", backupFile.url != plan.target else {
                throw ResourceReviewError("请选择单独的 .mackitbackup 备份文件。")
            }
            let key = try getKey(true)
            var backup = CLIBackup(version: 1, destination: plan.target.path, original: plan.original?.data, appliedDigest: CLIBackup.digest(Data(plan.after.utf8)))
            guard let saved = try backupFile.commit(expected: nil, replacement: try backup.encrypted(with: key)) else { throw ResourceReviewError("备份未保存。") }
            let applied = try plan.apply()
            backup.writtenDevice = Int64(applied.written.device)
            backup.writtenInode = UInt64(applied.written.inode)
            do { _ = try backupFile.commit(expected: saved, replacement: try backup.encrypted(with: key)) }
            catch {
                do { try applied.apply() }
                catch { throw ResourceReviewError("备份已保存，但目标文件随后发生变化，撤销前请检查 " + plan.target.path) }
                throw ResourceReviewError("无法在备份中登记目标身份，已恢复写入前的状态。")
            }
            self.plan = nil
            message = "已更新配置，已加密备份于 " + backupFile.url.path
        } catch { self.plan = nil; message = error.localizedDescription }
    }
    func chooseBackup() {
        guard let plan else { return }
        let p = NSSavePanel()
        p.title = "选择加密备份位置，然后写入配置"
        p.nameFieldStringValue = plan.target.lastPathComponent + "-" + String(UUID().uuidString.prefix(8)) + ".mackitbackup"
        if p.runModal() == .OK, let url = p.url {
            do { backUpAndApply(to: try ResourceTarget(root: url.deletingLastPathComponent(), path: url.lastPathComponent)) }
            catch { message = error.localizedDescription }
        }
    }
    func previewRestore(_ data: Data) {
        plan = nil; restore = nil
        do {
            guard let selected else { throw ResourceReviewError("请先选择要恢复的 CLI 配置。") }
            let backup = try CLIBackup.open(data, key: getKey(false))
            guard backup.destination == selected.url.path, let state = try selected.read(), CLIBackup.digest(state.data) == backup.appliedDigest,
                  backup.writtenDevice == Int64(state.device), backup.writtenInode == UInt64(state.inode) else {
                throw ResourceReviewError("备份目标或当前文件内容与写入时不同，保留现有配置。")
            }
            restore = (backup, state)
            message = backup.original == nil ? "原先没有这个文件。恢复时将移除本次生成的配置。" : "恢复后会取回写入前的完整配置字段。"
        } catch { message = error.localizedDescription }
    }
    func chooseRestore() {
        let p = NSOpenPanel()
        p.prompt = "核对配置备份"
        if p.runModal() == .OK, let file = p.url {
            do {
                let target = try ResourceTarget(root: file.deletingLastPathComponent(), path: file.lastPathComponent)
                guard let data = try target.read()?.data else { throw ResourceReviewError("备份不可读取。") }
                previewRestore(data)
            } catch { message = error.localizedDescription }
        }
    }
    func applyRestore() {
        guard let selected, let (backup, state) = restore else { return }
        do { _ = try selected.commit(expected: state, replacement: backup.original); message = "已恢复 " + selected.url.path }
        catch { message = error.localizedDescription }
        restore = nil
    }
}
