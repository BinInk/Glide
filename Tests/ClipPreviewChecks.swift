import AppKit
import Carbon

func checkClipPreview(in directory: URL) throws {
    let suite = "MacKit.ClipPreview." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally(); prefs.removePersistentDomain(forName: suite) }
    let model = Workbench(board: board, preferences: prefs,
                          recorder: ScreenRecorder(draftFolder: directory.appendingPathComponent("clip-preview/drafts")),
                          clipboardStore: directory.appendingPathComponent("clip-preview/history.sqlite3"))
    model.recording = false
    model.autoPaste = false
    var annotationOpened = false
    model.openAnnotation = { annotationOpened = true }
    func wait(_ message: String, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(5)
        while Date() < until && !condition() { RunLoop.main.run(until: Date().addingTimeInterval(0.012)) }
        precondition(condition(), message)
    }
    let png = AnnotationPractice.image()!
    var image = ClipRecord(kind: .image, plain: nil, formats: [NSPasteboard.PasteboardType.png.rawValue: png],
                           title: "图片 · 工作坊")
    image.indexed = true
    image.recognized = "工作坊报名确认\n场次   产品设计工作坊"
    let text = ClipRecord.text(String(repeating: "🚲 路线安排\n", count: 560) + "周六 18:30 在西门集合")!
    model.history = History(restored: [image, text])
    let picker = ClipboardPicker(model: model)
    picker.present(returnTo: .current)
    let window = NSApp.windows.first { $0.title == "剪贴板历史" && $0.isVisible }!
    func children(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(children) }
    let content = window.contentView!
    let table = children(content).compactMap { $0 as? HoverClipTable }.first!
    let search = children(content).compactMap { $0 as? NSSearchField }.first!
    let preview = children(content).compactMap { $0 as? ClipPreviewPane }.first!
    let body = children(preview).compactMap { $0 as? NSTextView }.first!
    let picture = children(preview).compactMap { $0 as? NSImageView }.first!
    let edit = children(preview).compactMap { $0 as? NSButton }.first { $0.title == "标注" }!
    func key(_ code: Int, _ flags: NSEvent.ModifierFlags = [], _ characters: String = "") {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code))!
        window.sendEvent(event)
    }
    let width = window.frame.width
    let editor = search.currentEditor() as! NSTextView
    precondition(preview.isHidden && preview.id == nil)
    key(kVK_ANSI_Y, .command, "y")
    wait("image preview loaded") { picture.image != nil }
    content.layoutSubtreeIfNeeded()
    precondition(!preview.isHidden && window.frame.width > width && content.fittingSize.width <= content.bounds.width + 1)
    precondition(window.firstResponder === editor && body.string == image.recognized)
    let pixels = picture.image!.representations.first!.pixelsWide
    precondition((145...768).contains(pixels))
    precondition(window.makeFirstResponder(body))
    body.setSelectedRange((body.string as NSString).range(of: "产品设计"))
    key(kVK_ANSI_C, .command, "c")
    precondition(window.isVisible && board.string(forType: .string) == "产品设计" && model.history.records.count == 2)
    key(kVK_DownArrow)
    precondition(preview.selection == nil)
    precondition(preview.id == text.id && body.string == text.plain && picture.image == nil)
    key(kVK_UpArrow)
    table.selectRowIndexes(IndexSet([0,1]), byExtendingSelection: false)
    precondition(preview.id == nil && body.string.isEmpty && edit.isHidden)
    preview.onEdit?()
    precondition(!model.busy && !annotationOpened)
    table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    search.stringValue = "西门"
    picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
    wait("matched text scrolled into view") {
        content.layoutSubtreeIfNeeded()
        return preview.id == text.id && body.visibleRect.minY > 0
    }
    let match = (body.string as NSString).range(of: "西门")
    precondition(body.textStorage?.attribute(.backgroundColor, at: match.location, effectiveRange: nil) != nil)
    precondition(window.makeFirstResponder(body))
    body.setSelectedRange(match)
    body.copy(nil)
    precondition(board.string(forType: .string) == "西门" && model.history.records.count == 2)
    window.makeFirstResponder(search)
    search.stringValue = "工作坊"
    picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
    wait("OCR search preview") { preview.id == image.id && body.string == image.recognized }
    key(kVK_Return, .option)
    precondition(!window.isVisible && preview.isHidden && preview.id == nil && body.string.isEmpty && picture.image == nil)
    precondition(board.string(forType: .string) == image.recognized && board.data(forType: .png) == nil)
    precondition(window.frame.width == width && model.history.records.count == 2)
    picker.present(returnTo: .current)
    precondition(preview.isHidden)
    picker.togglePreview()
    precondition(preview.id == image.id && !edit.isHidden)
    precondition(window.makeFirstResponder(body))
    body.setSelectedRange((body.string as NSString).range(of: "产品设计"))
    let revision = board.changeCount
    model.deleteClip(image.id)
    key(kVK_ANSI_C, .command, "c")
    precondition(board.changeCount == revision)
    preview.onEdit?()
    precondition(window.isVisible && !model.busy && !annotationOpened)
    wait("removed image purged") { preview.id == text.id && picture.image == nil }
    model.history = History(restored: [image])
    wait("image alone") { preview.id == image.id && picture.image != nil }
    edit.performClick(nil)
    wait("selected image opens annotation") { annotationOpened }
    precondition(!window.isVisible && preview.isHidden && model.annotation.image != nil)
    precondition(board.string(forType: .string) == image.recognized)
    picker.present(returnTo:.current)
    picker.togglePreview()
    let previewWrite = children(preview).compactMap { $0 as? NSButton }.first { $0.title == "AI 写作" }!
    precondition(!previewWrite.isHidden && window.makeFirstResponder(body))
    body.setSelectedRange((body.string as NSString).range(of:"产品设计"))
    model.show = { model.page = $0 }
    let countBefore = board.changeCount
    previewWrite.performClick(nil)
    precondition(!window.isVisible && model.page == .channels && model.channels.section == .writing)
    precondition(model.channels.prompt == "产品设计" && !model.channels.working && model.channels.usage.count == 0)
    precondition(countBefore == board.changeCount)
    picker.present(returnTo:.current)
    picker.togglePreview()
    let smart = children(preview).compactMap { $0 as? NSButton }.first { $0.title == "快选" }!
    precondition(!smart.isHidden && window.makeFirstResponder(body))
    body.setSelectedRange((body.string as NSString).range(of:"产品设计"))
    smart.performClick(nil)
    wait("smart preview selection") { model.content.output == "产品设计" }
    precondition(!window.isVisible && board.changeCount == countBefore)
    model.content.close()
    var selected = ""
    model.selectionForText = { selected = $0 }
    picker.present(returnTo:.current)
    picker.togglePreview()
    precondition(window.makeFirstResponder(body))
    body.setSelectedRange((body.string as NSString).range(of:"产品设计"))
    key(kVK_ANSI_L,.command,"l")
    wait("selection toolbar from OCR") { selected == "产品设计" }
    precondition(!window.isVisible && board.changeCount == countBefore)
    let bar = SelectionBar(bench:model,snapshot:try SelectionSnapshot(selected))
    bar.performAction(.search)
    precondition(bar.confirmingSearch)
    bar.backOrClose()
    precondition(!bar.confirmingSearch && bar.snapshot?.text == selected)
    bar.performAction(.polish)
    precondition(model.channels.prompt.contains("产品设计") && !model.channels.working && model.channels.usage.count == 0)
    precondition(countBefore == board.changeCount)
    print("PASS: ⌘L from OCR selection, Esc backs out of search and polish enters preview without a request")
    let path = directory.appendingPathComponent("附图.png")
    try png.write(to:path)
    let file = ClipRecord(kind:.files,plain:nil,files:[ShelfEntry(path)!],title:"附图")
    model.history = History(restored:[image,file])
    picker.present(returnTo:.current)
    wait("mixed history ready") { table.numberOfRows == 2 }
    table.selectRowIndexes(IndexSet([0,1]),byExtendingSelection:false)
    key(kVK_ANSI_E,.command,"e")
    wait("⌘E mixed image selection") { model.clipBatch.rows.count == 2 }
    let batch = NSApp.windows.first { $0.isVisible && $0.title == "多图处理" }!
    precondition(!window.isVisible && board.changeCount == countBefore)
    let initial = model.clipBatch.rows.first!.id
    model.clipBatch.move(1)
    precondition(model.clipBatch.rows.last!.id == initial)
    model.deleteClip(image.id)
    wait("changed history invalidates batch") { model.clipBatch.rows.isEmpty }
    batch.close()
    print("PASS: clipboard preview selection to smart action, ⌘E mixed file + image, reorder, invalidate on deletion without changing clipboard")
    print("PASS: clipboard OCR selection to AI writing without clipboard change or request")
    print("PASS: clipboard preview ⌘Y, keyboard focus, bounded image, multiselect, CJK match, ⌥↩ OCR, ⌘C fragments, deletion, dismissal and annotation handoff")
}
