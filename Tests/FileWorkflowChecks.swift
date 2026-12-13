import AppKit
import PDFKit

/// Exercises file workflows through their models and verifies the actual exported bytes and URLs.
func checkFileWorkflows(in scratch: URL) throws {
    let fm = FileManager.default
    let directory = scratch.appendingPathComponent("file-checks-" + UUID().uuidString, isDirectory: true)
    let output = directory.appendingPathComponent("导出结果", isDirectory: true)
    try fm.createDirectory(at: output, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: directory) }

    func waitUntil(_ condition: () -> Bool, _ failure: String) {
        let deadline = Date().addingTimeInterval(10)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        precondition(condition(), failure)
    }

    try checkTargetCompression(in: directory)
    try checkDocumentBatchEdits(in: directory)
    try checkRecordingRangeAndSound(in: directory)

    // Repair a corrupt source after a partially successful batch. The first output must stay untouched.
    let good = directory.appendingPathComponent("first.png")
    let broken = directory.appendingPathComponent("second.png")
    let image = NSImage(size: NSSize(width: 20, height: 12))
    image.lockFocus()
    NSColor.red.setFill()
    NSBezierPath(rect: NSRect(origin: .zero, size: image.size)).fill()
    image.unlockFocus()
    let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
    let png = bitmap.representation(using: .png, properties: [:])!
    try png.write(to: good)
    try Data([0]).write(to: broken)
    let images = ImageToolsModel()
    images.add([good, broken, good])
    images.format = .jpeg
    images.export(into: output)
    waitUntil({ !images.working }, "Image export did not finish")
    precondition(images.items.count == 2 && images.items[1].failure != nil && images.canRetry)
    let firstOutput = images.items[0].output!
    let firstBytes = try Data(contentsOf: firstOutput)
    precondition(firstBytes.starts(with: [0xFF, 0xD8]), "Expected a JPEG result")
    images.format = .png
    precondition(!images.canRetry, "Retry must use the original export settings")
    images.format = .jpeg
    try png.write(to: broken)
    images.retryFailures()
    waitUntil({ !images.working }, "Image retry did not finish")
    let files = try fm.contentsOfDirectory(atPath: output.path)
    let currentBytes = try Data(contentsOf: firstOutput)
    precondition(files.count == 2 && currentBytes == firstBytes && images.items[0].output == firstOutput)
    precondition(!images.canRetry && images.items.allSatisfy { $0.output != nil && $0.failure == nil })

    // Finder may reuse a selected path for a different document before the user drags the shelf.
    let shelf = FileShelfModel()
    shelf.add([good, broken])
    try fm.moveItem(at: good, to: directory.appendingPathComponent("moved.png"))
    try Data("replacement".utf8).write(to: good)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    shelf.copyFiles(to: board)
    let copied = board.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
    precondition(copied.map(\.path) == [broken.path], "A replaced shelf entry was copied")
    shelf.add([good])
    precondition(shelf.entries.count == 2 && Set(shelf.fileWriters().map(\.path)) == Set([good.path, broken.path]))

    try checkMarkdownReading(in: directory)

    // The link annotation must cover its actual glyphs on a later page.
    let md = directory.appendingPathComponent("手册.md")
    let website = "https://example.com/docs"
    let markdown = "# 产品手册\n\n" + String(repeating: "排版检查。\n\n", count: 45) + "[WebsiteDocs](\(website))"
    try markdown.write(to: md, atomically: true, encoding: .utf8)
    let doc = try MarkdownDocument.read(md)
    let destination = directory.appendingPathComponent("手册.pdf")
    let pages = try MarkdownPDF.write(doc, to: destination)
    let pdf = PDFDocument(url: destination)!
    precondition(pages > 1 && pdf.pageCount == pages)
    let selection = pdf.findString("WebsiteDocs", fromSelection: nil, withOptions: [])!
    let page = selection.pages.first!
    precondition(pdf.index(for: page) > 0)
    let bounds = selection.bounds(for: page)
    let center = CGPoint(x: bounds.midX, y: bounds.midY)
    precondition(page.annotations.contains {
        let target = ($0.action as? PDFActionURL)?.url ?? $0.url
        return target?.absoluteString == website && $0.bounds.contains(center)
    }, "The PDF link does not cover its label")

    // An unreadable draft retains its bytes and does not enter the recovery queue again.
    let drafts = directory.appendingPathComponent("录制草稿", isDirectory: true)
    try fm.createDirectory(at: drafts, withIntermediateDirectories: false)
    let bytes = Data("incomplete video data".utf8)
    try bytes.write(to: drafts.appendingPathComponent("ready-test.mov"))
    let recorder = ScreenRecorder(draftFolder: drafts)
    waitUntil({ recorder.phase == .idle && !recorder.restoringDraft }, "Draft recovery did not finish")
    precondition(recorder.hasUnplayableDrafts && !recorder.hasPendingRecovery)
    let retained = try fm.contentsOfDirectory(at: drafts.appendingPathComponent("待检查"), includingPropertiesForKeys: nil)
    precondition(retained.count == 1)
    let retainedBytes = try Data(contentsOf: retained[0])
    precondition(retainedBytes == bytes)
    let reopened = ScreenRecorder(draftFolder: drafts)
    precondition(reopened.phase == .idle && reopened.hasUnplayableDrafts && !reopened.hasPendingRecovery)
}
