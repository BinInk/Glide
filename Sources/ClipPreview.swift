import AppKit

// Route AppKit's standard Copy action through the same validity and privacy checks
// as the keyboard shortcut. Don't expose a stale selection through services or drag.
private final class ClipPreviewText: NSTextView {
    var copyAction: (() -> Void)?
    override func copy(_ sender: Any?) { copyAction?() }
    override func menu(for event: NSEvent) -> NSMenu? { nil }
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [] }
    override func dragSelection(with event: NSEvent, offset mouseOffset: NSSize, slideBack: Bool) -> Bool { false }
}

/// The right pane is transient. Never load HTML, linked resources or file contents.
final class ClipPreviewPane: NSView, NSTextViewDelegate {
    private let heading = NSTextField(labelWithString: "")
    private let stamp = NSTextField(labelWithString: "")
    private let images = ClipThumbnailStore(maxPixels: 768)
    private let image = NSImageView()
    private let scroll = NSScrollView()
    private let body = ClipPreviewText()
    private let copyPart = NSButton(title: "复制选段  ⌘C", target: nil, action: nil)
    private let note = NSTextField(labelWithString: "")
    private let extract = NSButton(title: "", target: nil, action: nil)
    private let smart = NSButton(title:"快选",target:nil,action:nil)
    private let selectionTools = NSButton(title:"划词",target:nil,action:nil)
    private let write = NSButton(title:"AI 写作",target:nil,action:nil)
    private let edit = NSButton(title: "标注", target: nil, action: nil)
    private var isImage = false
    private var query = ""
    private var position: NSRange?
    private(set) var id: String?
    private(set) var created: Date?
    var onExtract: (() -> Void)?
    var onSmart: (() -> Void)?
    var onSelection: (() -> Void)?
    var onWrite: (() -> Void)?
    var onEdit: (() -> Void)?
    var onCopyPart: (() -> Void)?
    var hasFocus: Bool { window?.firstResponder === body }
    var selection: String? {
        let text = body.string
        guard let range = Range(body.selectedRange(), in: text), !range.isEmpty else { return nil }
        return String(text[range])
    }
    func clearSelection() {
        body.setSelectedRange(NSRange(location: 0, length: 0))
        copyPart.isHidden = true
        needsLayout = true
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        copyPart.isHidden = body.selectedRange().length == 0
        needsLayout = true
    }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        heading.font = .systemFont(ofSize: 14, weight: .medium)
        for field in [stamp, note] {
            field.font = .systemFont(ofSize: 11)
            field.textColor = .secondaryLabelColor
        }
        for field in [heading, stamp, note] { field.lineBreakMode = .byTruncatingTail }
        image.imageScaling = .scaleProportionallyUpOrDown
        image.setAccessibilityLabel("图片预览")
        image.wantsLayer = true
        image.layer?.masksToBounds = true
        image.layer?.cornerRadius = 4
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        body.drawsBackground = false
        body.isEditable = false
        body.isSelectable = true
        body.delegate = self
        body.selectedTextAttributes = [.backgroundColor: NSColor.labelColor.withAlphaComponent(0.2), .foregroundColor: NSColor.labelColor]
        body.copyAction = { [weak self] in self?.onCopyPart?() }
        copyPart.isHidden = true
        copyPart.action = #selector(copySelectedPart)
        body.isRichText = false
        body.isVerticallyResizable = true
        body.isHorizontallyResizable = false
        body.autoresizingMask = [.width]
        body.textContainer?.widthTracksTextView = true
        body.textContainer?.lineFragmentPadding = 0
        body.textContainerInset = .zero
        body.setAccessibilityLabel("内容预览")
        scroll.documentView = body
        for button in [edit, extract, copyPart, write, smart, selectionTools] {
            button.bezelStyle = .accessoryBarAction
            button.contentTintColor = GlideStyle.controlAccent
            button.controlSize = .small
            button.target = self
        }
        edit.image = NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: nil)
        edit.imagePosition = .imageLeading
        edit.toolTip = "在标注窗口打开这张图片"
        selectionTools.action = #selector(openSelection)
        selectionTools.toolTip = "用选段或全文翻译、朗读或复制 · ⌘L"
        smart.action = #selector(showSmart)
        smart.toolTip = "处理当前选段或整条内容 · ⌘E"
        write.action = #selector(prepareWriting)
        write.toolTip = "预览选段或全文，确认后才发送"
        edit.action = #selector(editImage)
        extract.action = #selector(extractText)
        for view in [heading, stamp, image, scroll, note, edit, extract, copyPart, write, smart, selectionTools] as [NSView] { addSubview(view) }
    }
    required init?(coder: NSCoder) { nil }
    @objc private func copySelectedPart() { onCopyPart?() }
    @objc private func extractText() { onExtract?() }
    @objc private func openSelection() { onSelection?() }
    @objc private func showSmart() { onSmart?() }
    @objc private func prepareWriting() { onWrite?() }
    @objc private func editImage() { onEdit?() }
    func page(_ down: Bool) {
        if down { scroll.pageDown(nil) } else { scroll.pageUp(nil) }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 16, width: 1 / (window?.backingScaleFactor ?? 1), height: max(0, bounds.height - 32)).fill()
    }
    override func layout() {
        super.layout()
        let w = max(0, bounds.width - 32)
        let editWidth: CGFloat = edit.isHidden ? 0 : 60
        edit.frame = NSRect(x: bounds.width - editWidth - 12, y: 12, width: editWidth, height: 25)
        let writingWidth: CGFloat = write.isHidden ? 0 : 70
        write.frame = NSRect(x: bounds.width - writingWidth - editWidth - 14, y:12, width:writingWidth,height:25)
        smart.frame = NSRect(x:bounds.width - writingWidth - editWidth - 66,y:12,width:52,height:25)
        let selectionWidth:CGFloat = selectionTools.isHidden ? 0 : 51
        selectionTools.frame = NSRect(x:smart.frame.minX-selectionWidth,y:12,width:selectionWidth,height:25)
        heading.frame = NSRect(x:16,y:15,width:max(0,selectionTools.frame.minX-20),height:20)
        copyPart.frame = NSRect(x: bounds.width - 124, y: 35, width: 112, height: 24)
        stamp.frame = NSRect(x: 16, y: 39, width: max(0, w - (copyPart.isHidden ? 0 : 116)), height: 16)
        let photoHeight = max(0, min(w * 0.64, bounds.height - 182))
        image.frame = NSRect(x: 16, y: 68, width: w, height: photoHeight)
        let actionY = image.frame.maxY + 9
        let actionWidth: CGFloat = extract.isHidden ? 0 : 114
        note.frame = NSRect(x: 16, y: actionY + 5, width: max(0, w - actionWidth), height: 16)
        extract.frame = NSRect(x: bounds.width - actionWidth - 12, y: actionY, width: actionWidth, height: 25)
        let top = isImage ? actionY + 32 : 68
        scroll.frame = NSRect(x: 16, y: top, width: w, height: max(0, bounds.height - top - 16))
        if let position, w > 0 {
            self.position = nil
            body.scrollRangeToVisible(position)
        }
    }

    func show(_ entry: ClipRecord?, query: String, canPaste: Bool, multiple: Bool = false) {
        let changed = id != entry?.id || created != entry?.created
        id = entry?.id
        created = entry?.created
        isImage = entry?.kind == .image
        image.isHidden = !isImage
        smart.isHidden = entry == nil
        edit.isHidden = !isImage
        write.isHidden = (isImage ? entry?.recognized : entry?.plain)?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty != false
        selectionTools.isHidden = write.isHidden
        note.isHidden = !isImage
        if changed || !isImage {
            image.image = nil
            images.retain([])
        }
        guard let entry else {
            heading.stringValue = multiple ? "已选多项" : "预览"
            stamp.stringValue = multiple ? "选择一条记录查看内容" : "没有可预览的内容"
            extract.isHidden = true
            setText("", query: "", force: true)
            needsLayout = true
            return
        }
        body.isSelectable = isImage || entry.plain != nil
        stamp.stringValue = [ClipCaption.source(entry), entry.created.formatted(date: .abbreviated, time: .shortened)]
            .filter { !$0.isEmpty }.joined(separator: "  ·  ")
        heading.stringValue = entry.kind.rawValue
        extract.isHidden = !isImage || entry.recognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        extract.title = canPaste ? "粘贴文字  ⌥↩" : "复制文字  ⌥↩"
        let text: String
        switch entry.kind {
        case .image:
            heading.stringValue = entry.title
            if changed {
                images.image(entry) { [weak self] result in
                    guard let self, self.id == entry.id, self.created == entry.created else { return }
                    self.image.image = result
                    if result == nil { self.heading.stringValue = "图片无法预览" }
                }
            }
            text = entry.recognized
            if extract.isHidden { note.stringValue = entry.indexed ? "未识别到文字" : "正在识别文字…" }
            else { note.stringValue = text.count >= 4096 ? "识别结果 · 前 4096 字" : "图片文字" }
        case .files:
            heading.stringValue = "文件 · \(entry.files.count) 项"
            text = entry.files.map { ($0.url.path as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n\n")
        default:
            text = entry.plain ?? "此片段没有纯文本预览，按回车取回原格式。"
        }
        setText(text, query: query, force: changed)
        needsLayout = true
    }

    /// Match UTF-16 ranges rather than character offsets so mixed emoji and CJK
    /// scroll to the right paragraph. Keep the current scroll on unrelated inserts.
    private func setText(_ text: String, query: String, force: Bool) {
        guard force || body.string != text || self.query != query else { return }
        clearSelection()
        self.query = query
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.lineBreakMode = .byWordWrapping
        let size: CGFloat = isImage ? 12 : 13
        let content = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        var first: NSRange?
        for term in query.split(whereSeparator: \.isWhitespace).prefix(8) {
            guard let found = text.localizedStandardRange(of: String(term)) else { continue }
            let range = NSRange(found, in: text)
            content.addAttributes([.backgroundColor: NSColor.labelColor.withAlphaComponent(0.14),
                                   .font: NSFont.systemFont(ofSize: size, weight: .semibold)], range: range)
            if first == nil || range.location < first!.location { first = range }
        }
        body.textStorage?.setAttributedString(content)
        body.scroll(.zero)
        position = first
    }
}
