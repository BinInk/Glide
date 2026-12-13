import AppKit
import ApplicationServices
import Carbon
import Combine

/// Selection follows the content if the clipboard changes while the picker is open.
struct ClipPickerList {
    private(set) var values: [String] = []
    private(set) var index: Int = -1
    var selected: String? { values.indices.contains(index) ? values[index] : nil }

    mutating func filter(_ source: [String], query: String, keepSelection: Bool) {
        let previous = keepSelection ? selected : nil
        let words = query.split(whereSeparator: { $0.isWhitespace })
        values = source.filter { value in words.allSatisfy { value.localizedCaseInsensitiveContains(String($0)) } }
        index = previous.flatMap { values.firstIndex(of: $0) } ?? (values.isEmpty ? -1 : 0)
    }

    mutating func replace(_ values: [String], index: Int?) {
        self.values = values
        self.index = index ?? (values.isEmpty ? -1 : 0)
    }
    mutating func move(by delta: Int) {
        guard !values.isEmpty else { return }
        index = min(max(0, index + delta), values.count - 1)
    }

    mutating func select(_ row: Int) {
        index = values.indices.contains(row) ? row : -1
    }
}

private final class ClipPanel: NSPanel {
    var handleKey: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleKey?(event) == true { return }
        super.sendEvent(event)
    }
}

final class ClipboardPicker: NSObject, NSWindowDelegate, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let model: Workbench
    private let panel: ClipPanel
    private let search = NSSearchField()
    private let tabs = NSSegmentedControl(labels: ["最近", "星标", "队列"], trackingMode: .selectOne, target: nil, action: nil)
    private let table = HoverClipTable()
    private let runner = ClipQueryRunner()
    private let thumbnails = ClipThumbnailStore()
    private let scroll = NSScrollView()
    private let searchBox = ClipSurface()
    private var searching = false
    private let hint = NSTextField(labelWithString: "")
    private let blank = NSTextField(wrappingLabelWithString: "")
    private let record = NSButton(title: "记录中", target: nil, action: nil)
    private let previewButton = NSButton(title: "预览 ⌘Y", target: nil, action: nil)
    private let preview = ClipPreviewPane(frame: .zero)
    private var previewWidth: NSLayoutConstraint!
    private var collapsedFrame: NSRect?
    private let use = NSButton(title: "复制", target: nil, action: nil)
    private let grant = NSButton(title: "开启直接粘贴…", target: nil, action: nil)
    private var list = ClipPickerList()
    private var result = ClipViewResults.empty
    private var target: NSRunningApplication?
    private var subscriptions = Set<AnyCancellable>()
    private var updatingRows = false
    private var promptingModal = false
    private var transfer = UUID()
    private let feedback: FeedbackHUD
    private var readyForPaste = false

    init(model: Workbench, feedback: FeedbackHUD = FeedbackHUD()) {
        self.feedback = feedback
        self.model = model
        self.panel = ClipPanel(contentRect: NSRect(x: 0, y: 0, width: 530, height: 402),
                               styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                               backing: .buffered, defer: false)
        super.init()
        panel.delegate = self
        panel.title = "剪贴板历史"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.animationBehavior = .utilityWindow
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.handleKey = { [weak self] event in self?.key(event) ?? false }
        panel.acceptsMouseMovedEvents = true
        table.hoverRow = { [weak self] row in
            // In preview mode, crossing other rows on the way to an action must never
            // change the image being acted on. Click or use the arrow keys to select.
            guard let self, self.collapsedFrame == nil, !self.searching, (self.search.currentEditor() as? NSTextView)?.hasMarkedText() != true,
                  row != self.list.index, self.list.values.indices.contains(row) else { return }
            self.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        setupContent()
        for changes in [model.$history.map { _ in () }.eraseToAnyPublisher(),
                        model.$snippetLabels.map { _ in () }.eraseToAnyPublisher(),
                        model.$queueIDs.map { _ in () }.eraseToAnyPublisher(),
                        model.$favorites.map { _ in () }.eraseToAnyPublisher(),
                        model.$recording.map { _ in () }.eraseToAnyPublisher(),
                        model.$autoPaste.map { _ in () }.eraseToAnyPublisher()] {
            changes.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] in
                if let self, self.panel.isVisible { self.reload(keepSelection: true) }
            }.store(in: &subscriptions)
        }
    }

    private var originalFocus: AXUIElement?
    private func focus(of pid: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.15)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    func present(returnTo requestedTarget: NSRunningApplication? = nil) {
        transfer = UUID()
        if panel.isVisible { dismiss(restore: true); return }
        model.refreshHistory()
        let front = requestedTarget ?? NSWorkspace.shared.frontmostApplication
        target = front?.isTerminated == false && front?.processIdentifier != ProcessInfo.processInfo.processIdentifier ? front : nil
        originalFocus = model.autoPaste ? target.flatMap { focus(of: $0.processIdentifier) } : nil
        tabs.selectedSegment = tabs.selectedSegment == 2 && !model.queuedRecords.isEmpty ? 2 : 0
        search.stringValue = ""
        reload(keepSelection: false)
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height * 0.35))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(search)
        updateEditorAppearance()
    }

    private func setupContent() {
        let background = ClipSurface()
        panel.contentView = background
        let material = NSView()
        material.translatesAutoresizingMaskIntoConstraints = false
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.isHidden = true
        preview.onExtract = { [weak self] in self?.takeImageText() }
        preview.onSelection = { [weak self] in self?.openSelectionTools() }
        preview.onSmart = { [weak self] in self?.showQuickContent() }
        preview.onWrite = { [weak self] in self?.writeFromPreview() }
        preview.onEdit = { [weak self] in self?.editImage() }
        preview.onCopyPart = { [weak self] in self?.copyPreviewSelection() }
        background.addSubview(material)
        background.addSubview(preview)
        previewWidth = preview.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            material.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            material.topAnchor.constraint(equalTo: background.topAnchor),
            material.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            preview.leadingAnchor.constraint(equalTo: material.trailingAnchor),
            preview.topAnchor.constraint(equalTo: background.topAnchor),
            preview.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            preview.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            previewWidth
        ])

        let heading = NSTextField(labelWithString: "剪贴板")
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        tabs.selectedSegment = 0
        tabs.selectedSegmentBezelColor = GlideStyle.controlAccent
        tabs.controlSize = .small
        tabs.target = self
        tabs.action = #selector(scopeChanged)
        tabs.toolTip = "⌘1 最近、⌘2 星标、⌘3 队列；⌘J 加入队列"
        record.target = self
        record.action = #selector(toggleRecording)
        let mark = NSImageView(image: GlideSymbol.image(size: 46, tile: true))
        mark.imageScaling = .scaleProportionallyUpOrDown
        mark.widthAnchor.constraint(equalToConstant: 22).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 22).isActive = true
        record.controlSize = .small
        record.bezelStyle = .accessoryBarAction
        record.contentTintColor = GlideStyle.controlAccent
        record.imagePosition = .imageLeading
        record.toolTip = "切换剪贴板历史记录"
        record.setAccessibilityRole(.checkBox)
        record.setAccessibilityLabel("记录剪贴板历史")
        previewButton.bezelStyle = .accessoryBarAction
        previewButton.contentTintColor = GlideStyle.controlAccent
        previewButton.controlSize = .small
        previewButton.imagePosition = .imageLeading
        previewButton.action = #selector(togglePreview)
        previewButton.target = self
        previewButton.toolTip = "展开或收起预览（⌘Y），可用 ↑ ↓ 切换记录"
        previewButton.setAccessibilityLabel("切换剪贴板预览")
        updatePreviewButton()
        let header = NSStackView(views: [mark, heading, spacer, tabs, record, previewButton])
        header.spacing = 10
        header.orientation = .horizontal

        search.placeholderString = "搜索内容、文件名或图片中的文字"
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        searchBox.isSearchField = true
        (search.cell as? NSSearchFieldCell)?.searchButtonCell = nil
        let searchIcon = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "搜索")!)
        searchIcon.contentTintColor = .secondaryLabelColor
        search.translatesAutoresizingMaskIntoConstraints = false
        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        searchBox.addSubview(searchIcon); searchBox.addSubview(search)
        NSLayoutConstraint.activate([
            searchBox.heightAnchor.constraint(equalToConstant: 34),
            searchIcon.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor, constant: 11),
            searchIcon.widthAnchor.constraint(equalToConstant: 15), searchIcon.heightAnchor.constraint(equalToConstant: 15),
            searchIcon.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),
            search.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 7),
            search.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor, constant: -6),
            search.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor)
        ])
        search.delegate = self
        search.font = .systemFont(ofSize: 15)
        search.controlSize = .large
        search.sendsSearchStringImmediately = true

        let column = NSTableColumn(identifier: .init("text"))
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.allowsEmptySelection = false
        table.allowsMultipleSelection = true
        table.style = .plain
        table.rowHeight = 48
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(useSelected)
        let actions = NSMenu()
        actions.addItem(withTitle:"多图处理 · 长图、PDF 与压缩…",action:#selector(batchImages),keyEquivalent:"").target = self
        actions.addItem(withTitle: "合并复制所选文本", action: #selector(mergeSelected), keyEquivalent: "").target = self
        actions.addItem(withTitle: "清空顺序队列", action: #selector(clearQueue), keyEquivalent: "").target = self
        table.menu = actions
        table.setAccessibilityLabel("匹配的剪贴板记录")

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = table
        let results = NSView()
        results.addSubview(scroll)
        results.addSubview(blank)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        blank.translatesAutoresizingMaskIntoConstraints = false
        blank.font = .systemFont(ofSize: 13)
        blank.textColor = .secondaryLabelColor
        blank.alignment = .center
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: results.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: results.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: results.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: results.bottomAnchor),
            blank.centerYAnchor.constraint(equalTo: results.centerYAnchor),
            blank.leadingAnchor.constraint(equalTo: results.leadingAnchor, constant: 8),
            blank.trailingAnchor.constraint(equalTo: results.trailingAnchor, constant: -8)
        ])
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        grant.bezelStyle = .inline
        grant.target = self
        grant.action = #selector(openAccessibility)
        grant.toolTip = "打开 macOS 辅助功能设置，为 Glide 允许直接粘贴"
        use.bezelStyle = .rounded
        use.controlSize = .small
        use.target = self
        use.action = #selector(useSelected)
        let footer = NSStackView(views: [hint, grant, use])
        footer.orientation = .horizontal
        footer.spacing = 9
        hint.setContentHuggingPriority(.init(1), for: .horizontal)

        for view in [header, searchBox, results, footer] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            material.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 16),
                view.trailingAnchor.constraint(equalTo: material.trailingAnchor, constant: -16)
            ])
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: material.topAnchor, constant: 14),
            searchBox.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            results.topAnchor.constraint(equalTo: searchBox.bottomAnchor, constant: 7),
            results.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -6),
            footer.bottomAnchor.constraint(equalTo: material.bottomAnchor, constant: -10)
        ])
    }

    private func reload(keepSelection: Bool) {
        let starred = tabs.selectedSegment == 1
        let queued = tabs.selectedSegment == 2
        let source = queued ? model.queuedRecords : starred ? model.favoriteRecords : model.history.records
        var filter = ClipViewFilter()
        filter.query = search.stringValue
        if starred { filter.labels = model.snippetLabels }
        let count = model.queueIDs.count
        tabs.setLabel(count == 0 ? "队列" : "队列 \(count)", forSegment: 2)
        searching = true; use.isEnabled = false
        runner.run(source, filter: filter) { [weak self] result in
            self?.install(result, keepSelection: keepSelection, starred: starred, queued: queued)
        }
    }

    private func install(_ result: ClipViewResults, keepSelection: Bool, starred: Bool, queued: Bool) {
        let position = ClipTablePosition(table: table, ids: self.result.ids, preserve: keepSelection)
        let preferred = keepSelection ? list.selected.flatMap { result.indexes[$0] } : nil
        thumbnails.retain(result.imageIDs)
        self.result = result
        list.replace(result.ids, index: preferred)
        updatingRows = true
        table.reloadData()
        if let restored = position.restore(table: table, result: result, preferred: preferred, selectFirst: true) { list.select(restored) }
        updatingRows = false
        searching = false
        blank.isHidden = !list.values.isEmpty
        if !search.stringValue.isEmpty { blank.stringValue = "没有匹配的记录，试试内容或来源。" }
        else if queued { blank.stringValue = "在最近或星标中按 ⌘J 依次加入。每次打开队列后按回车，取回当前一项。" }
        else if starred { blank.stringValue = "选中一条历史记录，按 ⌘D 加入星标。" }
        else { blank.stringValue = model.recording ? "复制内容后，可以在这里找回。" : "点「已暂停」开启记录，再复制一段文字。" }
        record.title = model.recording ? "记录中" : "已暂停"
        record.setAccessibilityValue(NSNumber(value: model.recording))
        record.setAccessibilityHelp(model.recording ? "按下暂停记录" : "按下开始记录")
        record.image = NSImage(systemSymbolName: model.recording ? "circle.inset.filled" : "pause.circle", accessibilityDescription: nil)
        record.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .regular)
        readyForPaste = target?.isTerminated == false && model.autoPaste && originalFocus != nil && AXIsProcessTrusted()
        grant.isHidden = target == nil || !model.autoPaste || AXIsProcessTrusted()
        use.title = readyForPaste ? "粘贴 ↩" : "复制 ↩"
        use.isEnabled = list.selected != nil
        use.toolTip = readyForPaste ? "粘贴到" + (target?.localizedName ?? "原应用") : "复制并关闭快选窗"
        refreshPreview()
    }

    private func updatePreviewButton() {
        let open = collapsedFrame != nil
        previewButton.image = NSImage(systemSymbolName: open ? "eye.fill" : "eye", accessibilityDescription: nil)
        previewButton.title = open ? "收起 ⌘Y" : "预览 ⌘Y"
        previewButton.setAccessibilityValue(NSNumber(value: open))
    }

    @objc func togglePreview() {
        guard panel.isVisible, (search.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        if collapsedFrame != nil { closePreview(); return }
        var frame = panel.frame
        let screen = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame
        collapsedFrame = frame
        let width = min(342, max(250, screen.width - frame.width - 16))
        frame.size.width = min(screen.width, frame.width + width)
        frame.origin.x = max(screen.minX, min(screen.maxX - frame.width, frame.minX))
        panel.setFrame(frame, display: false)
        previewWidth.constant = width
        preview.isHidden = false
        updatePreviewButton()
        refreshPreview()
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    private func closePreview() {
        guard var frame = collapsedFrame else { return }
        if panel.isVisible && preview.hasFocus { panel.makeFirstResponder(search) }
        collapsedFrame = nil
        preview.isHidden = true
        preview.show(nil, query: "", canPaste: false)
        previewWidth.constant = 0
        // Preserve panel dragging, but reverse an automatic shift near a screen edge.
        if let screen = panel.screen?.visibleFrame {
            let expected = max(screen.minX, min(screen.maxX - panel.frame.width, frame.minX))
            frame.origin.x = min(screen.maxX - frame.width, max(screen.minX, frame.minX + panel.frame.minX - expected))
        }
        frame.origin.y = panel.frame.minY
        panel.setFrame(frame, display: panel.isVisible)
        updatePreviewButton()
    }

    private func refreshPreview() {
        let multiple = table.selectedRowIndexes.count > 1
        let entry = multiple ? nil : record(at: list.index)
        let plainHint = entry?.kind == .image ? "⌥↩ 图片文字" : entry?.plain != nil ? "⌥↩ 纯文本" : ""
        let canRead = entry?.plain?.isEmpty == false || entry?.recognized.isEmpty == false
        let batch = multiple && table.selectedRowIndexes.allSatisfy { row in
            guard let record = record(at:row) else { return false }
            return record.kind == .image || record.kind == .files
        }
        let action = multiple ? (batch ? "⌘E 多图处理" : "⌘J 加入队列") : (canRead && collapsedFrame != nil ? "⌘L 划词" : "⌘E 内容快选")
        let hints = [action, plainHint, readyForPaste ? "⇧↩ 只复制" : "⌘V 粘贴"]
        hint.stringValue = hints.filter { !$0.isEmpty }.joined(separator: "     ")
        if collapsedFrame != nil {
            preview.show(entry, query: search.stringValue, canPaste: readyForPaste, multiple: multiple)
        }
    }

    private func copyPreviewSelection() {
        guard let entry = currentPreview(), let part = preview.selection,
              let source = entry.kind == .image ? entry.recognized : entry.plain,
              source.contains(part), part.utf8.count <= 65536 else { return }
        let fragment = ClipRecord(kind: .text, plain: part, title: "")
        feedback.show(model.restoreClip(fragment, plainOnly: true) ? "已复制选段" : model.status)
    }

    private func currentPreview() -> ClipRecord? {
        guard !searching, collapsedFrame != nil, table.selectedRowIndexes.count == 1,
              table.selectedRow == list.index, let entry = record(at: list.index),
              preview.id == entry.id, preview.created == entry.created,
              (search.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return nil }
        if tabs.selectedSegment == 1 {
            return entry.plain.map(model.favorites.contains) == true ? entry : nil
        }
        if tabs.selectedSegment == 2 && !model.queueIDs.contains(entry.id) { return nil }
        if model.history.records.contains(where: {
            $0.id == entry.id && $0.created == entry.created && $0.recognized == entry.recognized
        }) { return entry }
        return tabs.selectedSegment == 2 && model.favoriteRecords.contains(where: { $0.id == entry.id }) ? entry : nil
    }

    private func currentImage() -> ClipRecord? {
        guard let entry = currentPreview(), entry.kind == .image else { return nil }
        return entry
    }

    private func takeImageText() {
        guard currentImage() != nil else { return }
        complete(copyOnly: false, plainOnly: true)
    }

    @objc private func batchImages() {
        guard !searching, (search.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        let selected = table.selectedRowIndexes.compactMap { record(at:$0) }
        guard !selected.isEmpty, selected.allSatisfy({ $0.kind == .image || $0.kind == .files }) else { feedback.show("请先选择图片或图片文件。");return }
        dismiss(restore:false)
        model.processHistoryImages(selected)
    }

    private func showQuickContent() {
        guard let entry = currentPreview() else { return }
        let value: ClipRecord
        if let selected = preview.selection, (entry.plain ?? entry.recognized).contains(selected),
           let part = ClipRecord.text(selected) { value = part } else { value = entry }
        dismiss(restore:false)
        model.quickHistory(value,original:entry)
    }
    private func openSelectionTools() {
        guard let entry = currentPreview(),
              let source = entry.kind == .image ? entry.recognized : entry.plain else { return }
        let content = preview.selection ?? source
        guard source.contains(content), (try? SelectionSnapshot(content)) != nil else {
            feedback.show("请选中一段文字后再划词。"); return
        }
        dismiss(restore:false)
        model.selectionForText(content)
    }
    private func writeFromPreview() {
        guard let entry = currentPreview(),
              let source = entry.kind == .image ? entry.recognized : entry.plain, !source.isEmpty else { return }
        let content = preview.selection ?? source
        guard source.contains(content) else { return }
        dismiss(restore:false)
        model.channels.prepareWriting(content)
        model.show(.channels)
    }

    private func editImage() {
        guard let entry = currentImage() else { return }
        promptingModal = true
        let opened = model.editClipboardImage(entry)
        promptingModal = false
        if opened { dismiss(restore: false) }
        else {
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(search)
            feedback.show(model.status)
        }
    }

    private func updateHighlight() {
        if list.index >= 0 {
            table.selectRowIndexes(IndexSet(integer: list.index), byExtendingSelection: false)
            table.scrollRowToVisible(list.index)
        } else { table.deselectAll(nil) }
    }

    @objc private func toggleRecording() {
        model.recording.toggle()
        panel.makeFirstResponder(search)
    }

    @objc private func scopeChanged() { reload(keepSelection: false); panel.makeFirstResponder(search) }
    @objc private func openAccessibility() {
        dismiss(restore: false)
        model.openAccessibility()
    }
    private func updateEditorAppearance() {
        let editor = search.currentEditor() as? NSTextView
        editor?.insertionPointColor = GlideStyle.controlAccent
        editor?.selectedTextAttributes = [.backgroundColor: GlideStyle.controlAccent.withAlphaComponent(0.18), .foregroundColor: NSColor.labelColor]
        searchBox.focused = editor != nil
    }
    func controlTextDidBeginEditing(_ notification: Notification) {
        preview.clearSelection()
        updateEditorAppearance()
    }
    func controlTextDidEndEditing(_ notification: Notification) { searchBox.focused = false }
    func controlTextDidChange(_ notification: Notification) {
        preview.clearSelection()
        reload(keepSelection: false)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { list.values.count }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updatingRows else { return }
        list.select(table.selectedRow)
        refreshPreview()
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard result.entries.indices.contains(row) else { return nil }
        let entry = result.entries[row], id = NSUserInterfaceItemIdentifier("clip-picker-cell")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? ClipPickerCell ?? ClipPickerCell(frame: .zero)
        cell.identifier = id
        cell.badge.configure(entry, thumbnails: thumbnails)
        let title = tabs.selectedSegment == 1 ? model.snippetLabels[entry.id]?.name ?? entry.title : entry.title
        cell.titleLine.stringValue = title.split(whereSeparator: { $0.isNewline }).joined(separator: "  ")
        let kind = entry.kind == .files && !entry.files.allSatisfy(\.stillAtPath) ? "文件已变动" : entry.kind.rawValue
        let source = tabs.selectedSegment == 1 ? model.snippetLabels[entry.id]?.group ?? "" : ClipCaption.source(entry)
        cell.detail.stringValue = [kind, source].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        cell.time.stringValue = tabs.selectedSegment == 1 ? "" : ClipCaption.time(entry.created)
        cell.toolTip = [title, entry.source].filter { !$0.isEmpty }.joined(separator: "\n")
        cell.star.image = NSImage(systemSymbolName: model.favorites.contains(entry.plain ?? "") ? "star.fill" : "star", accessibilityDescription: "切换星标")
        cell.star.isHidden = entry.plain == nil; cell.star.target = self; cell.star.action = #selector(starRow(_:)); cell.star.tag = row
        cell.star.toolTip = "切换星标（⌘D）"
        cell.needsLayout = true
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ClipSelectionRow() }

    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        rowView.subviews.compactMap { $0 as? ClipPickerCell }.forEach { $0.clear() }
    }

    private func record(at row: Int) -> ClipRecord? { result.entries.indices.contains(row) ? result.entries[row] : nil }

    func renderContent(appearance: NSAppearance.Name) -> Data? {
        guard let view = panel.contentView, panel.isVisible else { return nil }
        panel.appearance = NSAppearance(named: appearance)
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.representation(using: .png, properties: [:])
    }

    @objc private func starRow(_ sender: NSButton) {
        table.selectRowIndexes(IndexSet(integer: sender.tag), byExtendingSelection: false)
        toggleStar()
    }
    private func toggleStar() {
        guard !searching, let entry = record(at: list.index)?.plain else { return }
        model.toggleFavorite(entry)
        if !model.favorites.contains(entry), model.favorites.count == 100 {
            feedback.show("收藏已满，请先移除一条。")
        }
        reload(keepSelection: true)
        panel.makeFirstResponder(search)
    }

    private func key(_ event: NSEvent) -> Bool {
        if let editor = search.currentEditor() as? NSTextView, editor.hasMarkedText() { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "w": dismiss(restore:true); return true
            case "1": tabs.selectedSegment = 0; scopeChanged()
            case "2": tabs.selectedSegment = 1; scopeChanged()
            case "3": tabs.selectedSegment = 2; scopeChanged()
            case "j":
                let selected = table.selectedRowIndexes.compactMap { record(at: $0) }
                for entry in selected { model.addToQueue(entry) }
                reload(keepSelection: true)
                feedback.show(model.status)
            case "l" where collapsedFrame != nil:
                if !event.isARepeat { openSelectionTools() }
            case "e":
                guard !event.isARepeat else { return true }
                if table.selectedRowIndexes.count > 1 { batchImages() }
                else if collapsedFrame == nil, !searching, let entry = record(at:list.index) {
                    dismiss(restore:false); model.quickHistory(entry,original:entry)
                } else { showQuickContent() }
            case "c" where preview.hasFocus: copyPreviewSelection()
            case "d": toggleStar()
            case "y": if !event.isARepeat { togglePreview() }
            default: return false
            }
            return true
        }
        if modifiers == .option, event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
            complete(copyOnly: false, plainOnly: true); return true
        }
        if modifiers == .shift, event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
            complete(copyOnly: true); return true
        }
        if modifiers.isEmpty {
            switch Int(event.keyCode) {
            case kVK_PageDown, kVK_PageUp:
                guard collapsedFrame != nil else { return false }
                preview.page(Int(event.keyCode) == kVK_PageDown); return true
            case kVK_UpArrow: list.move(by: -1); updateHighlight(); return true
            case kVK_DownArrow: list.move(by: 1); updateHighlight(); return true
            case kVK_Return, kVK_ANSI_KeypadEnter: complete(copyOnly: false); return true
            case kVK_Escape: dismiss(restore: true); return true
            default: break
            }
        }
        // A mouse selection gives the table key focus. Route subsequent
        // typing through the normal text input system, including IMEs.
        if panel.firstResponder === table || preview.hasFocus, modifiers.intersection([.control, .command]).isEmpty,
           let typed = event.charactersIgnoringModifiers, typed.unicodeScalars.contains(where: {
               !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .privateUse
           }) {
            panel.makeFirstResponder(search)
            if let editor = search.currentEditor() { editor.keyDown(with: event); return true }
        }
        return false
    }

    @objc private func mergeSelected() {
        guard !searching else { return }
        let entries = table.selectedRowIndexes.compactMap { record(at: $0) }
        guard !entries.isEmpty && entries.allSatisfy({ $0.plain != nil }) else { feedback.show("请选择含有文本的记录。"); return }
        model.copy(entries.compactMap(\.plain).joined(separator: "\n"), returnToApp: false)
        dismiss(restore: true)
        feedback.show("已合并复制 \(entries.count) 项")
    }
    @objc private func clearQueue() { model.cancelQueue(); reload(keepSelection: false) }
    @objc private func useSelected() { complete(copyOnly: false) }
    private func complete(copyOnly: Bool, plainOnly: Bool = false) {
        guard !searching, let entry = record(at: list.index) else { return }
        let live = tabs.selectedSegment == 2 ? model.queueIDs.contains(entry.id)
            : tabs.selectedSegment == 1 ? entry.plain.map(model.favorites.contains) == true : model.history.records.contains { $0.id == entry.id }
        guard live else { reload(keepSelection: true); return }
        let destination = target
        let queued = tabs.selectedSegment == 2
        promptingModal = true
        let selected = tabs.selectedSegment == 1 ? model.prepareSnippet(entry) : entry
        promptingModal = false
        guard let selected else { panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(search); return }
        if plainOnly && selected.kind == .image {
            guard table.selectedRowIndexes.count == 1, model.history.records.contains(where: {
                $0.id == selected.id && $0.created == selected.created && $0.recognized == selected.recognized
            }) else { reload(keepSelection: true); return }
            guard let text = ClipRecord.text(selected.recognized) else {
                feedback.show(selected.indexed ? "这张图片没有识别到文字" : "还在识别图片文字，请稍后重试")
                return
            }
            guard model.restoreClip(text, plainOnly: true) else { feedback.show(model.status); return }
        } else if !model.restoreClip(selected, plainOnly: plainOnly) { feedback.show(model.status); return }
        if queued { model.consumeQueue(entry.id) }
        if let plain = selected.plain { model.noteHistoryPractice(text: plain) }
        let count = model.board.changeCount
        let allowed = model.autoPaste && !copyOnly && readyForPaste && AXIsProcessTrusted()
        dismiss(restore: true)
        guard allowed, let destination else { feedback.show("已复制 · 按 ⌘V 粘贴"); return }
        pasteWhenFocused(destination, changeCount: count, token: transfer, attempts: 10)
    }

    /// Post only to the original process, after key focus has left the panel. A changed
    /// clipboard or a user-initiated app switch invalidates the pending paste.
    private func pasteWhenFocused(_ destination: NSRunningApplication, changeCount: Int, token: UUID, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, token == self.transfer else { return }
            guard self.model.board.changeCount == changeCount else { self.feedback.show("剪贴板已更新，已取消自动粘贴"); return }
            guard !destination.isTerminated else { self.feedback.show("已复制 · 按 ⌘V 粘贴"); return }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if front != destination.processIdentifier || !destination.isActive {
                if attempts > 1, front == nil || front == NSRunningApplication.current.processIdentifier || front == destination.processIdentifier {
                    self.pasteWhenFocused(destination, changeCount: changeCount, token: token, attempts: attempts - 1)
                } else { self.feedback.show("已复制 · 按 ⌘V 粘贴") }
                return
            }
            guard let originalFocus = self.originalFocus, let currentFocus = self.focus(of: destination.processIdentifier),
                  CFEqual(originalFocus, currentFocus) else {
                self.feedback.show("已复制 · 输入位置已改变或无法确认，请按 ⌘V 粘贴")
                return
            }
            guard AXIsProcessTrusted(),
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
                self.feedback.show("已复制 · 按 ⌘V 粘贴")
                return
            }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(destination.processIdentifier)
            up.postToPid(destination.processIdentifier)
        }
    }

    private func dismiss(restore: Bool) {
        let previous = target
        target = nil
        panel.orderOut(nil)
        closePreview()
        runner.cancel(); thumbnails.retain([])
        result = .empty; list.replace([], index: nil); table.reloadData()
        if restore, let previous, !previous.isTerminated {
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if front == nil || front == NSRunningApplication.current.processIdentifier { previous.activate(options: []) }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard panel.isVisible, !promptingModal else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible, !self.panel.isKeyWindow else { return }
            self.dismiss(restore: false)
        }
    }

}
