import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers
import CryptoKit
import Security

struct PortableSettings: Codable {
    let version: Int
    let enabledShortcuts: [UInt32]?
    let shortcuts: [String: KeyChord]
    let pinned: [String]
    let annotate: Bool
    let autoPaste: Bool
    init(_ bench: Workbench) {
        version = 2
        enabledShortcuts = bench.shortcuts.enabled.map(\.rawValue).sorted()
        shortcuts = Dictionary(uniqueKeysWithValues: bench.shortcuts.keys.map { (String($0.key.rawValue), $0.value) })
        pinned = bench.pinnedCommands
        annotate = bench.annotateByDefault
        autoPaste = bench.autoPaste
    }
    func plannedEnabled() throws -> Set<ShortcutAction> {
        if version == 1 { return ShortcutAction.legacy }
        guard version == 2, let ids = enabledShortcuts else { throw DocumentToolError.message("缺少快捷键开关。") }
        let active = Set(ids.compactMap(ShortcutAction.init(rawValue:)))
        guard active.count == ids.count, active.allSatisfy({ shortcuts[String($0.rawValue)] != nil }) else {
            throw DocumentToolError.message("无法识别部分快捷键开关。")
        }
        return active
    }
    func plannedKeys(current: [ShortcutAction: KeyChord]) throws -> [ShortcutAction: KeyChord] {
        guard (version == 1 || version == 2), pinned.allSatisfy({ ToolCommand(rawValue: $0) != nil }) else { throw DocumentToolError.message("不支持的设置版本或工具。") }
        var planned = current
        for (id, chord) in shortcuts {
            guard let action = UInt32(id).flatMap(ShortcutAction.init(rawValue:)), chord.valid else { throw DocumentToolError.message("设置内有无法识别的快捷键。") }
            planned[action] = chord
        }
        let pairs = try plannedEnabled().compactMap { planned[$0] }
        guard !pairs.indices.contains(where: { i in pairs[..<i].contains(pairs[i]) }) else { throw DocumentToolError.message("导入配置中有重复的快捷键。") }
        return planned
    }
}
// Read the public certificate of this process. A certificate fingerprint
// identifies a signer across rebuilds, while a CDHash identifies one build.
enum GlideSigningStatus {
    static let summary: String = {
        var running: SecCode?
        var code: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code else {
            return "无法读取签名"
        }
        return describe(code)
    }()

    static func describe(_ code: SecStaticCode) -> String {
        var result: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue:kSecCSSigningInformation), &result) == errSecSuccess,
              let info = result as? [String:Any] else { return "无法读取签名" }
        guard let leaf = (info[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first else {
            return "无签名证书，更新后可能需要重新授权"
        }
        let fingerprint = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).prefix(6)
            .map { String(format:"%02X", $0) }.joined()
        let subject = SecCertificateCopySubjectSummary(leaf) as String?
        let name = subject == "Glide Local Signing (local.mackit.workbench)" ? "本机证书" : "签名证书"
        return name + " · " + fingerprint
    }
}

final class GlidePermissionStatus: ObservableObject {
    @Published var expanded = false
    @Published private(set) var screenAllowed = false

    func refresh(_ bench: Workbench) {
        guard expanded else { return }
        screenAllowed = bench.screenAccessCheck()
        bench.accessibilityAllowed = AXIsProcessTrusted()
    }
}

struct PreferencesTransfer: View {
    @ObservedObject var bench: Workbench
    @StateObject private var permissions = GlidePermissionStatus()
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Button("导出偏好…") { export() }; Button("导入偏好…") { preview() }
                Spacer()
                Button(SMAppService.mainApp.status == .enabled ? "关闭登录启动" : "设置登录启动") {
                    do {
                        let service = SMAppService.mainApp
                        if service.status == .enabled { try service.unregister(); bench.status = "已关闭登录启动。" }
                        else if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems(); bench.status = "请在登录项中允许 Glide。" }
                        else { try service.register(); bench.status = service.status == .enabled ? "已开启登录启动。" : "请在系统设置的登录项中确认。" }
                    } catch { bench.status = error.localizedDescription }
                }
            }
            DisclosureGroup("安装与权限状态", isExpanded: $permissions.expanded) {
                VStack(alignment:.leading,spacing:8) {
                    Text("应用位置 · " + Bundle.main.bundleURL.path).textSelection(.enabled)
                    Text("签名 · " + GlideSigningStatus.summary).textSelection(.enabled)
                        .help("这里显示签名证书 SHA-256 的前 12 位，可用于核对升级前后是否使用同一张证书。")
                    Text("Finder 菜单 · " + (bench.finderEnabled ? "已启用" : "待启用"))
                    HStack {
                        Text("屏幕录制 · " + (permissions.screenAllowed ? "已授权" : "尚未授权"))
                        Spacer()
                        if !permissions.screenAllowed { Button("打开录屏设置") { bench.recorder.openPermissions() } }
                    }
                    HStack {
                        Text("辅助功能（划词和自动粘贴） · " + (bench.accessibilityAllowed ? "已授权" : "尚未授权"))
                        Spacer()
                        if !bench.accessibilityAllowed { Button("打开辅助功能设置") { bench.openAccessibility() } }
                    }
                    if !permissions.screenAllowed || !bench.accessibilityAllowed {
                        HStack {
                            Text("列表里没有 Glide 时，点 ＋ 添加上方路径的应用。已开启但仍未生效时，请退出再打开 Glide。")
                                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                            Spacer()
                            Button("重新检查") { permissions.refresh(bench) }.fixedSize()
                        }
                    }
                    Text("全局快捷键 · " + (bench.shortcutsUnavailable.isEmpty ? "可用" : bench.shortcutsUnavailable.joined(separator:"、") + " 待调整"))
                }.font(.caption).controlSize(.small).frame(maxWidth:.infinity,alignment:.leading)
            }
            .onChange(of:permissions.expanded) { _, _ in permissions.refresh(bench) }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
                permissions.refresh(bench)
            }
            Text("偏好文件包含快捷键、置顶工具、截图后操作和粘贴偏好。").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Glide 偏好.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            try encoder.encode(PortableSettings(bench)).write(to:file,options:.atomic)
            bench.noteResult(file); bench.status = "已导出偏好。"
        } catch { bench.status = error.localizedDescription }
    }
    private func preview() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.json]
        guard open.runModal() == .OK, let file = open.url else { return }
        do {
            guard (try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) < 65536 else { throw DocumentToolError.message("配置文件过大。") }
            let payload = try JSONDecoder().decode(PortableSettings.self,from:Data(contentsOf:file))
            let keys = try payload.plannedKeys(current:bench.shortcuts.keys)
            let active = try payload.plannedEnabled()
            var changes = ShortcutAction.allCases.compactMap { action -> String? in
                guard let key = keys[action], key != bench.shortcuts.keys[action] || active.contains(action) != bench.shortcuts.enabled.contains(action) else { return nil }
                return action.name + "　" + bench.shortcuts.title(action) + " → " + (active.contains(action) ? key.title : "关闭（" + key.title + "）")
            }
            if bench.autoPaste != payload.autoPaste { changes.append("自动粘贴 → " + (payload.autoPaste ? "开" : "关")) }
            if bench.annotateByDefault != payload.annotate { changes.append("截图后 → " + (payload.annotate ? "标注" : "复制")) }
            if bench.pinnedCommands != payload.pinned { changes.append("置顶工具 → " + payload.pinned.compactMap(ToolCommand.init(rawValue:)).map(\.title).joined(separator:"、")) }
            guard !changes.isEmpty else { bench.status = "导入文件与当前偏好相同。"; return }
            let alert = NSAlert()
            alert.messageText = "应用这些修改？"
            alert.informativeText = changes.joined(separator:"\n")
            alert.addButton(withTitle:"应用"); alert.addButton(withTitle:"取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            guard bench.shortcuts.apply(planned:keys,enabled:active) else { bench.status = bench.shortcuts.issue; return }
            bench.replacePins(with: payload.pinned)
            bench.autoPaste = payload.autoPaste; bench.annotateByDefault = payload.annotate; bench.status = "已导入偏好。"
        } catch { bench.status = error.localizedDescription }
    }
}
