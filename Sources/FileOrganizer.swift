import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Darwin

enum PathFormat: String, CaseIterable {
    case absolute = "完整路径", name = "文件名", relative = "相对路径", shell = "Shell 参数"
    func string(_ url: URL, relativeTo directory: URL?) -> String? {
        switch self {
        case .absolute: return url.path
        case .name: return url.lastPathComponent
        case .shell: return "'" + url.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        case .relative:
            guard let directory else { return nil }
            let lhs = directory.standardizedFileURL.pathComponents
            let rhs = url.standardizedFileURL.pathComponents
            var shared = 0
            while shared < min(lhs.count, rhs.count), lhs[shared] == rhs[shared] { shared += 1 }
            let result = (Array(repeating: "..", count: lhs.count - shared) + Array(rhs.dropFirst(shared))).joined(separator: "/")
            return result.isEmpty ? "." : result
        }
    }
}
struct FileMovePlan: Identifiable {
    let file: ShelfEntry
    let destination: URL
    var problem: String?
    var id: String { file.id }
}
struct FileMoveReceipt: Identifiable {
    let source: URL
    let output: ShelfEntry
    var id: String { output.id }
}

enum FileOrganization {
    static func error(_ message: String) -> NSError {
        NSError(domain: "MacKit.FileOrganizer", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    static func plan(_ entries: [ShelfEntry], destination: URL?, find: String, replace: String,
                     prefix: String, suffix: String, number: Bool) -> [FileMovePlan] {
        let inputs = Set(entries.map { $0.url.standardizedFileURL.path })
        var plans: [FileMovePlan] = []
        var byTarget: [String: [Int]] = [:]
        for (index, file) in entries.enumerated() {
            let original = file.url
            let fileName = original.lastPathComponent as NSString
            let ext = fileName.pathExtension
            let stem = fileName.deletingPathExtension
            let rename = prefix + (number ? String(format: "%03d-", index + 1) : "")
                + (find.isEmpty ? stem : stem.replacingOccurrences(of: find, with: replace)) + suffix
            let name = rename + (ext.isEmpty ? "" : "." + ext)
            let parent = destination ?? original.deletingLastPathComponent()
            let to = parent.appendingPathComponent(name).standardizedFileURL
            var issue: String?
            if !file.stillAtPath || file.cloudPlaceholder { issue = "原件已移动、替换或尚未下载" }
            else if rename.isEmpty || name == "." || name == ".." || name.contains("/") || name.utf8.contains(0) || name.utf8.count > 255 { issue = "名称无效或过长" }
            else if !FileManager.default.isWritableFile(atPath: parent.path) { issue = "目标目录不可写" }
            else if original.standardizedFileURL.path == to.path { issue = "名称和位置没有变化" }
            else if parent.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(with: original.resolvingSymlinksInPath().standardizedFileURL.pathComponents) { issue = "目标位于原目录内部" }
            else if inputs.contains(where: { $0 != original.path && original.path.hasPrefix($0 + "/") }) { issue = "同时选择了上级目录及其子项" }
            else if exists(to), !caseOnly(file, dest: to) { issue = "目标已存在" }
            let isCaseSensitive = (try? parent.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false
            let key = isCaseSensitive ? to.path : to.path.precomposedStringWithCanonicalMapping.lowercased()
            byTarget[key, default: []].append(index)
            plans.append(FileMovePlan(file: file, destination: to, problem: issue))
        }
        for indices in byTarget.values where indices.count > 1 {
            for index in indices { plans[index].problem = "本批有相同的目标名称" }
        }
        return plans
    }
    static func exists(_ file: URL) -> Bool { var info = stat(); return lstat(file.path, &info) == 0 }
    private static func caseOnly(_ entry: ShelfEntry, dest: URL) -> Bool {
        let source = entry.url.standardizedFileURL.path
        guard source != dest.path, source.compare(dest.path, options: [.caseInsensitive]) == .orderedSame,
              let other = entry.relocated(to: dest) else { return false }
        // Hard-linked case variants on a case-sensitive volume are distinct directory entries.
        return (try? other.url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) == false
    }
    static func move(_ entry: ShelfEntry, to destination: URL, forceCopy: Bool = false,
                     trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> FileMoveReceipt {
        let fm = FileManager.default
        let source = entry.url
        guard entry.stillAtPath, !entry.cloudPlaceholder else { throw error("源文件身份已变化或尚未下载。") }
        guard source.standardizedFileURL.path != destination.standardizedFileURL.path else { throw error("目标未改变。") }
        if caseOnly(entry, dest: destination) {
            let staging = source.deletingLastPathComponent().appendingPathComponent(".mackit-case-" + UUID().uuidString)
            guard renamex_np(source.path, staging.path, UInt32(RENAME_EXCL)) == 0 else { throw error("无法为大小写重命名暂存原件。") }
            if renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) != 0 {
                if renamex_np(staging.path, source.path, UInt32(RENAME_EXCL)) == 0 { throw error("目标已占用，已恢复原件。") }
                throw error("原位置在操作期间被占用。原件位于 " + staging.path)
            }
        } else if forceCopy || renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) != 0 {
            let code = errno
            if !forceCopy, code != EXDEV { throw error(code == EEXIST ? "目标已存在，原件保留。" : String(cString: strerror(code))) }
            guard !exists(destination) else { throw error("目标已存在。") }
            let temporary = destination.deletingLastPathComponent().appendingPathComponent(".mackit-move-" + UUID().uuidString)
            defer { try? fm.removeItem(at: temporary) }
            try fm.copyItem(at: source, to: temporary)
            guard entry.stillAtPath, fm.contentsEqual(atPath: source.path, andPath: temporary.path) else { throw error("副本内容未通过核对，已保留原件。") }
            guard renamex_np(temporary.path, destination.path, UInt32(RENAME_EXCL)) == 0 else { throw error("目标被占用或无法写入，已保留原件。") }
            guard entry.stillAtPath, fm.contentsEqual(atPath: source.path, andPath: destination.path) else {
                throw error("原件已变化，保留两份。副本位于 " + destination.path)
            }
            do { try trash(source) }
            catch { throw Self.error("副本已核对，原件无法移至废纸篓。已保留两份，副本位于 " + destination.path) }
        }
        guard let output = ShelfEntry(destination) else { throw error("操作结束，但无法定位目标 " + destination.path) }
        return FileMoveReceipt(source: source, output: output)
    }
}

final class FileOrganizer: ObservableObject {
    @Published private(set) var inputs: [ShelfEntry] = []
    @Published var pathFormat: PathFormat = .absolute
    @Published var base: URL?
    @Published var moveFolder: URL?
    @Published var pattern = ""
    @Published var replacement = ""
    @Published var prefix = ""
    @Published var suffix = ""
    @Published var numbered = false
    @Published private(set) var busy = false
    @Published private(set) var failedPlans: [FileMovePlan] = []
    private var failedUndo = false
    private var cancellation: BatchCancellation?
    func cancel() { cancellation?.cancel() }
    func retry() { execute(failedPlans, undo: failedUndo, retrying: true) }
    @Published private(set) var feedback = ""
    @Published private(set) var outcomes: [String] = []
    @Published private(set) var undoable: [FileMoveReceipt] = []
    var plans: [FileMovePlan] { FileOrganization.plan(inputs, destination: moveFolder, find: pattern, replace: replacement, prefix: prefix, suffix: suffix, number: numbered) }

    func load(_ urls: [URL]) {
        guard !busy else { return }
        var seen = Set<String>()
        inputs = urls.filter(\.isFileURL).map(\.standardizedFileURL).filter { seen.insert($0.path).inserted }.compactMap(ShelfEntry.init)
        base = inputs.first?.url.deletingLastPathComponent()
        moveFolder = nil
        pattern = ""; replacement = ""; prefix = ""; suffix = ""; numbered = false
        feedback = inputs.count == urls.count ? "" : "已略过无法访问或重复的项目。"
        outcomes = []
        failedPlans = []
    }
    func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.allowsMultipleSelection = true
        if p.runModal() == .OK { load(p.urls) }
    }
    func folder(relative: Bool) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = relative ? "设为相对路径起点" : "选择移动目标"
        if p.runModal() == .OK { if relative { base = p.url } else { moveFolder = p.url } }
    }
    func copyPath(to board: NSPasteboard = .general) {
        guard !inputs.isEmpty, inputs.allSatisfy(\.stillAtPath) else { feedback = "原件已变化，请重新选择。"; return }
        let paths = inputs.compactMap { pathFormat.string($0.url, relativeTo: base) }
        guard paths.count == inputs.count else { feedback = "请先选择相对路径起点。"; return }
        board.clearContents()
        feedback = board.setString(paths.joined(separator: "\n"), forType: .string) ? "已复制 \(paths.count) 项。" : "写入剪贴板失败。"
    }
    func openIn(_ appURL: URL, directoryOnly: Bool) {
        guard !inputs.isEmpty, inputs.allSatisfy(\.stillAtPath) else { feedback = "原件已变化，请重新选择。"; return }
        var seen = Set<String>()
        let urls = inputs.map { entry -> URL in
            guard directoryOnly && (try? entry.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else { return entry.url }
            return entry.url.deletingLastPathComponent()
        }.filter { seen.insert($0.path).inserted }
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: .init()) { _, error in
            DispatchQueue.main.async { self.feedback = error?.localizedDescription ?? "已将选项交给 " + appURL.deletingPathExtension().lastPathComponent }
        }
    }
    func terminal() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { feedback = "未找到终端应用。"; return }
        openIn(app, directoryOnly: true)
    }
    func editor() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.applicationBundle]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.prompt = "用这个编辑器打开"
        if p.runModal() == .OK, let app = p.url { openIn(app, directoryOnly: false) }
    }
    func confirmMove() {
        let preview = plans
        guard !busy, !preview.isEmpty, preview.allSatisfy({ $0.problem == nil }) else { return }
        let alert = NSAlert()
        alert.messageText = "应用预览中的 \(preview.count) 项改动？"
        alert.informativeText = "跨卷移动会先核对副本，再将原件移至废纸篓。"
        alert.addButton(withTitle: "应用改动")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { execute(preview) }
    }
    func execute(_ plans: [FileMovePlan], undo: Bool = false, retrying: Bool = false) {
        guard !busy, !plans.isEmpty, plans.allSatisfy({ $0.problem == nil }) else { return }
        busy = true
        outcomes = []
        let token = BatchCancellation()
        cancellation = token
        BatchScheduler.shared.submit(undo ? "撤销文件操作" : "移动或重命名") {
            var results: [FileMoveReceipt] = [], lines: [String] = [], failed: [FileMovePlan] = []
            for plan in plans {
                do {
                    try token.check()
                    results.append(try FileOrganization.move(plan.file, to: plan.destination))
                    lines.append(plan.file.url.lastPathComponent + " → " + plan.destination.path)
                } catch { failed.append(plan); lines.append(plan.file.url.lastPathComponent + " · " + error.localizedDescription) }
            }
            DispatchQueue.main.async {
                self.busy = false
                self.cancellation = nil; self.failedPlans = failed; self.failedUndo = undo
                self.outcomes = lines
                if undo {
                    let done = Set(results.map { $0.source.path })
                    self.undoable.removeAll { done.contains($0.output.url.path) }
                } else if !results.isEmpty { self.undoable = retrying ? self.undoable + results : results }
                let replacements = Dictionary(results.map { ($0.source.path, $0.output) }, uniquingKeysWith: { first, _ in first })
                self.inputs = self.inputs.map { replacements[$0.id] ?? $0 }
                self.feedback = "\(undo ? "已撤销" : "已处理") \(results.count)/\(plans.count) 项。"
            }
        }
    }
    func undo() {
        execute(undoable.reversed().map { FileMovePlan(file: $0.output, destination: $0.source) }, undo: true)
    }
}

struct FileOrganizerPanel: View {
    @ObservedObject var model: FileOrganizer
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("文件操作").font(.headline)
                Spacer()
                Button("选择文件或目录…") { model.choose() }
            }
            if !model.inputs.isEmpty {
                HStack {
                    Picker("路径格式", selection: $model.pathFormat) {
                        ForEach(PathFormat.allCases, id: \.self) { fmt in Text(fmt.rawValue).tag(fmt) }
                    }.labelsHidden().fixedSize()
                    Button("复制") { model.copyPath() }
                    if model.pathFormat == .relative { Button("选起点…") { model.folder(relative: true) } }
                    Spacer()
                    Menu("打开方式") {
                        Button("在此打开终端") { model.terminal() }
                        Button("选择编辑器…") { model.editor() }
                    }.fixedSize()
                }
                HStack {
                    TextField("查找名称", text: $model.pattern)
                    TextField("替换为", text: $model.replacement)
                    TextField("前缀", text: $model.prefix)
                    TextField("后缀", text: $model.suffix)
                    Toggle("编号", isOn: $model.numbered)
                }.textFieldStyle(.roundedBorder)
                HStack {
                    Button("移动到…") { model.folder(relative: false) }
                    Text(model.moveFolder?.path ?? "保留所在目录").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if model.moveFolder != nil { Button("清除目标") { model.moveFolder = nil } }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(model.plans) { plan in
                            Text(plan.file.url.lastPathComponent + " → " + plan.destination.lastPathComponent + (plan.problem.map { " · " + $0 } ?? ""))
                                .font(.caption).textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 110)
                Button("应用预览中的改动…") { model.confirmMove() }.disabled(model.plans.contains { $0.problem != nil })
            }
            if !model.undoable.isEmpty { Button("撤销上次成功的 \(model.undoable.count) 项") { model.undo() } }
            if !model.failedPlans.isEmpty { Button("仅重试失败项") { model.retry() } }
            if !model.feedback.isEmpty { Text(model.feedback).font(.caption) }
            ForEach(Array(model.outcomes.enumerated()), id: \.offset) { result in Text(result.element).font(.caption).textSelection(.enabled) }
        }.disabled(model.busy)
        if model.busy { Button("完成当前文件后取消") { model.cancel() } }
    }
}
