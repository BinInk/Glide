import AppKit
import ImageIO

func checkTypedClipboard(in directory: URL) throws {
    let pool = NSPasteboard.withUniqueName()
    let suite = "MacKitTypedClips." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { pool.releaseGlobally(); prefs.removePersistentDomain(forName: suite) }
    let store = directory.appendingPathComponent("历史夹具/history.sqlite3")
    func create() -> Workbench {
        Workbench(board: pool, preferences: prefs, recorder: ScreenRecorder(draftFolder: directory.appendingPathComponent("drafts")), clipboardStore: store)
    }
    let model = create()
    model.recording = true
    model.setPersistence(true)
    func capture(_ item: NSPasteboardItem, source: String = "sample.writer") {
        pool.clearContents()
        precondition(pool.writeObjects([item]))
        model.refreshHistory(source: source)
    }
    func sample(_ text: String) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        return item
    }
    let phrase = "吃饭时见 🥗"
    let rtf = try NSAttributedString(string: phrase, attributes: [.font: NSFont.boldSystemFont(ofSize: 16)]).data(from: NSRange(location: 0, length: (phrase as NSString).length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    let rich = sample(phrase)
    rich.setData(rtf, forType: .rtf)
    rich.setString("<b>吃饭时见 🥗</b>", forType: .html)
    capture(rich)
    let richRecord = model.history.records[0]
    precondition(richRecord.kind == .rich && richRecord.source == "sample.writer")
    precondition(richRecord.inferredSource == false && ClipCaption.source(richRecord) == "writer")
    var inferred = richRecord
    inferred.inferredSource = true
    precondition(ClipCaption.source(inferred) == "前台 writer")
    precondition(model.restoreClip(richRecord) && pool.data(forType: .rtf) == rtf && pool.types?.contains(.html) == true)
    precondition(model.restoreClip(richRecord, plainOnly: true))
    precondition(pool.string(forType: .string) == phrase && pool.types?.contains(.rtf) == false && pool.types?.contains(.html) == false)
    let urlItem = sample("工作坊网址")
    urlItem.setString("https://example.org/sample", forType: .URL)
    capture(urlItem)
    let link = model.history.records[0]
    precondition(link.kind == .link && model.restoreClip(link))
    precondition(pool.string(forType: .URL) == "https://example.org/sample")

    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    image.setColor(NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 0), atX: 0, y: 0)
    image.setColor(NSColor(deviceRed: 0.2, green: 0.4, blue: 0.9, alpha: 1), atX: 1, y: 1)
    let png = image.representation(using: .png, properties: [:])!
    let pngItem = NSPasteboardItem()
    pngItem.setData(png, forType: .png)
    capture(pngItem)
    let imageRecord = model.history.records[0]
    precondition(imageRecord.kind == .image && model.restoreClip(imageRecord))
    precondition(pool.data(forType: .png) == png && NSBitmapImageRep(data: pool.data(forType: .png)!)?.colorAt(x: 0, y: 0)?.alphaComponent == 0)

    let file = directory.appendingPathComponent("剪贴板样例.txt")
    let second = directory.appendingPathComponent("第二项.md")
    try Data("original".utf8).write(to: file)
    try Data("other".utf8).write(to: second)
    pool.clearContents()
    precondition(pool.writeObjects([file as NSURL, second as NSURL]))
    model.refreshHistory(source: "com.apple.finder")
    let fileRecord = model.history.records[0]
    precondition(fileRecord.kind == .files && fileRecord.files.count == 2)
    precondition(model.restoreClip(fileRecord) && pool.pasteboardItems?.count == 2)
    try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("original"))
    try Data("replacement".utf8).write(to: file)
    pool.clearContents()
    pool.setString("previous content", forType: .string)
    precondition(!model.restoreClip(fileRecord) && pool.string(forType: .string) == "previous content")
    model.setExcluded("sample.private", excluded: true)
    capture(sample("PRIVATE-SOURCE"), source: "sample.private")
    let marked = sample("PRIVATE-MARK")
    marked.setString("yes", forType: .init("org.nspasteboard.ConcealedType"))
    capture(marked)
    model.ignoreNextCopy()
    capture(sample("PRIVATE-SKIP"))
    model.recording = false
    capture(sample("PRIVATE-PAUSE"))
    model.recording = true
    model.refreshHistory(source: "sample.writer")
    precondition(model.history.records.count == 4)
    let fresh = create()
    precondition(fresh.history.records.map(\.id) == model.history.records.map(\.id))
    precondition(fresh.history.records.allSatisfy { !($0.plain ?? "").contains("PRIVATE") })
    precondition(fresh.restoreClip(fresh.history.records[1]) && pool.data(forType: .png) == png)

    model.setClipLimits(ClipLimits(days: 1, count: 2, megabytes: 16))
    precondition(model.history.records.count == 2 && create().history.records.count == 2)
    capture(sample("重排样例"))
    capture(sample("重排示例二"))
    capture(sample("重排样例"))
    precondition(model.history.entries == ["重排样例", "重排示例二"])
    model.clearClips()
    precondition(model.history.records.isEmpty && create().history.records.isEmpty)
    let invoice = NSImage(size: CGSize(width: 720, height: 120))
    invoice.lockFocus()
    NSColor.white.setFill()
    NSBezierPath(rect: CGRect(origin: .zero, size: invoice.size)).fill()
    ("ORDER 781923" as NSString).draw(at: CGPoint(x: 25, y: 30), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])
    invoice.unlockFocus()
    let invoiceItem = NSPasteboardItem()
    invoiceItem.setData(invoice.tiffRepresentation!, forType: .tiff)
    let ocrStart = Date()
    capture(invoiceItem, source: "test.invoice")
    let deadline = Date().addingTimeInterval(20)
    while model.clipRows(starred: false, query: "781923").isEmpty && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    model.clipType = .image
    model.clipSource = "test.invoice"
    model.clipDays = 1
    precondition(model.clipRows(starred: false, query: "781923").count == 1,
        "test invoice lookup failed after \(Date().timeIntervalSince(ocrStart))s, indexed \(String(describing:model.history.records.first?.indexed)), recognized \(model.history.records.first?.recognized.count ?? -1) characters")
    print(String(format: "BENCH clipboard local invoice OCR %.1f ms", -ocrStart.timeIntervalSinceNow * 1000))
    let repeated = NSPasteboardItem()
    repeated.setData(invoiceItem.data(forType:.tiff)!,forType:.tiff)
    capture(repeated, source: "test.duplicate")
    precondition(model.history.records.first?.indexed == true)
    precondition(model.history.records.first?.recognized.contains("781923") == true)
    precondition(model.history.records.first?.source == "test.duplicate")
    let indexed = create()
    precondition(indexed.clipRows(starred: false, query: "781923").count == 1)
    model.deleteClip(model.history.records[0].id)
    precondition(create().clipRows(starred: false, query: "781923").isEmpty)
    model.setClipLimits(ClipLimits(days: 1, count: 100, megabytes: 16))
    for text in ["地址", "姓名", "电话"] { model.history.add(text) }
    let three = Array(model.history.records.prefix(3).reversed())
    for item in three { model.addToQueue(item) }
    precondition(model.queuedRecords.map(\.id) == three.map(\.id))
    model.mergeQueue()
    precondition(pool.string(forType: .string) == "地址\n姓名\n电话")
    let picker = ClipboardPicker(model: model)
    model.autoPaste = false
    picker.present(returnTo: NSRunningApplication.current)
    let panel = NSApp.windows.first { $0.title == "剪贴板历史" && $0.isVisible }!
    func press(_ code: UInt16, characters: String = "", flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: panel.windowNumber,
                                     context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        panel.sendEvent(event)
    }
    press(20, characters: "3", flags: .command)
    press(36)
    precondition(pool.string(forType: .string) == "地址" && model.queuedRecords.count == 2 && !panel.isVisible)
    picker.present(returnTo: NSRunningApplication.current)
    press(36)
    precondition(pool.string(forType: .string) == "姓名" && model.queuedRecords.count == 1)
    model.cancelQueue()
    precondition(pool.string(forType: .string) == "姓名")
    let template = "{{姓名}}，见面日期 {{日期}}。"
    let group = SnippetLabel(name: "约见", group: "项目协作")
    precondition(model.saveSnippet(original: template, text: template, label: group))
    model.snippetGroup = group.group
    precondition(model.clipRows(starred: true, query: group.name).count == 1)
    precondition(create().snippetLabels[ClipRecord.text(template)!.id] == group)
    let text = SnippetTemplate.render(template, values: ["姓名": "小文{{日期}}"])
    precondition(text.hasPrefix("小文{{日期}}，见面日期 ") && text != template && SnippetTemplate.variables(in: template) == ["姓名", "日期"])
    model.setPersistence(false)
    precondition(!FileManager.default.fileExists(atPath: store.path))
    let expired = ClipRecord(kind: .text, plain: "old", title: "old", created: Date(timeIntervalSince1970: 1000))
    let bounded = ClipArchive(url: directory.appendingPathComponent("检索夹具/history.sqlite3"))
    try bounded.update([expired], remove: [])
    let retained = try bounded.load(limits: ClipLimits(days: 1, count: 10, megabytes: 16))
    precondition(retained.records.isEmpty)
    let records = (0..<10_000).compactMap { ClipRecord.text("中文条目-\($0)", source: "fixture") }
    try bounded.update(records, remove: [])
    let many = try bounded.load(limits: ClipLimits(days: 1, count: 10_000, megabytes: 32))
    precondition(many.records.count == 10_000 && many.records.filter { $0.matches("条目-9987 fixture") }.count == 1)
    prefs.set(true, forKey: "clipPersistence")
    prefs.set(10000, forKey: "clipCountLimit")
    let large = Workbench(board: pool, preferences: prefs, recorder: ScreenRecorder(draftFolder: directory.appendingPathComponent("drafts")), clipboardStore: bounded.url)
    let browser = ClipboardPicker(model: large)
    browser.present(returnTo: NSRunningApplication.current)
    let window = NSApp.windows.first { $0.title == "剪贴板历史" && $0.isVisible }!
    func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    let table = views(window.contentView!).compactMap { $0 as? NSTableView }.first!
    let search = views(window.contentView!).compactMap { $0 as? NSSearchField }.first!
    let rowsDeadline = Date().addingTimeInterval(5)
    while table.numberOfRows != 10000 && Date() < rowsDeadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(table.numberOfRows == 10000)
    table.scrollRowToVisible(9999)
    search.stringValue = "9987 fixture"
    browser.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
    let queryDeadline = Date().addingTimeInterval(5)
    while table.numberOfRows != 1 && Date() < queryDeadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(table.numberOfRows == 1)
    let select = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 0, windowNumber: window.windowNumber,
                                  context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 36)!
    window.sendEvent(select)
    precondition(pool.string(forType: .string) == "中文条目-9987" && !window.isVisible)
    try bounded.erase()
    print("PASS: typed clipboard original/plain restoration, transparency, file identity, exclusion, retention and 10,000-record search")
}
