import FinderSync
import AppKit
import UniformTypeIdentifiers

@objc(MacKitFinderMenu)
class FinderMenu: FIFinderSync {
    private var actions = FinderActionMap()
    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }
    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let controller = FIFinderSyncController.default()
        let url = menuKind == .contextualMenuForItems ? controller.selectedItemURLs()?.first : controller.targetedURL()
        guard let url, url.isFileURL else { return nil }
        let directory = menuKind != .contextualMenuForItems || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            ? url : url.deletingLastPathComponent()
        let menu = NSMenu()
        let parent = menu.addItem(withTitle: "新建文件", action: nil, keyEquivalent: "")
        let types = NSMenu()
        parent.submenu = types
        for template in Template.allCases {
            let item = types.addItem(withTitle: "\(template.name) (.\(template.rawValue))", action: #selector(createFile(_:)), keyEquivalent: "")
            var parts = URLComponents()
            parts.scheme = "mackit-local"
            parts.host = "create"
            parts.queryItems = [.init(name: "type", value: template.rawValue), .init(name: "directory", value: directory.path)]
            if let url = parts.url { item.tag = actions.register(url) }
            item.target = self
        }
        var picker = URLComponents()
        picker.scheme = "mackit-local"
        picker.host = "templates"
        picker.queryItems = [.init(name: "directory", value: directory.path)]
        let custom = types.addItem(withTitle: "我的模板…", action: #selector(createFile(_:)), keyEquivalent: "")
        if let url = picker.url { custom.tag = actions.register(url) }
        custom.target = self
        addAction("粘贴为文件…",host:"paste-file",files:[directory],to:menu)
        if menuKind == .contextualMenuForItems {
            let selected = controller.selectedItemURLs() ?? []
            if selected.count == 1, let file = selected.first, ["md", "markdown"].contains(file.pathExtension.lowercased()) {
                addAction("用 Glide 阅读 Markdown", host: "read", files: [file], to: menu)
            }
            if !selected.isEmpty, selected.allSatisfy({ UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }) {
                addAction("用 Glide 转换图片…", host: "convert", files: selected, to: menu)
            }
        }
        let organizeFiles = menuKind == .contextualMenuForItems ? controller.selectedItemURLs() ?? [] : [directory]
        if !organizeFiles.isEmpty {
            addAction("快捷路径与打开方式…",host:"finder-tools",files:organizeFiles,to:menu)
        }
        if !organizeFiles.isEmpty { addAction("路径、移动与重命名…", host: "organize", files: organizeFiles, to: menu) }
        return menu
    }
    private func addAction(_ title: String, host: String, files: [URL], to menu: NSMenu) {
        var parts = URLComponents()
        parts.scheme = "mackit-local"
        parts.host = host
        parts.queryItems = files.map { URLQueryItem(name: "file", value: $0.path) }
        let item = menu.addItem(withTitle: title, action: #selector(createFile(_:)), keyEquivalent: "")
        item.target = self
        if let url = parts.url { item.tag = actions.register(url) }
    }
    @objc private func createFile(_ item: NSMenuItem) {
        guard let url = actions.url(for:item.tag) else {
            NSLog("Glide Finder menu action expired; reopen the menu.")
            return
        }
        // Target the app containing this extension when old and new copies coexist.
        let host = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // The sandbox may prevent reading the containing app's Info.plist. Do not
        // use that read as a reason to fall back to a different registered copy.
        if host.pathExtension == "app" {
            NSWorkspace.shared.open([url],withApplicationAt:host,configuration:NSWorkspace.OpenConfiguration()) { app, error in
                if let error { NSLog("Glide Finder action launch failed: %@",error.localizedDescription) }
                else { NSLog("Glide Finder action opened containing app: %@",(app?.bundleURL == host) ? "yes" : "no") }
            }
        } else { NSLog("Glide Finder action has no containing application.") }
    }
}
