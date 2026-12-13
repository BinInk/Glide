import AppKit
import CryptoKit

func checkCLIProfileExport(in root: URL) throws {
    let base = root.appendingPathComponent("CLI 备份夹具")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
    let key = SymmetricKey(size: .bits256)
    let manager = CLIProfileManager(key: { _ in key })
    var profile = AIChannel()
    profile.name = "本地测试"
    profile.wire = .responses
    profile.base = "https://example.invalid/v1/responses"
    profile.model = "fixture-model"
    let file = try ResourceTarget(root: base, path: "config.toml")
    let original = Data("model = 'other' # prior model\nmodel_provider = \"previous\"\n[model_providers.previous]\nwire_api = \"responses\"\nbase_url = \"https://past.invalid/v1\"\nopaque_field = 'keep-me'\n".utf8)
    _ = try file.commit(expected: nil, replacement: original)
    manager.selected = file
    manager.review(profile)
    precondition(manager.plan?.added.contains("env_key") == true)
    manager.cancel()
    let cancelled = try file.read()
    precondition(cancelled?.data == original)
    manager.review(profile)
    let backup = try ResourceTarget(root: base, path: "codex.mackitbackup")
    manager.backUpAndApply(to: backup)
    let newData = try file.read()!.data
    let new = String(decoding: newData, as: UTF8.self)
    precondition(new.contains("# prior model") && new.contains("opaque_field = 'keep-me'") && new.contains("https://example.invalid/v1"), manager.message)
    let imported = try AIConfigImport.profile(data: newData, filename: "config.toml")
    precondition(imported.wire == .responses && imported.model == profile.model && imported.base == "https://example.invalid/v1")
    let encryptedBackup = try backup.read()!.data
    precondition(encryptedBackup.range(of: Data("opaque_field".utf8)) == nil)
    manager.review(profile)
    precondition(manager.plan == nil)
    profile.model = "changed-model"
    manager.review(profile)
    precondition(manager.plan?.removed.contains("fixture-model") == true && manager.plan?.added.contains("[model_providers") == false)
    var tampered = encryptedBackup
    tampered[tampered.endIndex - 3] ^= 0x01
    let restored = CLIProfileManager(key: { _ in key })
    restored.selected = file
    restored.previewRestore(tampered)
    precondition(restored.restore == nil)
    restored.previewRestore(encryptedBackup)
    precondition(restored.restore != nil)
    restored.applyRestore()
    let after = try file.read()
    precondition(after?.data == original)
    restored.previewRestore(encryptedBackup)
    precondition(restored.restore == nil)

    let claude = try ResourceTarget(root: base, path: "settings.local.json")
    let secret = "fixture-secret-only"
    let input = Data(("{\"future\":123456789012345678901234567890,\"env\":{\"ANTHROPIC_AUTH_TOKEN\":\"" + secret + "\",\"ANTHROPIC_MODEL\":\"old\",\"ANTHROPIC_BASE_URL\":\"https://prior.invalid\"}}").utf8)
    _ = try claude.commit(expected: nil, replacement: input)
    manager.selected = claude
    profile.wire = .messages
    profile.base = "https://new.invalid/v1"
    manager.review(profile)
    precondition(manager.plan == nil && manager.message.contains("凭据"))
    profile.base = "https://prior.invalid/v1"
    manager.review(profile)
    precondition(manager.plan != nil && !(manager.plan!.removed + manager.plan!.added).contains(secret))
    let b2 = try ResourceTarget(root: base, path: "claude.mackitbackup")
    manager.backUpAndApply(to: b2)
    let cfg = try claude.read()!.data
    let revised = String(decoding: cfg, as: UTF8.self)
    precondition(revised.contains("123456789012345678901234567890") && revised.contains(secret) && revised.contains(profile.model))
    let newClaude = try AIConfigImport.profile(data: cfg, filename: "settings.local.json")
    precondition(newClaude.model == profile.model && newClaude.base == "https://prior.invalid/v1")
    let b2Data = try b2.read()!.data
    precondition(b2Data.range(of: Data(secret.utf8)) == nil)
    let beforeReplacement = base.appendingPathComponent("earlier-settings.json")
    try FileManager.default.moveItem(at: claude.url, to: beforeReplacement)
    try cfg.write(to: claude.url)
    manager.previewRestore(b2Data)
    precondition(manager.restore == nil && manager.message.contains("内容"))
    let unsafe = try ResourceTarget(root: base, path: "other/config.toml")
    _ = try unsafe.commit(expected: nil, replacement: Data("model = 'a'\nmodel = 'b'\n".utf8))
    profile.wire = .responses
    profile.base = "https://example.invalid/v1"
    manager.selected = unsafe
    manager.review(profile)
    precondition(manager.plan == nil)
    let fresh = try ResourceTarget(root: base, path: "new/config.toml")
    manager.selected = fresh
    manager.review(profile)
    let b3 = try ResourceTarget(root: base, path: "fresh.mackitbackup")
    manager.backUpAndApply(to: b3)
    let third = try b3.read()!.data
    manager.previewRestore(third)
    manager.applyRestore()
    let missing = try fresh.read()
    precondition(missing == nil)
    print("PASS: CLI profile import/export, quote-preserving edits, per-endpoint credentials, authenticated persistent backup, guarded restore and ambiguous config rejection")
}
