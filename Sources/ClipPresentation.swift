import AppKit
import SwiftUI
import ImageIO

struct ClipViewFilter {
    var query = ""
    var kind: ClipKind?
    var source = ""
    var cutoff: Date?
    var group = ""
    var labels: [String: SnippetLabel] = [:]
    func matches(_ entry: ClipRecord) -> Bool {
        guard (kind == nil || kind == entry.kind), source.isEmpty || entry.source == source,
              cutoff == nil || entry.created >= cutoff!, group.isEmpty || (labels[entry.id]?.group ?? "未分组") == group else { return false }
        return query.isEmpty || entry.matches(query) || labels[entry.id]?.name.localizedCaseInsensitiveContains(query) == true ||
            labels[entry.id]?.group.localizedCaseInsensitiveContains(query) == true
    }
}

struct ClipViewResults {
    let entries: [ClipRecord]
    let ids: [String]
    let indexes: [String: Int]
    let imageIDs: Set<String>
    let sources: [String]
    static let empty = ClipViewResults(entries: [], ids: [], indexes: [:], imageIDs: [], sources: [])
}

/// Each new query invalidates pending work. Only tiny lists run inline so Return can
/// immediately take a newly copied item without waiting a run-loop turn.
final class ClipQueryRunner {
    private let queue: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.qualityOfService = .userInitiated; return q
    }()
    private var latest = UUID()
    func cancel() { latest = UUID(); queue.cancelAllOperations() }
    func run(_ records: [ClipRecord], filter: ClipViewFilter, complete: @escaping (ClipViewResults) -> Void) {
        cancel()
        let ticket = latest
        func compute(_ cancelled: () -> Bool) -> ClipViewResults? {
            var entries: [ClipRecord] = [], ids: [String] = [], indexes: [String:Int] = [:]
            var images = Set<String>(), sources = Set<String>()
            for (i, record) in records.enumerated() {
                if i % 16 == 0 && cancelled() { return nil }
                if !record.source.isEmpty { sources.insert(record.source) }
                guard filter.matches(record) else { continue }
                indexes[record.id] = entries.count
                entries.append(record); ids.append(record.id)
                if record.kind == .image { images.insert(record.id) }
            }
            return ClipViewResults(entries: entries, ids: ids, indexes: indexes, imageIDs: images, sources: sources.sorted())
        }
        if records.count <= 24, filter.query.isEmpty || records.allSatisfy({ ($0.plain?.utf8.count ?? 0) <= 4096 }) {
            if let result = compute({ false }) { complete(result) }
            return
        }
        let op = BlockOperation()
        op.addExecutionBlock { [weak self, weak op] in
            guard let op, let result = compute({ op.isCancelled }) else { return }
            DispatchQueue.main.async { [weak self] in if self?.latest == ticket { complete(result) } }
        }
        queue.addOperation(op)
    }
}

final class ClipThumbnailStore {
    private let queue: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .utility; return q
    }()
    // LRU is explicit so eviction on entry deletion is deterministic and stale thumbnails
    // cannot be reinserted by an in-flight decode after deletion or panel dismissal.
    private var cached: [String: NSImage] = [:], order: [String] = []
    private var active: [String: BlockOperation] = [:]
    private var callbacks: [String: [(NSImage?) -> Void]] = [:]
    private static let countLimit = 56
    private let maxPixels: Int
    init(maxPixels: Int = 144) { self.maxPixels = maxPixels }
    func retain(_ ids: Set<String>) {
        for id in Set(cached.keys).union(active.keys).subtracting(ids) {
            active[id]?.cancel(); active.removeValue(forKey: id); callbacks.removeValue(forKey: id)
            cached.removeValue(forKey: id)
        }
        order.removeAll { !ids.contains($0) }
    }
    func image(_ record: ClipRecord, then: @escaping (NSImage?) -> Void) {
        let id = record.id
        guard record.kind == .image, let data = record.formats.values.first else { then(nil); return }
        if let hit = cached[id] {
            order.removeAll { $0 == id }; order.append(id); then(hit); return
        }
        callbacks[id, default: []].append(then)
        guard active[id] == nil else { return }
        let op = BlockOperation(), bound = maxPixels
        active[id] = op
        op.addExecutionBlock { [weak self, weak op] in
            guard let op, !op.isCancelled else { return }
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceShouldCacheImmediately: true,
                           kCGImageSourceThumbnailMaxPixelSize: bound] as CFDictionary
            let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
            let decoded = source.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active[id] === op, !op.isCancelled else { return }
                self.active.removeValue(forKey: id)
                // Explicit bitmap keeps a 768 px preview at 768 physical pixels.
                // NSImage(cgImage:size:.zero) can cache 1536 px on a Retina display.
                let image = decoded.map { cg -> NSImage in
                    let bitmap = NSBitmapImageRep(cgImage: cg)
                    let thumbnail = NSImage(size: bitmap.size)
                    thumbnail.cacheMode = .never
                    thumbnail.addRepresentation(bitmap)
                    return thumbnail
                }
                if let image {
                    self.cached[id] = image; self.order.append(id)
                    if self.order.count > Self.countLimit { self.cached.removeValue(forKey: self.order.removeFirst()) }
                }
                let listeners = self.callbacks.removeValue(forKey: id) ?? []
                for listener in listeners { listener(image) }
            }
        }
        queue.addOperation(op)
    }
}

// Dynamic colors from the system keep inactive windows, dark appearance and contrast
// settings legible while the editor's content retains its original color.
final class ClipBadge: NSView {
    let icon = NSImageView()
    private var id = ""
    private var isThumbnail = false
    private var requested = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        icon.frame = .zero
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon); colors()
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); colors() }
    private func colors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
        icon.contentTintColor = .secondaryLabelColor
    }
    override func layout() {
        super.layout()
        // A reused table cell starts at zero size. CGRect.insetBy returns CGRect.null
        // for an undersized frame, whose infinite origin is invalid for AppKit layout.
        let pad: CGFloat = isThumbnail ? 1 : 7
        let width = max(0, bounds.width - 2 * pad), height = max(0, bounds.height - 2 * pad)
        icon.frame = NSRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
    }
    func configure(_ record: ClipRecord, thumbnails: ClipThumbnailStore) {
        let nextID = record.id
        if nextID == id && requested { return }
        id = nextID
        isThumbnail = false
        requested = record.kind == .image
        icon.image = NSImage(systemSymbolName: record.kind.icon, accessibilityDescription: record.kind.rawValue)
        icon.contentTintColor = .secondaryLabelColor
        needsLayout = true
        if record.kind == .image {
            thumbnails.image(record) { [weak self] image in
                guard let self, self.id == nextID, let image else { return }
                self.isThumbnail = true
                self.icon.contentTintColor = nil
                self.icon.image = image
                self.needsLayout = true
            }
        }
    }
    func clear() { id = ""; requested = false; isThumbnail = false; icon.image = nil }

}

enum ClipCaption {
    static func source(_ record: ClipRecord) -> String {
        if record.source == Bundle.main.bundleIdentifier { return record.inferredSource == false ? "Glide" : "" }
        let label = source(record.source)
        if record.inferredSource == false || label.isEmpty { return label }
        return "前台 " + label
    }
    static func source(_ bundle: String) -> String {
        let known = ["com.apple.finder":"Finder", "com.apple.Safari":"Safari", "com.apple.Notes":"备忘录", "com.apple.TextEdit":"文本编辑",
                     "com.google.Chrome":"Chrome", "com.apple.mail":"邮件", "com.microsoft.VSCode":"Visual Studio Code"]
        return known[bundle] ?? bundle.split(separator: ".").last.map(String.init) ?? ""
    }
    static func time(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return "昨天" }
        return date.formatted(.dateTime.month().day())
    }
}

final class HoverClipTable: NSTableView {
    var hoverRow: ((Int) -> Void)?
    private var area: NSTrackingArea?
    private var lastPoint: NSPoint?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let new = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited], owner: self, userInfo: nil)
        area = new; addTrackingArea(new)
    }
    override func mouseMoved(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
              selectedRowIndexes.count <= 1, lastPoint != event.locationInWindow else { return }
        lastPoint = event.locationInWindow
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 { hoverRow?(row) }
    }
    override func mouseExited(with event: NSEvent) { lastPoint = nil }
}

final class ClipSelectionRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
        GlideStyle.controlAccent.withAlphaComponent(0.105).setFill()
        path.fill()
        GlideStyle.controlAccent.withAlphaComponent(0.28).setStroke()
        path.lineWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1.25 : 0.65
        path.stroke()
    }
}

final class ClipPickerCell: NSTableCellView {
    let badge = ClipBadge(frame: .zero)
    let titleLine = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    let time = NSTextField(labelWithString: "")
    let star = NSButton()
    override init(frame: NSRect) {
        super.init(frame: frame)
        titleLine.font = .systemFont(ofSize: 13, weight: .medium)
        detail.font = .systemFont(ofSize: 10.5); detail.textColor = .secondaryLabelColor
        time.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular); time.textColor = .secondaryLabelColor
        time.alignment = .right
        for label in [titleLine, detail, time] { label.lineBreakMode = .byTruncatingTail; label.maximumNumberOfLines = 1 }
        star.isBordered = false; star.contentTintColor = .secondaryLabelColor; star.imagePosition = .imageOnly
        for view in [badge, titleLine, detail, time, star] as [NSView] { addSubview(view) }
    }
    override func layout() {
        super.layout()
        let w = bounds.width, mid = bounds.midY
        let starSize: CGFloat = 21
        star.frame = NSRect(x: w - 8 - starSize, y: mid - 11, width: starSize, height: 22)
        let trailing = w - 10 - starSize - 5
        let clockWidth: CGFloat = time.stringValue.isEmpty ? 0 : 65
        time.frame = NSRect(x: trailing - clockWidth, y: mid - 8, width: clockWidth, height: 16)
        badge.frame = NSRect(x: 8, y: mid - 17.5, width: 46, height: 35)
        let leading = badge.frame.maxX + 11
        let textWidth = max(0, time.frame.minX - leading - 10)
        let titleY = isFlipped ? mid - 16 : mid - 1
        let detailY = isFlipped ? mid + 2 : mid - 16
        titleLine.frame = NSRect(x: leading, y: titleY, width: textWidth, height: 17)
        detail.frame = NSRect(x: leading, y: detailY, width: textWidth, height: 14)
    }
    func clear() {
        badge.clear(); titleLine.stringValue = ""; detail.stringValue = ""; time.stringValue = ""; toolTip = nil
    }
    required init?(coder: NSCoder) { nil }
}

struct ClipTablePosition {
    let selected: [String]
    let anchor: String?
    let offset: CGFloat
    init(table: NSTableView, ids: [String], preserve: Bool) {
        let y = table.enclosingScrollView?.contentView.bounds.minY ?? 0
        let row = table.row(at: NSPoint(x: 2, y: y + 1))
        anchor = preserve && ids.indices.contains(row) ? ids[row] : nil
        offset = row < 0 ? 0 : y - table.rect(ofRow: row).minY
        selected = preserve ? table.selectedRowIndexes.compactMap { ids.indices.contains($0) ? ids[$0] : nil } : []
    }
    @discardableResult
    func restore(table: NSTableView, result: ClipViewResults, preferred: Int?, selectFirst: Bool) -> Int? {
        let rows = IndexSet(selected.compactMap { result.indexes[$0] })
        let resolved = preferred.flatMap { rows.isEmpty || rows.contains($0) ? $0 : nil } ?? rows.first ?? (selectFirst && !result.ids.isEmpty ? 0 : nil)
        if !rows.isEmpty { table.selectRowIndexes(rows, byExtendingSelection: false) }
        else if let resolved { table.selectRowIndexes(IndexSet(integer: resolved), byExtendingSelection: false) }
        else { table.deselectAll(nil) }
        if let anchor, let row = result.indexes[anchor], let scroll = table.enclosingScrollView {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: table.rect(ofRow: row).minY + offset))
            scroll.reflectScrolledClipView(scroll.contentView)
        } else if let resolved { table.scrollRowToVisible(resolved) }
        return resolved
    }
}

final class ClipSurface: NSView {
    var isSearchField = false
    var focused = false { didSet { needsDisplay = true } }
    override var isOpaque: Bool { !isSearchField }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSearchField {
                let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.6, dy: 0.6), xRadius: 7, yRadius: 7)
                NSColor(GlideStyle.field).setFill(); outline.fill()
                GlideStyle.controlAccent.withAlphaComponent(focused ? 0.48 : 0.20).setStroke()
                outline.lineWidth = focused ? 1.15 : 0.8; outline.stroke()
            } else { NSColor(GlideStyle.surface).setFill(); NSBezierPath(rect: dirtyRect).fill() }
        }
    }
}
