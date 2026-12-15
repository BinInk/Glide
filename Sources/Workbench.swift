import AppKit
import SwiftUI
import FinderSync
import UniformTypeIdentifiers
import Vision

final class Workbench: ObservableObject {
    let annotation: AnnotationModel
    let shots: ScreenshotSession
    private var preparingConversion = false
    @Published private(set) var screenshotSave: Progress?
    var screenAccessCheck: () -> Bool = { CGPreflightScreenCaptureAccess() }
    var screenAccessRequest: () -> Bool = { CGRequestScreenCaptureAccess() }
    private(set) var pendingCapture: (mode: Capture, scope: CaptureScope, delay: Int)?

    let meetings = MeetingCenter()
    let routines: RoutineCenter
    let content = ContentDesk()
    lazy var clipBatch = ClipImageBatch(bench:self)
    var selectionForText: (String) -> Void = { _ in }
    let uploads: UploadDock
    let finderSearch = LibrarySearch()
    var presentSelection: () -> Void = {}
    var showTasks: () -> Void = {}
    let shortcuts: ShortcutSettings
    let channels: AIChannelsModel
    var openAnnotation: (() -> Void)?
    var openQuickAnnotation: ((ScreenRegion) -> Void)?
    var prepareCaptureTarget: () -> Void = {}
    var beginQuickRecording: ((ScreenRegion) -> Void)?
    private var quickAnnotationRegion: ScreenRegion?
    var editorIsVisible: () -> Bool = { false }
    var pickHistory: (NSRunningApplication?) -> Void = { _ in }
    private var paletteTarget: NSRunningApplication?
    @Published private(set) var guideEvidence: Set<Int>
    var guideCaptureRequested = false
    private var practicing = false
    @Published var guideStep: Int? {
        didSet {
            if let guideStep { preferences.set(guideStep, forKey: "guideProgress") }
            else { preferences.removeObject(forKey: "guideProgress") }
        }
    }
    @Published var accessibilityAllowed = false
    @Published var autoPaste: Bool { didSet { preferences.set(autoPaste, forKey: "autoPaste") } }
    @Published var annotateByDefault: Bool { didSet { preferences.set(annotateByDefault, forKey: "annotateByDefault") } }
    var needsGuide: Bool { !preferences.bool(forKey: "didFinishGuide") }
    let templateLibrary: TemplateLibrary
    @Published var templateDirectory: URL?
    @Published private(set) var results: [ShelfEntry] = []
    func noteResult(_ file: URL) {
        guard let entry = ShelfEntry(file) else { return }
        results.removeAll { $0.url == file }
        results.insert(entry, at: 0)
        results = Array(results.prefix(24))
    }
    let fileOrganizer = FileOrganizer()
    let today: TodayBook
    var showJot: (DayItem?,Date)->Void = { _,_ in }
    var closeUtilitySearch: ()->Void = {}
    @Published var floatingSearch = false
    let shelf: FileShelfModel
    let recorder: ScreenRecorder
    let images = ImageToolsModel()
    let reader: MarkdownToolsModel
    let workflow = ScreenshotWorkflow()
    let utilities = DeskUtilities()
    let textTools = TextToolsModel()
    @Published private(set) var pinnedCommands: [String]
    @Published private(set) var recentCommands: [String]
    @Published var shortcutCard = false
    @Published var commandOpen = false { didSet { if !commandOpen { finderSearch.reset(); closeUtilitySearch() } } }
    func recordCommand(_ command: ToolCommand) {
        recentCommands.removeAll { $0 == command.rawValue }
        recentCommands.insert(command.rawValue, at: 0)
        recentCommands = Array(recentCommands.prefix(8))
        preferences.set(recentCommands, forKey: "recentTools")
    }
    func replacePins(with pins: [String]) {
        var seen = Set<String>()
        pinnedCommands = pins.filter { ToolCommand(rawValue: $0) != nil && seen.insert($0).inserted }
        preferences.set(pinnedCommands, forKey: "pinnedTools")
    }
    func toggleCommand(_ command: ToolCommand) {
        if pinnedCommands.contains(command.rawValue) { pinnedCommands.removeAll { $0 == command.rawValue } }
        else { pinnedCommands.append(command.rawValue) }
        preferences.set(pinnedCommands, forKey: "pinnedTools")
    }
    var searchResults: [ToolCommand] {
        guard commandQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return ToolCommand.matching(commandQuery) }
        var seen = Set<ToolCommand>()
        return ((pinnedCommands + recentCommands).compactMap(ToolCommand.init(rawValue:)) + ToolCommand.allCases).filter { seen.insert($0).inserted }
    }
    @Published var commandQuery = "" { didSet { if commandOpen { finderSearch.lookup(commandQuery, in:self) } } }
    @Published var commandIndex = 0
    @Published var query = ""
    @Published var selection: String?
    @Published var clearPrompt = false
    @Published var page: Page = .home
    @Published var history = History()
    @Published var confirmDisablePersistence = false
    @Published private(set) var persistentHistory: Bool
    @Published private(set) var clipLimits: ClipLimits
    @Published var richHistory: Bool { didSet { preferences.set(richHistory, forKey: "clipRich") } }
    @Published private(set) var excludedSources: [String]
    @Published private(set) var skipNextCopy = false
    @Published var clipType: ClipKind?
    @Published var clipDays: Int = 0
    @Published var clipSource = ""
    let archive: ClipboardArchiveWriter
    private var nextCleanup = Date.distantPast
    private var clipboardActivationObserver: NSObjectProtocol?
    private var lastClipboardFront = ""
    private var ocrBusy = false
    private var pendingOCR: [(String, Date)] = []
    @Published var favoritesOnly = false
    @Published private(set) var favorites: [String]
    @Published private(set) var snippetLabels: [String: SnippetLabel] = [:]
    @Published var snippetGroup = ""
    @Published private(set) var queueIDs: [String] = []
    @Published var recording: Bool {
        didSet {
            guard oldValue != recording else { return }
            lastChange = board.changeCount
            if started { scheduleHistoryPoll() }
            preferences.set(recording, forKey: "recordHistory")
        }
    }
    @Published var status = ""
    @Published var busy = false
    private var pendingScroll = false
    @Published var captureNeedsPermission = false
    var notify: (String) -> Void = { _ in }
    @Published var finderEnabled = false
    @Published var shortcutsUnavailable: [String] = []
    var show: (Page) -> Void = { _ in }
    var dismiss: () -> Void = {}
    @Published var directTranslation: Bool {
        didSet { preferences.set(directTranslation,forKey:"localTranslationOnSelection") }
    }
    private let preferences: UserDefaults
    let board: NSPasteboard
    private var lastChange: Int
    private var started = false
    init(board: NSPasteboard = .general, preferences: UserDefaults = .standard, recorder: ScreenRecorder = ScreenRecorder(), clipboardStore: URL? = nil) {
        self.directTranslation = preferences.bool(forKey:"localTranslationOnSelection")
        self.today = TodayBook(preferences:preferences)
        self.routines = RoutineCenter(preferences:preferences,board:board)
        self.uploads = UploadDock(preferences:preferences)
        self.guideEvidence = Set(preferences.array(forKey: "guideEvidence") as? [Int] ?? [])
        self.shots = ScreenshotSession(preferences:preferences)
        self.reader = MarkdownToolsModel(preferences: preferences)
        self.annotation = AnnotationModel(preferences: preferences)
        self.pinnedCommands = preferences.stringArray(forKey: "pinnedTools") ?? []
        self.recentCommands = preferences.stringArray(forKey: "recentTools") ?? []
        self.templateLibrary = TemplateLibrary(preferences)
        self.shelf = FileShelfModel(preferences: preferences)
        self.recorder = recorder
        self.preferences = preferences
        self.shortcuts = ShortcutSettings(preferences: preferences)
        self.channels = AIChannelsModel(preferences: preferences, board: board)
        self.autoPaste = preferences.object(forKey: "autoPaste") as? Bool ?? true
        self.annotateByDefault = preferences.object(forKey: "annotateByDefault") as? Bool ?? true
        self.recording = preferences.bool(forKey: "recordHistory")
        self.persistentHistory = preferences.bool(forKey: "clipPersistence")
        self.richHistory = preferences.object(forKey: "clipRich") as? Bool ?? !preferences.bool(forKey: "recordHistory")
        let limits = ClipLimits(days: max(1, min(365, preferences.object(forKey: "clipDaysLimit") as? Int ?? 30)),
                                count: max(1, min(10000, preferences.object(forKey: "clipCountLimit") as? Int ?? 100)),
                                megabytes: max(1, min(256, preferences.object(forKey: "clipBytesLimit") as? Int ?? 32)))
        self.clipLimits = limits
        self.excludedSources = preferences.stringArray(forKey: "clipExcludedApps") ?? []
        let store = clipboardStore ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacKit/Clipboard/history.sqlite3")
        self.archive = ClipboardArchiveWriter(url: store)
        self.favorites = preferences.stringArray(forKey: "savedClips") ?? []
        if let data = preferences.data(forKey: "snippetLabels"),
           let labels = try? PropertyListDecoder().decode([String: SnippetLabel].self, from: data) { snippetLabels = labels }
        self.board = board
        self.lastChange = board.changeCount
        recorder.screenAccessCheck = { [weak self] in self?.screenAccessCheck() ?? false }
        recorder.configureScreenAccess = { [weak self] in self?.configureScreenAccess() }
        routines.availableModels = { [weak self] in self?.channels.links.map { ($0.id,$0.title) } ?? [] }
        routines.activateModel = { [weak self] id in
            guard let self, !self.channels.working,
                  let link = self.channels.links.first(where:{ $0.id == id }) else { return false }
            self.channels.switchTo(link)
            return self.channels.activeOptionID == id
        }
        routines.focusMinutes = { [weak self] minutes in
            guard let self else { return }
            self.utilities.minutes = minutes
            self.utilities.startTimer(keepAwake:false)
        }
        if persistentHistory {
            do { history = try archive.load(limits: limits) }
            catch { status = error.localizedDescription }
        }
        shelf.routeImages = { [weak self] urls in
            guard let self, !self.images.working else { return false }
            self.images.add(urls)
            self.show(.images)
            return true
        }
        archive.onError = { [weak self] message in self?.status = "历史保存失败：" + message }
        // Preserve an upgraded user's previous choice to record text only.
        preferences.set(richHistory, forKey: "clipRich")
        annotation.onOutput = { [weak self] data in self?.shots.remember(data) }
        annotation.onDualSave = { [weak self] url in self?.noteSavedScreenshot(url) }
        annotation.onDualReceipt = { [weak self] message in self?.notify(message) }
        annotation.onPin = { [weak self] data in self?.shots.pin.show(data) }
        annotation.onOCR = { [weak self] data in self?.recognizeScreenshot(data,requiredCanvas:self?.annotation.canvasRevision) }
        annotation.onConvert = { [weak self] data in self?.convertScreenshot(data,requiredCanvas:self?.annotation.canvasRevision) }
        shots.composer.onExport = { [weak self] data in
            guard let self, self.annotation.confirmReplacement(), self.annotation.load(data) else { return false }
            self.shots.remember(data)
            self.show(.shots)
            return true
        }
        shots.pin.receipt = { [weak self] message in self?.notify(message) }
    }
    private var timer: Timer?
    func toggleFavorite(_ value: String) {
        if favorites.contains(value) {
            favorites.removeAll { $0 == value }
            if let id = ClipRecord.text(value)?.id { snippetLabels.removeValue(forKey: id); saveSnippetLabels() }
        }
        else {
            guard favorites.count < 100 else { status = "最多可收藏 100 条文本，请先移除一条。"; return }
            favorites.insert(value, at: 0)
        }
        preferences.set(favorites, forKey: "savedClips")
    }
    private func saveSnippetLabels() { preferences.set(try? PropertyListEncoder().encode(snippetLabels), forKey: "snippetLabels") }
    func editSnippet(_ raw: String) {
        guard let id = ClipRecord.text(raw)?.id, let result = SnippetTemplate.edit(text: raw, label: snippetLabels[id]) else { return }
        _ = saveSnippet(original: raw, text: result.0, label: result.1)
    }
    @discardableResult
    func saveSnippet(original: String, text: String, label: SnippetLabel) -> Bool {
        guard let record = ClipRecord.text(text), !label.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { status = "请填写名称和正文，正文上限为 64 KB。"; return false }
        if original != text && favorites.contains(text) { status = "已有相同正文的片段，请编辑对应星标。"; return false }
        if !favorites.contains(original) && favorites.count >= 100 { status = "星标已满，请先移除一项。"; return false }
        if let old = ClipRecord.text(original)?.id { snippetLabels.removeValue(forKey: old) }
        favorites.removeAll { $0 == original || $0 == text }
        favorites.insert(text, at: 0)
        snippetLabels[record.id] = SnippetLabel(name: String(label.name.prefix(80)), group: String(label.group.prefix(80)))
        preferences.set(favorites, forKey: "savedClips")
        saveSnippetLabels()
        return true
    }
    func prepareSnippet(_ entry: ClipRecord) -> ClipRecord? {
        guard let label = snippetLabels[entry.id], let raw = entry.plain else { return entry }
        return SnippetTemplate.prompt(raw, name: label.name).flatMap { ClipRecord.text($0) }
    }
    var queuedRecords: [ClipRecord] {
        let ids = Set(queueIDs)
        guard !ids.isEmpty else { return [] }
        let existing = Dictionary((history.records + favoriteRecords).filter { ids.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return queueIDs.compactMap { existing[$0] }
    }
    func addToQueue(_ entry: ClipRecord) {
        queueIDs = queuedRecords.map(\.id)
        guard !queueIDs.contains(entry.id) else { status = "已在队列中。"; return }
        queueIDs.append(entry.id)
        status = "已加入队列第 \(queueIDs.count) 项。"
    }
    func consumeQueue(_ id: String) { queueIDs.removeAll { $0 == id } }
    func cancelQueue() { queueIDs.removeAll() }
    func mergeQueue() {
        let entries = queuedRecords
        guard !entries.isEmpty, entries.allSatisfy({ $0.plain != nil }) else { status = "合并复制需要每项均包含纯文本。"; return }
        copy(entries.compactMap(\.plain).joined(separator: "\n"), returnToApp: false)
    }
    func openCommands(returnTo target: NSRunningApplication? = nil) {
        shortcuts.stopListening()
        paletteTarget = target
        commandQuery = ""
        commandIndex = 0
        commandOpen = true
    }
    func copyCalculation() {
        guard commandOpen, let result = QuickCalculation.parse(commandQuery) else { return }
        let target = paletteTarget
        paletteTarget = nil
        commandOpen = false
        copy(result.value,returnToApp:target?.isTerminated == false)
        notify(status)
    }
    var matchingModels: [AIModelLink] {
        var query = commandQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let explicit = query.lowercased().hasPrefix("ai ") || query.hasPrefix("切换 ")
        if explicit { query = String(query.dropFirst(3)) }
        guard explicit || (query.count >= 2 && query.lowercased() != "ai" && ToolCommand.matching(query).isEmpty) else { return [] }
        return Array(channels.links.filter { $0.matches(query) }.prefix(12))
    }
    func chooseFromSearch(_ link: AIModelLink) {
        guard channels.links.contains(where: { $0.id == link.id && $0.option == link.option }) else { return }
        let back = paletteTarget
        paletteTarget = nil
        commandOpen = false
        channels.switchTo(link)
        if let back, !back.isTerminated { dismiss() }
        notify("当前模型 · " + link.title)
    }
    func recoverLastCapture() {
        let target = commandOpen ? paletteTarget : nil
        paletteTarget = nil
        commandOpen = false
        guard copyScreenshot(id: shots.recent.first?.id, feedback: true) else { return }
        if let target, !target.isTerminated { dismiss() }
    }
    func pickFromSearch() {
        let target = paletteTarget
        paletteTarget = nil
        pickHistory(target)
    }
    func start() {
        guard !started else { return }
        started = true
        finderEnabled = FIFinderSyncController.isExtensionEnabled
        lastClipboardFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        clipboardActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let current = app?.bundleIdentifier ?? ""
            // The previous app may have copied after our last poll. When crossing an exclusion
            // boundary, drop any intervening revision whose provenance is ambiguous.
            if self.board.changeCount != self.lastChange,
               self.excludedSources.contains(self.lastClipboardFront) || self.excludedSources.contains(current) {
                self.lastChange = self.board.changeCount
                self.skipNextCopy = false
            }
            self.lastClipboardFront = current
        }
        pendingOCR = history.records.filter { $0.kind == .image && !$0.indexed }.map { ($0.id, $0.created) }
        indexNextImage()
        scheduleHistoryPoll()
    }
    private func scheduleHistoryPoll() {
        timer?.invalidate()
        timer = nil
        guard recording || persistentHistory else { return }
        let poll = Timer(timeInterval: recording ? 0.4 : 60, repeats: true) { [weak self] _ in self?.refreshHistory() }
        poll.tolerance = 0.08
        RunLoop.main.add(poll, forMode: .common)
        timer = poll
    }
    deinit {
        timer?.invalidate()
        if let clipboardActivationObserver { NSWorkspace.shared.notificationCenter.removeObserver(clipboardActivationObserver) }
    }
    var favoriteRecords: [ClipRecord] { favorites.compactMap { ClipRecord.text($0) } }
    func clipRows(starred: Bool, query: String) -> [ClipRecord] {
        let records = starred ? favoriteRecords : history.records
        let cutoff = Date().addingTimeInterval(-86400 * Double(clipDays))
        return records.filter {
            (!starred || snippetGroup.isEmpty || (snippetLabels[$0.id]?.group ?? "未分组") == snippetGroup) && (starred || (clipType == nil || $0.kind == clipType) && (clipDays == 0 || $0.created >= cutoff) &&
             (clipSource.isEmpty || $0.source == clipSource)) && ($0.matches(query) || starred && !query.isEmpty && (snippetLabels[$0.id]?.name.localizedCaseInsensitiveContains(query) == true || snippetLabels[$0.id]?.group.localizedCaseInsensitiveContains(query) == true))
        }
    }
    func flushClipboardHistory() { archive.flush() }
    private func archiveChanges(_ added: [ClipRecord], removing: [String]) {
        if persistentHistory { archive.enqueue(added, remove: removing) }
    }
    private func removeArchivedClips(_ ids: [String]) -> Bool {
        guard persistentHistory else { return true }
        do { try archive.remove(ids); return true }
        catch { status = error.localizedDescription; return false }
    }
    func setPersistence(_ enabled: Bool) {
        guard enabled != persistentHistory else { return }
        do {
            if enabled {
                try archive.erase()
                archive.enqueue(history.records, remove: [])
            } else { try archive.erase() }
            persistentHistory = enabled
            preferences.set(enabled, forKey: "clipPersistence")
            if started { scheduleHistoryPoll() }
            status = enabled ? "历史将按保留设置存放在本机。" : "已删除磁盘历史，当前列表保留在内存中。"
        } catch { status = error.localizedDescription }
    }
    func setClipLimits(_ value: ClipLimits) {
        clipLimits = value
        preferences.set(value.count, forKey: "clipCountLimit")
        preferences.set(value.days, forKey: "clipDaysLimit")
        preferences.set(value.megabytes, forKey: "clipBytesLimit")
        let removed = history.trim(value)
        archiveChanges([], removing: removed)
    }
    func excludeApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "排除这个应用"
        if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier { setExcluded(id, excluded: true) }
    }
    func setExcluded(_ bundle: String, excluded: Bool) {
        guard !bundle.isEmpty else { return }
        excludedSources.removeAll { $0 == bundle }
        if excluded { excludedSources.append(bundle) }
        preferences.set(excludedSources, forKey: "clipExcludedApps")
    }
    func ignoreNextCopy() {
        refreshHistory()
        skipNextCopy.toggle()
    }
    func clearClips() {
        let ids = history.records.map(\.id)
        guard removeArchivedClips(ids) else { return }
        history = History()
        pendingOCR.removeAll()
        selection = nil
        clipSource = ""
    }
    func deleteClip(_ id: String) {
        guard removeArchivedClips([id]) else { return }
        history.remove(id)
        if selection == id { selection = nil }
    }
    func refreshHistory(source fallback: String? = nil) {
        if Date() >= nextCleanup {
            let removed = history.trim(clipLimits)
            archiveChanges([], removing: removed)
            nextCleanup = Date().addingTimeInterval(60)
        }
        guard recording else { return }
        let revision = board.changeCount
        guard revision != lastChange else { return }
        let front = fallback ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let writers = (board.pasteboardItems ?? []).compactMap { $0.string(forType: .init("org.nspasteboard.source")) }
        let declared = writers.first(where: { !$0.isEmpty })
        let writer = declared ?? (fallback == nil && front == Bundle.main.bundleIdentifier ? "" : front)
        let excluded = excludedSources.contains(front) || writers.contains(where: excludedSources.contains)
        let record = excluded || skipNextCopy ? nil : ClipRecord.read(board, source: writer, rich: richHistory)
        guard board.changeCount == revision else { return }
        lastChange = revision
        skipNextCopy = false
        if var record {
            record.inferredSource = declared == nil && fallback == nil
            storeClip(record)
        }
    }
    private func storeClip(_ incoming: ClipRecord) {
        var record = incoming
        // A duplicate PNG has the same content hash. Keep text searchable even when
        // the same screenshot is copied again from the menu under a new source.
        if record.kind == .image, let known = history.records.first(where: { $0.id == incoming.id && $0.indexed }) {
            record.recognized = known.recognized
            record.indexed = true
        }
        let removed = history.insert(record, limits: clipLimits)
        archiveChanges([record], removing: removed)
        if record.kind == .image, !record.indexed, !removed.contains(record.id) {
            pendingOCR.removeAll { $0.0 == record.id || removed.contains($0.0) }
            pendingOCR.append((record.id, record.created))
            indexNextImage()
        }
    }
    private func indexNextImage() {
        guard !ocrBusy else { return }
        while let next = pendingOCR.first {
            pendingOCR.removeFirst()
            guard let record = history.records.first(where: { $0.id == next.0 && $0.created == next.1 }),
                  let data = record.formats.values.first else { continue }
            ocrBusy = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let text = ClipRecord.imageText(data)
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let item = self.history.index(text, id: next.0, created: next.1) {
                        let removed = self.history.trim(self.clipLimits)
                        self.archiveChanges([item], removing: removed)
                    }
                    self.ocrBusy = false
                    self.indexNextImage()
                }
            }
            break
        }
    }
    @discardableResult
    func restoreClip(_ entry: ClipRecord, plainOnly: Bool = false, returnToApp: Bool = false) -> Bool {
        guard entry.restore(to: board, plainOnly: plainOnly) else {
            status = entry.kind == .files ? "文件已移动、替换或无法访问，请重新从 Finder 复制。" : "无法以所选格式取回这条记录。"
            return false
        }
        lastChange = board.changeCount
        status = "已复制，可按 ⌘V 粘贴"
        if returnToApp { dismiss() }
        return true
    }
    func copy(_ text: String, returnToApp: Bool) {
        board.clearContents()
        if board.setString(text, forType: .string) {
            status = "已复制，可按 ⌘V 粘贴"
            refreshHistory(source: Bundle.main.bundleIdentifier ?? "local.mackit")
            if returnToApp { dismiss() }
        } else { status = "写入剪贴板失败，请重试" }
    }
    func newFile(_ template: Template, directory: URL? = nil, fromFinder: Bool = false) {
        createFile(name: template.name, ext: template.rawValue, directory: directory ?? templateDirectory,
                   fromFinder: fromFinder || templateDirectory != nil, suggestion: template.suggestedName) { url in
            try template.write(to: url)
        }
    }
    func newCustomFile(_ template: UserTemplate) {
        createFile(name: template.title, ext: template.ext, directory: templateDirectory,
                   fromFinder: templateDirectory != nil, suggestion: template.suggestedName) { url in
            try template.expand(filename: url.deletingPathExtension().lastPathComponent).write(to: url, options: .withoutOverwriting)
        }
    }
    private func createFile(name: String, ext: String, directory: URL?, fromFinder: Bool,
                            suggestion: (URL?) -> String, write: (URL) throws -> Void) {
        let panel = NSSavePanel()
        panel.title = "新建" + name
        panel.prompt = "创建"
        if let directory { panel.directoryURL = directory }
        panel.nameFieldStringValue = suggestion(panel.directoryURL)
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try write(url)
            noteResult(url)
            if fromFinder { recordGuideEvidence(3) }
            templateDirectory = nil
            status = "已创建 " + url.lastPathComponent
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { report("无法创建文件。可重新选择可写目录或使用新文件名。\n" + error.localizedDescription) }
    }
    func manageExtension() { FIFinderSyncController.showExtensionManagementInterface() }
    func report(_ message: String) {
        status = message
        show(page)
    }

    func beginGuide(resuming: Bool) {
        let saved = preferences.integer(forKey: "guideProgress")
        preferences.set(false, forKey: "didFinishGuide")
        if !resuming { guideEvidence.removeAll(); preferences.removeObject(forKey: "guideEvidence") }
        guideStep = resuming && (0..<4).contains(saved) ? saved : 0
        show(.setup)
    }
    func finishGuide() {
        practicing = false
        guideCaptureRequested = false
        preferences.set(true, forKey: "didFinishGuide")
        guideStep = nil
        show(.home)
    }
    func resetCapturePractice() {
        practicing = false
        guideCaptureRequested = false
    }
    func openPractice() {
        guard annotation.confirmReplacement(), let data = AnnotationPractice.image(), annotation.load(data) else { return }
        practicing = guideStep != nil
        show(.shots)
    }
    func recordGuideEvidence(_ step: Int) {
        guard guideStep == step else { return }
        guideEvidence.insert(step)
        preferences.set(guideEvidence.sorted(), forKey: "guideEvidence")
    }
    func noteHistoryPractice(text: String) {
        if text == "周五的工作坊" { recordGuideEvidence(1) }
    }
    func startGuideCapture() {
        guideCaptureRequested = guideStep == 2
        capture(.annotate)
    }
    func returnAfterAnnotation() {
        if (practicing || guideCaptureRequested) && guideStep != nil {
            if !annotation.marks.isEmpty { recordGuideEvidence(2) }
            guideCaptureRequested = false
            practicing = false
            show(.setup)
            status = "练习图已复制。"
        } else { dismiss() }
    }
    var contextImages: [URL] {
        let references: [ShelfEntry]
        switch page {
        case .files: references = fileOrganizer.inputs
        case .shelf: references = shelf.actionItems.compactMap(\.file)
        default: return []
        }
        return references.filter { $0.stillAtPath && !$0.cloudPlaceholder && UTType(filenameExtension:$0.url.pathExtension)?.conforms(to:.image) == true }.map(\.url)
    }
    func recognizeFile() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "识别图片文字"
        let input = contextImages
        let url: URL
        if input.count == 1 { url = input[0] }
        else {
            guard panel.runModal() == .OK, let selected = panel.url else { return }
            url = selected
        }
        busy = true
        show(.text)
        status = "正在识别 " + url.lastPathComponent
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Self.recognizeText(in: Data(contentsOf: url)) }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let text) where !text.isEmpty:
                    self.textTools.source = text
                    self.status = "已提取文字，可在这里整理和复制。"
                case .success: self.status = "图片内没有识别到文字。"
                case .failure(let error): self.status = "识别失败。" + error.localizedDescription
                }
            }
        }
    }
    func openAccessibility() {
        accessibilityAllowed = AXIsProcessTrusted()
        if !accessibilityAllowed { CaptureAccess.openPane("Accessibility") }
    }
    func configureScreenAccess() {
        CaptureAccess.configure(check:screenAccessCheck,request:screenAccessRequest,
            showSettings:{ CaptureAccess.openPane("ScreenCapture") },
            preferences:preferences,key:"didRequestGlideScreenAccess")
        if captureNeedsPermission && page == .shots { continuePendingCapture() }
    }

    func annotateClipboardImage() {
        guard !busy, !annotation.isExporting else { return }
        guard let item = ClipRecord.read(board,source:"",rich:true), item.kind == .image,
              let data = item.formats.values.first else {
            status = "请先复制一张图片，或选择「打开」载入原图。"; return
        }
        guard annotation.confirmReplacement() else { return }
        cancelPendingCapture()
        shots.invalidateOCR()
        guard annotation.load(data) else { status = annotation.message; return }
        status = "已载入剪贴板图片，可直接标注。"
        annotation.focusRequest = UUID()
    }

    func primaryCapture() { capture(annotateByDefault ? .annotate : .copy) }
    enum Capture { case annotate, copy, save, recognize }
    static func recognizeText(in data: Data) throws -> String {
        try LocalOCR.text(data)
    }
    func waitForScrollPermission() {
        pendingCapture = nil
        pendingScroll = true
        captureNeedsPermission = true
        show(.shots)
        status = "滚动截图需要录屏权限，也可从「拼接图片」加入已有图片。"
    }
    func cancelPendingCapture() {
        guard pendingCapture != nil || captureNeedsPermission else { return }
        pendingCapture = nil
        pendingScroll = false
        captureNeedsPermission = false
        guideCaptureRequested = false
    }
    func continuePendingCapture() {
        guard !busy, pendingScroll || pendingCapture != nil else { return }
        guard screenAccessCheck() else {
            status = "录屏权限尚未生效。若系统设置中已开启，请退出并重新打开 Glide 后再试。"
            return
        }
        if pendingScroll {
            cancelPendingCapture()
            shots.scroller.begin(self)
            return
        }
        guard let task = pendingCapture else { return }
        pendingCapture = nil
        capture(task.mode, scope: task.scope, delay: task.delay)
    }

    func capture(_ mode: Capture) { capture(mode, scope: shots.scope, delay: shots.delay) }

    private func capture(_ mode: Capture, scope: CaptureScope, delay: Int) {
        guard !busy else { return }
        prepareCaptureTarget()
        let fromEditor = editorIsVisible()
        if mode == .annotate { annotation.commitInput() }
        if mode == .annotate, annotation.hasUnexportedChanges {
            if !fromEditor { show(.shots) }
            guard annotation.confirmReplacement() else { return }
        }
        guard screenAccessCheck() else {
            pendingScroll = false
            pendingCapture = (mode, scope, delay)
            captureNeedsPermission = true
            show(.shots)
            status = "也可以用 ⌃⇧⌘4 框选，再点「粘贴图片」直接标注。"
            return
        }
        pendingCapture = nil
        pendingScroll = false
        captureNeedsPermission = false
        let current = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        var arguments = [String]()
        switch scope {
        case .interactive: break
        case .window: arguments = ["-w","-o"]
        case .display:
            guard let screen = current, let display = ScreenRegion.displayID(screen),
                  let rect = ScreenRegion(displayID: display, localRect: CGRect(origin: .zero, size: screen.frame.size)).argument else {
                report("当前显示器不可用。"); return
            }
            arguments = [rect]
        case .repeatRegion:
            guard let rect = shots.lastRegion?.argument else { report("请先使用精确选区截图，或在当前显示器重新框选。"); return }
            arguments = [rect]
        case .precise: break
        }
        quickAnnotationRegion = nil
        busy = true
        shots.invalidateOCR()
        let wasVisible = NSApp.isActive && NSApp.windows.contains { $0.isVisible && $0.canBecomeKey }
        dismiss()
        func restore(_ message: String) {
            busy = false
            if fromEditor { openAnnotation?() }
            else if wasVisible { show(page) }
            else if message != "已取消截图。" { show(.shots) }
            else { dismiss() }
            status = message
            if message != "已取消截图。" { notify(message) }
        }
        func shoot(_ flags: [String], region: ScreenRegion?) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22 + Double(delay)) {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = flags + ["-x","-t","png",file.path]
                process.terminationHandler = { process in
                    let data = try? Data(contentsOf: file)
                    try? FileManager.default.removeItem(at: file)
                    DispatchQueue.main.async {
                        guard process.terminationStatus == 0, let data, !data.isEmpty else {
                            restore("本次截图未生成图片，可重新截取。")
                            return
                        }
                        if let region { self.shots.lastRegion = region }
                        self.finishCapture(data, mode: mode, wasVisible: wasVisible)
                    }
                }
                do { try process.run() }
                catch { restore("无法启动截图。" + error.localizedDescription) }
            }
        }
        if scope == .interactive || scope == .precise {
            let token = shots.picker.prepare { restore("已取消截图。") }
            // Hide our own UI first if necessary. With another app active, do not
            // activate a selection window until its open menus have been captured.
            DispatchQueue.main.asyncAfter(deadline:.now() + Double(delay) + (wasVisible ? 0.22 : 0)) {
                guard self.shots.picker.isPreparing(token) else { return }
                FrozenCapture.capture(detectWindows:scope == .interactive) { result in
                    guard self.shots.picker.endPreparation(token) else { return }
                    switch result {
                    case .failure(let error): restore(error.localizedDescription)
                    case .success(let frames):
                        func accept(_ region: ScreenRegion?, _ intent: QuickCaptureMode) {
                            guard let region, region.captureRect() != nil else { restore("已取消截图。"); return }
                            if intent == .scrolling {
                                self.dismiss(); self.busy = false
                                self.shots.scroller.begin(self,region:region)
                            } else if intent == .recording {
                                self.dismiss(); self.busy = false
                                self.beginQuickRecording?(region)
                            } else {
                                guard let frame = frames[region.displayID] else {
                                    restore("所选屏幕已发生变化，请重新截图。"); return
                                }
                                let display = CGDisplayBounds(region.displayID)
                                Task { @MainActor in
                                    do {
                                        let data = try await Task.detached(priority:.userInitiated) { () throws -> Data in
                                            if let window = region.window {
                                                return try await window.png(visibleOn:display)
                                            }
                                            guard let png = frame.png(in:region) else {
                                                throw DocumentToolError.message("选区图片生成失败，请重新框选。")
                                            }
                                            return png
                                        }.value
                                        self.shots.lastRegion = ScreenRegion(displayID:region.displayID,localRect:region.localRect)
                                        if scope == .interactive { self.quickAnnotationRegion = region }
                                        if mode != .annotate { self.dismiss() }
                                        self.finishCapture(data, mode: mode, wasVisible: wasVisible)
                                    } catch {
                                        restore("截图未完成。"+error.localizedDescription)
                                    }
                                }
                            }
                        }
                        if scope == .interactive {
                            self.shots.picker.presentQuick(backgrounds:frames,accept)
                        } else {
                            self.shots.picker.present(backgrounds:frames) { accept($0,.screenshot) }
                        }
                    }
                }
            }
        } else { shoot(arguments,region:nil) }
    }
    func finishCapture(_ data: Data, mode: Capture, wasVisible: Bool) {
        shots.invalidateOCR()
        switch mode {
        case .annotate:
            practicing = false
            busy = false
            if annotation.load(data) {
                if let region = quickAnnotationRegion, let openQuickAnnotation {
                    quickAnnotationRegion = nil
                    annotation.chooseTool(.box)
                    openQuickAnnotation(region)
                } else if let openAnnotation { openAnnotation() }
                else { show(.shots) }
            } else { show(.shots) }
        case .copy:
            shots.remember(data)
            board.clearContents()
            status = board.setData(data, forType: .png) ? "截图已复制，可按 ⌘V 粘贴" : "截图复制失败"
            busy = false
            if wasVisible { show(page) } else { notify(status) }
        case .save:
            shots.remember(data)
            show(.shots)
            saveScreenshot(data)
            busy = false
        case .recognize:
            recognizeScreenshot(data, wasVisible:wasVisible, completingCapture:true)
        }
    }

    func saveScreenshot(_ data: Data) {
        guard screenshotSave == nil else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "截图.png"
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let destination = try AnnotationDestination(url,project:false)
            let progress = Progress(totalUnitCount:1)
            let generation = shots.generation, chosen = shots.chosen
            screenshotSave = progress
            DispatchQueue.global(qos:.userInitiated).async {
                let result = Result { try PreparedAnnotationFile(png:data,destination:destination,progress:progress) }
                DispatchQueue.main.async {
                    self.screenshotSave = nil
                    guard !progress.isCancelled, generation == self.shots.generation, chosen == self.shots.chosen else {
                        self.status = "本次保存已取消。"; return
                    }
                    do {
                        try destination.publish(result.get())
                        self.noteSavedScreenshot(url)
                        self.status = "已保存到 " + url.path
                    } catch { self.status = "保存失败。" + error.localizedDescription }
                }
            }
        } catch { status = "保存失败。" + error.localizedDescription }
    }

    func convertScreenshot(_ data: Data, requiredCanvas: UUID? = nil) {
        guard !preparingConversion, !images.working else { status = "图片转换正在处理另一项任务。"; return }
        preparingConversion = true
        let generation = shots.generation, chosen = shots.chosen
        shots.prepareConversionFile(data) { result in
            self.preparingConversion = false
            switch result {
            case .success(let file):
                guard self.shots.generation == generation, self.shots.chosen == chosen, !self.images.working,
                      requiredCanvas == nil || requiredCanvas == self.annotation.canvasRevision else {
                    DispatchQueue.global(qos:.utility).async { try? FileManager.default.removeItem(at:file) }
                    return
                }
                self.images.add([file])
                self.show(.images)
            case .failure(let error): self.report("无法准备转换文件。" + error.localizedDescription)
            }
        }
    }

    func recognizeScreenshot(_ data: Data, wasVisible: Bool = true, completingCapture: Bool = false, requiredCanvas: UUID? = nil) {
        shots.invalidateOCR()
        let generation = shots.generation, chosen = shots.chosen, revision = board.changeCount
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try Workbench.recognizeText(in:data) }
            DispatchQueue.main.async {
                if completingCapture { self.busy = false }
                guard self.shots.generation == generation, self.shots.chosen == chosen,
                      requiredCanvas == nil || requiredCanvas == self.annotation.canvasRevision else { return }
                switch result {
                case .success(let text) where !text.isEmpty:
                    if self.board.changeCount != revision {
                        self.status = "识别期间剪贴板已更新，请再次点按识字。"
                    } else { self.copy(text,returnToApp:false) }
                    if wasVisible { self.show(.shots) } else { self.notify(self.status) }
                case .success: self.report("画面内没有识别到文字，请重新框选。")
                case .failure(let error): self.report("识别失败。" + error.localizedDescription)
                }
            }
        }
    }
}
