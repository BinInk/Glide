import SwiftUI
import AppKit
import Combine

private final class ClipPageRows: ObservableObject {
    @Published private(set) var version = 0
    @Published private(set) var loading = false
    private(set) var result = ClipViewResults.empty
    let thumbnails = ClipThumbnailStore()
    private let query = ClipQueryRunner()
    private var observation: AnyCancellable?
    func start(_ model: Workbench) {
        observation?.cancel()
        let updates: [AnyPublisher<Void, Never>] = [
            model.$history.map { _ in () }.eraseToAnyPublisher(), model.$query.map { _ in () }.eraseToAnyPublisher(),
            model.$favoritesOnly.map { _ in () }.eraseToAnyPublisher(), model.$favorites.map { _ in () }.eraseToAnyPublisher(),
            model.$clipDays.map { _ in () }.eraseToAnyPublisher(), model.$clipSource.map { _ in () }.eraseToAnyPublisher(),
            model.$clipType.map { _ in () }.eraseToAnyPublisher(), model.$snippetGroup.map { _ in () }.eraseToAnyPublisher(),
            model.$snippetLabels.map { _ in () }.eraseToAnyPublisher()
        ]
        observation = Publishers.MergeMany(updates).debounce(for: .milliseconds(8), scheduler: DispatchQueue.main)
            .sink { [weak self, weak model] _ in if let model { self?.refresh(model) } }
        refresh(model)
    }
    func refresh(_ model: Workbench) {
        var filter = ClipViewFilter(); filter.query = model.query
        if model.favoritesOnly { filter.labels = model.snippetLabels; filter.group = model.snippetGroup }
        else {
            filter.kind = model.clipType; filter.source = model.clipSource
            filter.cutoff = model.clipDays == 0 ? nil : Date().addingTimeInterval(-86400 * Double(model.clipDays))
        }
        loading = true
        query.run(model.favoritesOnly ? model.favoriteRecords : model.history.records, filter: filter) { [weak self] result in
            guard let self else { return }
            self.thumbnails.retain(result.imageIDs)
            self.result = result; self.version += 1; self.loading = false
        }
    }
    func stop() { observation?.cancel(); query.cancel(); thumbnails.retain([]); result = .empty }
}

private struct ClipHistoryTable: NSViewRepresentable {
    let model: Workbench
    @ObservedObject var rows: ClipPageRows

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        let model: Workbench
        let thumbnails: ClipThumbnailStore
        let table = NSTableView()
        private var result = ClipViewResults.empty
        private var version = -1
        var installing = false

        init(_ model: Workbench, thumbnails: ClipThumbnailStore) { self.model = model; self.thumbnails = thumbnails }
        func install(_ rows: ClipPageRows) {
            guard version != rows.version else { return }
            version = rows.version
            let position = ClipTablePosition(table: table, ids: result.ids, preserve: true)
            result = rows.result
            let preferred = model.selection.flatMap { result.indexes[$0] }
            installing = true
            table.reloadData()
            _ = position.restore(table: table, result: result, preferred: preferred, selectFirst: false)
            installing = false
        }
        func numberOfRows(in tableView: NSTableView) -> Int { result.entries.count }
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ClipSelectionRow() }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !installing else { return }
            model.selection = result.ids.indices.contains(table.selectedRow) ? result.ids[table.selectedRow] : nil
        }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard result.entries.indices.contains(row) else { return nil }
            let record = result.entries[row], id = NSUserInterfaceItemIdentifier("history-page-row")
            let cell = table.makeView(withIdentifier: id, owner: self) as? ClipPickerCell ?? ClipPickerCell(frame: .zero)
            cell.identifier = id
            cell.badge.configure(record, thumbnails: thumbnails)
            cell.titleLine.stringValue = (model.favoritesOnly ? model.snippetLabels[record.id]?.name ?? record.title : record.title)
                .split(whereSeparator: \.isNewline).joined(separator: "  ")
            let kind = record.kind == .files && !record.files.allSatisfy(\.stillAtPath) ? "文件已变动" : record.kind.rawValue
            let source = model.favoritesOnly ? model.snippetLabels[record.id]?.group ?? "未分组" : ClipCaption.source(record)
            cell.detail.stringValue = [kind, source].filter { !$0.isEmpty }.joined(separator: "  ·  ")
            cell.time.stringValue = model.favoritesOnly ? "" : ClipCaption.time(record.created)
            cell.toolTip = [record.title, record.source].filter { !$0.isEmpty }.joined(separator: "\n")
            cell.star.isHidden = record.plain == nil
            cell.star.target = self; cell.star.action = #selector(toggleStar(_:)); cell.star.tag = row
            cell.star.image = NSImage(systemSymbolName: model.favorites.contains(record.plain ?? "") ? "star.fill" : "star", accessibilityDescription: "切换星标")
            cell.star.toolTip = "星标保存这条记录的纯文本"
            cell.needsLayout = true
            return cell
        }
        func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
            rowView.subviews.compactMap { $0 as? ClipPickerCell }.forEach { $0.clear() }
        }
        @objc func toggleStar(_ sender: NSButton) {
            if result.entries.indices.contains(sender.tag), let value = result.entries[sender.tag].plain { model.toggleFavorite(value) }
        }
        @objc func copySelected() {
            guard result.entries.indices.contains(table.selectedRow) else { return }
            let entry = result.entries[table.selectedRow]
            guard live(entry) else { return }
            model.restoreClip(entry)
        }
        private func live(_ entry: ClipRecord) -> Bool {
            model.favoritesOnly ? entry.plain.map(model.favorites.contains) == true : model.history.records.contains { $0.id == entry.id }
        }
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
            guard result.entries.indices.contains(row) else { return }
            let entry = result.entries[row]
            if !table.selectedRowIndexes.contains(row) { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
            let selected = table.selectedRowIndexes.compactMap { result.entries.indices.contains($0) ? result.entries[$0] : nil }
            func add(_ label: String, _ action: @escaping () -> Void) {
                let item = NSMenuItem(title: label, action: #selector(menuAction(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = Closure(action); menu.addItem(item)
            }
            add("内容快选…") { [weak self] in if self?.live(entry) == true { self?.model.quickHistory(entry,original:entry) } }
            add("按原格式复制") { [weak self] in if self?.live(entry) == true { self?.model.restoreClip(entry) } }
            if !selected.isEmpty, selected.allSatisfy({ $0.kind == .image || $0.kind == .files }) {
                add("多图处理 · 长图、PDF 与压缩…") { [weak self] in self?.model.processHistoryImages(selected) }
            }
            if selected.count > 1, selected.allSatisfy({ $0.plain != nil }) {
                add("合并复制所选文本") { [weak self] in if let self, selected.allSatisfy(self.live) { self.model.copy(selected.compactMap(\.plain).joined(separator: "\n"), returnToApp: false) } }
            }
            add("加入顺序队列") { [weak self] in if let self { selected.filter(self.live).forEach(self.model.addToQueue) } }
            if let text = entry.plain {
                add("复制纯文本") { [weak self] in if self?.live(entry) == true { self?.model.restoreClip(entry, plainOnly: true) } }
                add("命名或编辑为片段…") { [weak self] in if self?.live(entry) == true { self?.model.editSnippet(text) } }
                if model.snippetLabels[entry.id] != nil {
                    add("填写片段并复制…") { [weak self] in if let self, self.live(entry), let clip = self.model.prepareSnippet(entry) { self.model.restoreClip(clip) } }
                }
            }
            if !model.favoritesOnly { add("移除记录") { [weak self] in self?.model.deleteClip(entry.id) } }
        }
        final class Closure: NSObject { let body: () -> Void; init(_ body: @escaping () -> Void) { self.body = body } }
        @objc private func menuAction(_ sender: NSMenuItem) { (sender.representedObject as? Closure)?.body() }
        func menuDidClose(_ menu: NSMenu) { DispatchQueue.main.async { menu.removeAllItems() } }
    }
    func makeCoordinator() -> Coordinator { Coordinator(model, thumbnails: rows.thumbnails) }
    func makeNSView(context: Context) -> NSScrollView {
        let table = context.coordinator.table
        table.addTableColumn(NSTableColumn(identifier: .init("history")))
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil; table.style = .plain; table.rowHeight = 49
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.allowsMultipleSelection = true
        table.backgroundColor = .clear
        table.target = context.coordinator; table.doubleAction = #selector(Coordinator.copySelected)
        table.delegate = context.coordinator; table.dataSource = context.coordinator
        let menu = NSMenu(); menu.delegate = context.coordinator; table.menu = menu
        table.setAccessibilityLabel("剪贴板历史列表")
        let scroll = NSScrollView()
        scroll.documentView = table; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        return scroll
    }
    func updateNSView(_ nsView: NSScrollView, context: Context) { context.coordinator.install(rows) }
}

struct ClipHistoryPage: View {
    @ObservedObject var model: Workbench
    @StateObject private var rows = ClipPageRows()
    @FocusState private var searchFocus: Bool
    private var selected: ClipRecord? { model.selection.flatMap { rows.result.indexes[$0] }.map { rows.result.entries[$0] } }
    private var filterCount: Int {
        if model.favoritesOnly { return model.snippetGroup.isEmpty ? 0 : 1 }
        return [model.clipDays > 0, !model.clipSource.isEmpty, model.clipType != nil].filter { $0 }.count
    }
    private func copy(_ entry: ClipRecord, plain: Bool = false) {
        let available = model.favoritesOnly ? entry.plain.map(model.favorites.contains) == true : model.history.records.contains { $0.id == entry.id }
        guard available, !rows.loading else { return }
        model.restoreClip(entry, plainOnly: plain)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索内容、文件名或图片文字", text: $model.query)
                        .textFieldStyle(.plain).focused($searchFocus)
                        .onSubmit {
                            if let item = selected ?? rows.result.entries.first {
                                let matches = item.matches(model.query) || (model.favoritesOnly && model.snippetLabels[item.id]?.name.localizedCaseInsensitiveContains(model.query) == true)
                                if matches { copy(item) }
                            }
                        }
                }.padding(.horizontal, 10).frame(height: 32)
                    .background(GlideStyle.field, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(GlideStyle.accent.opacity(searchFocus ? 0.55 : 0.18), lineWidth: 0.8))
                Button("快选窗") { model.pickHistory(nil) }.help("打开剪贴板快选窗")
                Toggle("记录", isOn: $model.recording).toggleStyle(.switch).controlSize(.small)
            }
            HStack(spacing: 8) {
                Picker("记录范围", selection: $model.favoritesOnly) {
                    Text("最近  \(model.history.records.count)").tag(false)
                    Text("星标  \(model.favorites.count)").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Menu {
                    if model.favoritesOnly {
                        Button("所有分组") { model.snippetGroup = "" }
                        ForEach(Array(Set(model.snippetLabels.values.map(\.group)).union(["未分组"])).sorted(), id: \.self) { group in Button(group) { model.snippetGroup = group } }
                    } else {
                        Menu("内容类型") {
                            Button("所有类型") { model.clipType = nil }
                            ForEach(ClipKind.allCases, id: \.self) { type in Button(type.rawValue) { model.clipType = type } }
                        }
                        Menu("复制时间") {
                            ForEach([0,1,7,30], id: \.self) { days in Button(days == 0 ? "所有时间" : "近 \(days) 天") { model.clipDays = days } }
                        }
                        Menu("来源应用") {
                            Button("所有来源") { model.clipSource = "" }
                            ForEach(rows.result.sources, id: \.self) { source in Button(source) { model.clipSource = source } }
                        }
                    }
                    if filterCount > 0 {
                        Divider()
                        Button("重置筛选") { model.clipType = nil; model.clipDays = 0; model.clipSource = ""; model.snippetGroup = "" }
                    }
                } label: { Label(filterCount == 0 ? "筛选" : "筛选 · \(filterCount)", systemImage: "line.3.horizontal.decrease") }.fixedSize()
                Menu {
                    if !model.queueIDs.isEmpty {
                        Button("合并复制队列") { model.mergeQueue() }
                        Button("清空顺序队列") { model.cancelQueue() }
                    }
                    Button(model.skipNextCopy ? "取消忽略" : "忽略下一次复制") { model.ignoreNextCopy() }.disabled(!model.recording)
                    Button("记录与保留设置") { model.show(.setup) }
                    Button("清空历史…", role: .destructive) { model.clearPrompt = true }.disabled(model.history.records.isEmpty)
                } label: { Image(systemName: "ellipsis") }.fixedSize().help("更多操作")
            }
            ZStack {
                ClipHistoryTable(model: model, rows: rows)
                if rows.result.entries.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: model.favoritesOnly ? "star" : "list.clipboard").font(.system(size: 26, weight: .light)).foregroundStyle(.secondary)
                        Text(rows.loading ? "正在查找…" : !model.query.isEmpty || filterCount > 0 ? "没有匹配的记录" : model.favoritesOnly ? "星标文本会保存在这里" : model.recording ? "复制内容后，可在这里找回" : "剪贴板记录已暂停").font(.callout).foregroundStyle(.secondary)
                        if !rows.loading && !model.recording && !model.favoritesOnly { Button("开启记录") { model.recording = true } }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(5).background(GlideStyle.field, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(GlideStyle.accent.opacity(0.13), lineWidth: 0.8).allowsHitTesting(false))
            HStack {
                Text(model.skipNextCopy ? "将忽略下一次复制" : model.persistentHistory ? "本机保存 · 近 \(model.clipLimits.days) 天" : "仅本次运行").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("复制纯文本") { if let selected { copy(selected, plain: true) } }.disabled(selected?.plain == nil || rows.loading)
                Button("按原格式复制") { if let selected { copy(selected) } }.disabled(selected == nil || rows.loading)
            }
        }.onAppear { rows.start(model) }
        .onDisappear { rows.stop() }
        .onReceive(NotificationCenter.default.publisher(for: .init("MacKitHistoryShown"))) { _ in model.query = ""; searchFocus = true }
    }
}
