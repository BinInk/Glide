import AppKit
import Carbon
import SwiftUI

func checkClipboardPolish(in directory: URL) throws {
    let suite = "MacKit.ClipInteraction." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally(); prefs.removePersistentDomain(forName: suite) }
    let db = directory.appendingPathComponent("clipboard-polish/history.sqlite3")
    func make() -> Workbench {
        Workbench(board: board, preferences: prefs, recorder: ScreenRecorder(draftFolder: directory.appendingPathComponent("clipboard-polish/drafts")), clipboardStore: db)
    }
    func waitFor(_ message: String, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(8)
        while Date() < until && !condition() { RunLoop.main.run(until: Date().addingTimeInterval(0.012)) }
        precondition(condition(), message)
    }
    func children(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(children) }
    let model = make()
    let emptyBadge = ClipBadge(frame: .zero)
    emptyBadge.configure(ClipRecord.text("空尺寸测试")!, thumbnails: ClipThumbnailStore())
    emptyBadge.layout()
    precondition(emptyBadge.icon.frame.origin.x.isFinite && emptyBadge.icon.frame.origin.y.isFinite)
    model.autoPaste = false
    let entries = (0..<78).compactMap { ClipRecord.text("第 \($0) 项 · 会议时间", source: "com.apple.Notes") }
    model.history = History(restored: entries)
    let picker = ClipboardPicker(model: model)
    picker.present(returnTo: .current)
    let window = NSApp.windows.first { $0.title == "剪贴板历史" && $0.isVisible }!
    let content = window.contentView!
    let table = children(content).compactMap { $0 as? HoverClipTable }.first!
    let search = children(content).compactMap { $0 as? NSSearchField }.first!
    let scroll = table.enclosingScrollView!
    waitFor("picker rows loaded") { table.numberOfRows == entries.count }
    table.scrollRowToVisible(38)
    table.selectRowIndexes(IndexSet([35, 37]), byExtendingSelection: false)
    let first = table.row(at: NSPoint(x: 2, y: scroll.contentView.bounds.minY + 1))
    let offset = scroll.contentView.bounds.minY - table.rect(ofRow: first).minY
    model.history.add("新到内容")
    _ = model.history.index("索引更新", id: entries[37].id, created: entries[37].created)
    waitFor("incoming + OCR preserve selection") { table.numberOfRows == 79 && table.selectedRowIndexes == IndexSet([36, 38]) }
    precondition(table.row(at: NSPoint(x: 2, y: scroll.contentView.bounds.minY + 1)) == first + 1)
    precondition(abs(scroll.contentView.bounds.minY - table.rect(ofRow: first + 1).minY - offset) < 2)
    func key(_ code: Int, flags: NSEvent.ModifierFlags = []) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                 windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(code))!
        window.sendEvent(e)
    }
    func hover(row: Int) {
        let point = table.convert(NSPoint(x: 24, y: table.rect(ofRow: row).midY), to: nil)
        let e = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 5, clickCount: 0, pressure: 0)!
        table.mouseMoved(with: e)
    }
    hover(row: 37)
    precondition(table.selectedRowIndexes == IndexSet([36, 38]), "hover must preserve multiselect")
    table.selectRowIndexes(IndexSet(integer: 36), byExtendingSelection: false)
    window.makeFirstResponder(search)
    let editor = search.currentEditor() as! NSTextView
    hover(row: 39)
    precondition(table.selectedRow == 39 && window.firstResponder === editor, "hover must preserve typing focus")
    let revision = board.changeCount
    for special in [kVK_DownArrow, kVK_Return] {
        editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(editor.hasMarkedText())
        let current = table.selectedRow
        hover(row: 36)
        precondition(table.selectedRow == current)
        key(special)
        precondition(window.isVisible && board.changeCount == revision, "marked text must not paste or close the panel")
        editor.unmarkText()
    }
    search.stringValue = "第 77 项"
    picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
    search.stringValue = "第 12 项"
    picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
    waitFor("latest asynchronous search wins") {
        guard table.numberOfRows == 1, let row = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ClipPickerCell else { return false }
        return row.titleLine.stringValue.contains("12")
    }
    key(kVK_Return, flags: .shift)
    precondition(board.string(forType: .string) == entries[12].plain && !window.isVisible)

    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 1200, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let pixels = bitmap.bitmapData!
    var seed: UInt32 = 27
    for i in 0..<(1600 * 1200) {
        seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
        pixels[i * 4] = UInt8(truncatingIfNeeded: seed)
        pixels[i * 4 + 1] = UInt8(truncatingIfNeeded: seed >> 8)
        pixels[i * 4 + 2] = UInt8(truncatingIfNeeded: seed >> 16)
        pixels[i * 4 + 3] = 255
    }
    let png = bitmap.representation(using: .png, properties: [:])!
    precondition(png.count > 4 * 1024 * 1024)
    model.recording = true
    model.setPersistence(true)
    model.flushClipboardHistory()
    let inline = ClipArchive(url: directory.appendingPathComponent("clipboard-polish/inline.sqlite3"))
    func writeImage() {
        board.clearContents(); precondition(board.setData(png, forType: .png))
    }
    var old: [Double] = [], fast: [Double] = [], drain: [Double] = []
    for _ in 0..<4 {
        writeImage()
        var begin = ProcessInfo.processInfo.systemUptime
        let clip = ClipRecord.read(board, source: "test", rich: true)!
        try inline.update([clip], remove: [])
        old.append(1000 * (ProcessInfo.processInfo.systemUptime - begin))
        writeImage()
        begin = ProcessInfo.processInfo.systemUptime
        model.refreshHistory(source: "test")
        fast.append(1000 * (ProcessInfo.processInfo.systemUptime - begin))
        begin = ProcessInfo.processInfo.systemUptime
        model.flushClipboardHistory()
        drain.append(1000 * (ProcessInfo.processInfo.systemUptime - begin))
    }
    func median(_ values: [Double]) -> Double { let sorted = values.sorted(); return (sorted[1] + sorted[2]) / 2 }
    print(String(format: "BENCH clipboard %.2f MiB PNG / 4 captures: inline capture+SQLite %.2f ms median, queued capture %.2f ms median (%.2f max), durability wait %.2f ms median",
                 Double(png.count)/1048576, median(old), median(fast), fast.max()!, median(drain)))
    picker.present(returnTo: .current)
    waitFor("visible thumbnail decoded") {
        guard table.numberOfRows > 0, let cell = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ClipPickerCell, cell.badge.icon.image?.isTemplate == false else { return false }
        return cell.titleLine.stringValue.contains("1600")
    }
    content.layoutSubtreeIfNeeded()
    let firstCell = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as! ClipPickerCell
    precondition(firstCell.titleLine.frame.width >= 220 && firstCell.titleLine.frame.maxX <= firstCell.time.frame.minX,
                 "Titles must occupy the available width before the time column")
    let clock = (firstCell.time.stringValue as NSString).size(withAttributes: [.font: firstCell.time.font!]).width
    precondition(firstCell.time.frame.width >= clock + 4, "Time must remain readable to the right of the title")
    let light = picker.renderContent(appearance: .aqua)!
    let dark = picker.renderContent(appearance: .darkAqua)!
    precondition(light != dark && NSBitmapImageRep(data: light)!.pixelsWide >= 530)
    key(kVK_Escape)
    // Order deletes and opt-out after in-flight payload writes, then reopen a fresh model.
    writeImage(); model.refreshHistory(source: "test")
    model.deleteClip(model.history.records.first!.id)
    precondition(make().history.records.allSatisfy { $0.kind != .image })
    writeImage(); model.refreshHistory(source: "test")
    model.clearClips()
    precondition(make().history.records.isEmpty)
    writeImage(); model.refreshHistory(source: "test")
    model.setPersistence(false); model.flushClipboardHistory()
    precondition(!FileManager.default.fileExists(atPath: db.path))
    try inline.erase()
    print("PASS: clipboard composition, hover/focus, selection and scroll anchoring, stale-query rejection, light/dark live thumbnails and ordered persistence")
}
