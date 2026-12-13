import AppKit
import SwiftUI
import Darwin
import UniformTypeIdentifiers

struct ShelfEntry: Identifiable, Codable, Equatable {
    let url: URL
    private let device: dev_t
    private let inode: ino_t
    var id: String { url.path }
    var clipIdentity: String { "\(device):\(inode):\(url.path)" }

    init?(_ file: URL) {
        var info = stat()
        guard lstat(file.path, &info) == 0 else { return nil }
        url = file
        device = info.st_dev
        inode = info.st_ino
    }
    func relocated(to file: URL) -> ShelfEntry? {
        guard let other = ShelfEntry(file), other.device == device, other.inode == inode else { return nil }
        return other
    }
    var cloudPlaceholder: Bool {
        let info = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        return info?.isUbiquitousItem == true && info?.ubiquitousItemDownloadingStatus == .notDownloaded
    }
    var stillAtPath: Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_dev == device && info.st_ino == inode
    }
}


enum ShelfObject: Codable, Identifiable {
    case file(ShelfEntry)
    case clip(ClipRecord)
    var id: String {
        switch self { case .file(let entry): return "file:" + entry.id; case .clip(let clip): return "clip:" + clip.id }
    }
    var title: String {
        switch self { case .file(let entry): return entry.url.lastPathComponent; case .clip(let clip): return clip.title }
    }
    var subtitle: String {
        switch self {
        case .file(let file): return file.stillAtPath ? (file.cloudPlaceholder ? "iCloud 项目尚未下载" : file.url.deletingLastPathComponent().path) : "文件已移动或替换，可重新定位"
        case .clip(let clip): return clip.kind.rawValue
        }
    }
    var file: ShelfEntry? { if case .file(let f) = self { return f }; return nil }
    var clip: ClipRecord? { if case .clip(let c) = self { return c }; return nil }
    var writer: NSPasteboardWriting? {
        switch self {
        case .file(let entry): return entry.stillAtPath && !entry.cloudPlaceholder ? entry.url as NSURL : nil
        case .clip(let entry):
            let object = NSPasteboardItem()
            for (key, data) in entry.formats { object.setData(data, forType: .init(key)) }
            if let plain = entry.plain { object.setString(plain, forType: .string) }
            return object.types.isEmpty ? nil : object
        }
    }
}
struct ShelfGroup: Identifiable, Codable {
    let id: UUID
    var name: String
    var items: [ShelfObject] = []
}

final class FileShelfModel: ObservableObject {
    @Published private(set) var groups: [ShelfGroup]
    @Published private(set) var current: UUID
    @Published private(set) var message = ""
    @Published private(set) var persistent: Bool
    @Published var selectedIDs: Set<String> = []
    @Published private(set) var working = false
    @Published private(set) var failedOCR: [String] = []
    private var retryOCR: (group: UUID, items: [ShelfObject])?
    var onProducedFile: (URL) -> Void = { _ in }
    @Published var confirmDisable = false
    let archiveURL: URL
    private let preferences: UserDefaults
    var routeImages: ([URL]) -> Bool = { _ in false }
    private var floating: NSPanel?
    private var preview: NSPanel?
    private var task: ShelfBatch?
    private let transferFolder = FileManager.default.temporaryDirectory.appendingPathComponent("MacKit-shelf-images-" + UUID().uuidString)
    private var materialized: [String: URL] = [:]
    deinit { try? FileManager.default.removeItem(at: transferFolder) }
    var objects: [ShelfObject] { groups.first { $0.id == current }?.items ?? [] }
    var entries: [ShelfEntry] { objects.compactMap(\.file) }
    var actionItems: [ShelfObject] { selectedIDs.isEmpty ? objects : objects.filter { selectedIDs.contains($0.id) } }
    var currentName: String { groups.first(where: { $0.id == current })?.name ?? "暂存架" }

    init(preferences: UserDefaults = .standard, archiveURL: URL? = nil) {
        self.preferences = preferences
        self.archiveURL = archiveURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacKit/Shelf/collections.plist")
        persistent = preferences.bool(forKey: "restoreShelf")
        let initial = ShelfGroup(id: UUID(), name: "收集箱")
        groups = [initial]
        current = initial.id
        if persistent && FileManager.default.fileExists(atPath: self.archiveURL.path) {
            do {
                let restored = try PropertyListDecoder().decode([ShelfGroup].self, from: Data(contentsOf: self.archiveURL))
                if let first = restored.first {
                    groups = restored
                    let savedID = preferences.string(forKey: "shelfSelection").flatMap(UUID.init(uuidString:))
                    current = restored.first { $0.id == savedID }?.id ?? first.id
                }
            } catch { message = "暂存架存档无法读取：" + error.localizedDescription }
        }
    }
    private func persist() {
        guard persistent else { return }
        do {
            try FileManager.default.createDirectory(at: archiveURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let data = try PropertyListEncoder().encode(groups)
            try data.write(to: archiveURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archiveURL.path)
        } catch { message = "保存暂存架失败：" + error.localizedDescription }
    }
    func setPersistent(_ value: Bool) {
        if !value, FileManager.default.fileExists(atPath: archiveURL.path) {
            do { try FileManager.default.removeItem(at: archiveURL) }
            catch { message = "清除存档失败：" + error.localizedDescription; return }
        }
        persistent = value
        preferences.set(value, forKey: "restoreShelf")
        persist()
    }
    func selectGroup(_ id: UUID) {
        guard groups.contains(where: { $0.id == id }) else { return }
        current = id
        selectedIDs.removeAll()
        preferences.set(id.uuidString, forKey: "shelfSelection")
        message = ""
    }
    func newGroup(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let group = ShelfGroup(id: UUID(), name: name)
        groups.append(group)
        selectGroup(group.id)
        persist()
    }
    func promptNewGroup() {
        let alert = NSAlert()
        alert.messageText = "新建暂存架"
        let field = NSTextField(string: "暂存架 \(groups.count + 1)")
        field.frame.size = CGSize(width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn { newGroup(name: field.stringValue) }
    }
    private func change(_ id: UUID? = nil, _ edit: (inout [ShelfObject]) -> Void) {
        guard let index = groups.firstIndex(where: { $0.id == (id ?? current) }) else { return }
        edit(&groups[index].items)
        persist()
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "加入暂存架"
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func add(_ urls: [URL]) {
        var missing = 0
        let items: [ShelfObject] = urls.compactMap {
            guard $0.isFileURL, let file = ShelfEntry($0.standardizedFileURL) else { missing += 1; return nil }
            return .file(file)
        }
        put(items)
        if missing > 0 { message = "有 \(missing) 项已无法访问。" }
    }
    private func put(_ newItems: [ShelfObject], in group: UUID? = nil) {
        var existingBytes = groups.flatMap(\.items).compactMap(\.clip).reduce(0) { $0 + $1.cost }
        var tooLarge = false
        message = ""
        change(group) { items in
            for item in newItems {
                if let index = items.firstIndex(where: { $0.id == item.id }) {
                    if items[index].file?.stillAtPath == false { items[index] = item }
                } else {
                    existingBytes += item.clip?.cost ?? 0
                    if existingBytes > 64 * 1024 * 1024 { existingBytes -= item.clip?.cost ?? 0; tooLarge = true }
                    else { items.append(item) }
                }
            }
        }
        if tooLarge { message = "暂存内容已达 64 MB，请移除部分图片或拖入文件引用。" }
    }
    @discardableResult
    func receive(_ board: NSPasteboard) -> Bool {
        let items = board.pasteboardItems ?? []
        guard !items.isEmpty, items.count <= 256 else { message = "请每次拖入 1 至 256 项。"; return false }
        var objects: [ShelfObject] = []
        for item in items {
            guard let clip = ClipRecord.read([item], source: "", rich: true) else {
                message = "含有不支持或标记保密的项目，请分开拖入。"
                return false
            }
            if clip.kind == .files { objects.append(contentsOf: clip.files.map(ShelfObject.file)) }
            else { objects.append(.clip(clip)) }
        }
        put(objects)
        return message.isEmpty
    }
    func remove(_ entry: ShelfEntry) { remove(.file(entry)) }
    func remove(_ item: ShelfObject) {
        change { $0.removeAll { $0.id == item.id } }
        selectedIDs.remove(item.id)
    }
    func clear() {
        change { $0.removeAll() }
        selectedIDs.removeAll()
    }
    func move(_ item: ShelfObject, by delta: Int) {
        change { items in
            guard let pos = items.firstIndex(where: { $0.id == item.id }), items.indices.contains(pos + delta) else { return }
            items.swapAt(pos, pos + delta)
        }
    }
    func relocate(_ item: ShelfEntry, to url: URL) -> Bool {
        guard let updated = item.relocated(to: url), !entries.contains(where: { $0.url == url && $0.id != item.id }) else {
            message = "所选文件身份与原件不符，或已在架中。请另选原件。"
            return false
        }
        guard entries.contains(where: { $0.id == item.id }) else { return false }
        change { items in if let i = items.firstIndex(where: { $0.file?.id == item.id }) { items[i] = .file(updated) } }
        selectedIDs.remove(ShelfObject.file(item).id)
        return true
    }
    func promptRelocate(_ item: ShelfEntry) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.prompt = "定位原文件"
        if panel.runModal() == .OK, let url = panel.url { _ = relocate(item, to: url) }
    }
    func fileWriters() -> [NSURL] {
        let files = actionItems.compactMap(\.file)
        let live = files.filter { $0.stillAtPath && !$0.cloudPlaceholder }
        message = live.count == files.count ? "" : "有 \(files.count - live.count) 项已移动、替换或尚未下载，已略过。"
        return live.map { $0.url as NSURL }
    }
    func writers() -> [NSPasteboardWriting] {
        let items = actionItems.compactMap(\.writer)
        message = items.count == actionItems.count ? "" : "已略过移动、替换或尚未下载的项目。"
        return items
    }
    func copyFiles(to board: NSPasteboard = .general) {
        let items = writers()
        guard !items.isEmpty else { return }
        board.clearContents()
        message = board.writeObjects(items) ? "已复制 \(items.count) 项。 " + message : "无法写入剪贴板，请重试。"
    }
    func showFloating() {
        if floating == nil {
            let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 370, height: 350),
                                styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "浮动暂存架"
            panel.isReleasedWhenClosed = false
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: FileShelfPanel(model: self, floating: true).padding(12))
            panel.minSize = CGSize(width: 345, height: 275)
            floating = panel
        }
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main, let panel = floating,
           !panel.isVisible || !NSScreen.screens.contains(where: { $0.frame.intersects(panel.frame) }) {
            panel.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.maxX - panel.frame.width - 20, y: screen.visibleFrame.maxY - 24))
        }
        floating?.orderFrontRegardless()
    }
    func installDropReceiver(on button: NSStatusBarButton) {
        let drop = ShelfDropView(frame: button.bounds)
        drop.model = self
        drop.statusButton = button
        drop.autoresizingMask = [.width, .height]
        button.addSubview(drop)
    }
    func openPreview(_ item: ShelfObject) {
        guard let content = ShelfPreview.content(item) else { message = "请先下载文件或重新定位原件。"; return }
        let panel = preview ?? NSPanel(contentRect: NSRect(x: 0, y: 0, width: 580, height: 400),
                                      styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = item.title
        panel.contentView = content
        panel.isReleasedWhenClosed = false
        if preview == nil { panel.center() }
        preview = panel
        panel.makeKeyAndOrderFront(nil)
    }
    func openImageTools() {
        var files: [URL] = []
        for item in actionItems {
            if let entry = item.file, entry.stillAtPath, !entry.cloudPlaceholder,
               (try? entry.url.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: .image) == true {
                files.append(entry.url)
            } else if let clip = item.clip, clip.kind == .image, let (format, data) = clip.formats.first {
                if let saved = materialized[clip.id], FileManager.default.fileExists(atPath: saved.path) { files.append(saved); continue }
                do {
                    try FileManager.default.createDirectory(at: transferFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    let filename = "暂存图-" + String(clip.id.prefix(12)) + (format == NSPasteboard.PasteboardType.png.rawValue ? ".png" : ".tiff")
                    let url = transferFolder.appendingPathComponent(filename)
                    try data.write(to: url, options: .withoutOverwriting)
                    materialized[clip.id] = url
                    files.append(url)
                } catch { message = "图片交接失败：" + error.localizedDescription; return }
            } else { message = "请仅选中可访问的图片。"; return }
        }
        guard !files.isEmpty else { message = "请先选择图片。"; return }
        message = routeImages(files) ? "已将 \(files.count) 项加入图片队列。" : "图片工具正在处理上一批文件。"
    }
    func zip(to destination: URL) {
        guard !working else { return }
        let files = actionItems.compactMap(\.file)
        guard !files.isEmpty, files.count == actionItems.count, files.allSatisfy({ $0.stillAtPath && !$0.cloudPlaceholder }) else { message = "请选择可访问的本地文件或文件夹。"; return }
        let group = current
        start({ job in
            try job.zip(files, to: destination)
            guard let output = ShelfEntry(destination) else { throw ShelfBatch.failure("无法访问已完成的 ZIP。") }
            return [.file(output)]
        }, completeIn: group)
    }
    func chooseZIP() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = currentName + ".zip"
        if panel.runModal() == .OK, let file = panel.url { zip(to: file) }
    }
    func recognize() { recognize(items: actionItems, group: current) }
    func retryFailedOCR() {
        guard let retryOCR else { return }
        recognize(items: retryOCR.items, group: retryOCR.group)
    }
    private func recognize(items: [ShelfObject], group: UUID) {
        guard !items.isEmpty, !working, groups.contains(where: { $0.id == group }) else { return }
        let job = ShelfBatch()
        task = job
        working = true
        failedOCR = []
        retryOCR = nil
        message = "处理中…"
        BatchScheduler.shared.submit("暂存架识字") {
            var outputs: [ShelfObject] = [], failed: [ShelfObject] = [], reasons: [String] = []
            for (index, item) in items.enumerated() {
                do { try job.check() } catch {
                    failed += items[index...]; reasons.append("其余项目已取消。"); break
                }
                do {
                    let data: Data
                    if let clip = item.clip, clip.kind == .image, let image = clip.formats.values.first { data = image }
                    else if let file = item.file, file.stillAtPath, !file.cloudPlaceholder {
                        let size = try file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard size <= 64 * 1024 * 1024 else { throw ShelfBatch.failure("图片超过 64 MB。") }
                        data = try Data(contentsOf: file.url, options: .mappedIfSafe)
                    } else { throw ShelfBatch.failure("原件不可用。") }
                    guard let text = ClipRecord.text(ClipRecord.imageText(data)) else { throw ShelfBatch.failure("未识别到文字。") }
                    outputs.append(.clip(text))
                } catch { failed.append(item); reasons.append(item.title + " · " + error.localizedDescription) }
            }
            DispatchQueue.main.async {
                self.task = nil; self.working = false
                self.put(outputs,in:group)
                self.failedOCR = reasons
                self.retryOCR = failed.isEmpty ? nil : (group,failed)
                self.message = "已识别 \(outputs.count) 项" + (failed.isEmpty ? "。" : "，\(failed.count) 项可重试。")
            }
        }
    }
    private func start(_ work: @escaping (ShelfBatch) throws -> [ShelfObject], completeIn group: UUID) {
        let job = ShelfBatch()
        task = job
        working = true
        message = "处理中…"
        BatchScheduler.shared.submit("暂存架导出") {
            let result = Result { try work(job) }
            DispatchQueue.main.async {
                self.working = false
                self.task = nil
                switch result {
                case .success(let objects): objects.compactMap(\.file).forEach { self.onProducedFile($0.url) }; self.put(objects, in: group); self.message = "已将 \(objects.count) 项结果放入原暂存架。"
                case .failure(let error): self.message = error.localizedDescription
                }
            }
        }
    }
    func cancel() { task?.cancel() }
}
