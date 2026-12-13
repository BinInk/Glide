import AppKit

func checkShelfCollections(in directory: URL) throws {
    let suite = "MacKitShelfFixture." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally(); prefs.removePersistentDomain(forName: suite) }
    let archive = directory.appendingPathComponent("暂存架验收/架子.plist")
    let model = FileShelfModel(preferences: prefs, archiveURL: archive)
    let first = model.current
    let file = directory.appendingPathComponent("临时展板.txt")
    try Data("original".utf8).write(to: file)
    model.add([file])
    let original = model.entries[0]
    let moved = directory.appendingPathComponent("原展板.txt")
    try FileManager.default.moveItem(at: file, to: moved)
    try Data("replacement".utf8).write(to: file)
    precondition(!model.relocate(original, to: file))
    precondition(model.relocate(original, to: moved))
    model.setPersistent(true)
    model.newGroup(name: "文字与素材")
    let second = model.current
    board.clearContents()
    board.setString("便签一号 🫐", forType: .string)
    precondition(model.receive(board))
    let link = NSPasteboardItem()
    link.setString("https://example.org/素材", forType: .URL)
    board.clearContents()
    board.writeObjects([link])
    precondition(model.receive(board))
    let linkObject = model.objects[1]
    model.move(linkObject, by: -1)
    precondition(model.objects.first?.clip?.kind == .link && ShelfPreview.content(linkObject) is NSScrollView)
    model.selectedIDs.insert(linkObject.id)
    model.copyFiles(to: board)
    precondition(board.string(forType: .URL) == "https://example.org/素材")
    model.showFloating()
    guard let floating = NSApp.windows.first(where: { $0.title == "浮动暂存架" && $0.isVisible }) else { preconditionFailure("floating shelf") }
    floating.orderOut(nil)
    let reopened = FileShelfModel(preferences: prefs, archiveURL: archive)
    precondition(reopened.current == second && reopened.objects.count == 2)
    reopened.selectGroup(first)
    precondition(reopened.entries.first?.url == moved)
    let zip = directory.appendingPathComponent("收集.zip")
    reopened.zip(to: zip)
    let until = Date().addingTimeInterval(10)
    while reopened.working, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    precondition(!reopened.working && reopened.entries.count == 2, reopened.message)
    let bytes = try Data(contentsOf: zip)
    precondition(bytes.starts(with: [0x50, 0x4B]))
    let verify = Process()
    verify.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    verify.arguments = ["-p", zip.path, moved.lastPathComponent]
    let output = Pipe()
    verify.standardOutput = output
    try verify.run()
    let unzipped = output.fileHandleForReading.readDataToEndOfFile()
    verify.waitUntilExit()
    precondition(verify.terminationStatus == 0 && unzipped == Data("original".utf8))
    reopened.clear()
    let bitmap = NSBitmapImageRep(data: AnnotationPractice.image()!)!
    let png = bitmap.representation(using: .png, properties: [:])!
    let originalImage = NSPasteboardItem()
    originalImage.setData(png, forType: .png)
    board.clearContents()
    board.writeObjects([originalImage])
    precondition(reopened.receive(board))
    let secondImage = directory.appendingPathComponent("第二张变换.png")
    let thirdImage = directory.appendingPathComponent("第三张变换.png")
    try png.write(to: secondImage)
    try png.write(to: thirdImage)
    reopened.add([secondImage, thirdImage])
    let converted = directory.appendingPathComponent("架内批量压缩")
    try FileManager.default.createDirectory(at: converted, withIntermediateDirectories: false)
    let images = ImageToolsModel()
    reopened.routeImages = { urls in images.add(urls); return true }
    reopened.openImageTools()
    precondition(images.items.count == 3, reopened.message)
    images.format = .jpeg
    images.export(into: converted)
    let ready = Date().addingTimeInterval(15)
    while images.working, Date() < ready { RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
    precondition(images.items.count == 3 && images.items.allSatisfy { $0.output != nil && $0.failure == nil })
    let outputs = try images.items.map { try Data(contentsOf: $0.output!) }
    precondition(outputs.allSatisfy { $0.starts(with: [0xff, 0xd8]) })
    precondition(FileManager.default.fileExists(atPath: moved.path) && FileManager.default.fileExists(atPath: zip.path))
    reopened.setPersistent(false)
    precondition(!FileManager.default.fileExists(atPath: archive.path))
    print("PASS: floating shelf, mixed content, groups, reorder, identity relocation, persistence and verified ZIP contents")
}

func checkShelfOCRRetry(in directory: URL) throws {
    let prefsName = "MacKit.Retry." + UUID().uuidString
    let prefs = UserDefaults(suiteName:prefsName)!
    defer { prefs.removePersistentDomain(forName:prefsName) }
    let shelf = FileShelfModel(preferences:prefs, archiveURL:directory.appendingPathComponent("retry-shelf.plist"))
    let usable = directory.appendingPathComponent("shelf-readable.tiff")
    let damaged = directory.appendingPathComponent("shelf-damaged.tiff")
    let image = AnnotationPractice.image()!
    try image.write(to:usable); try Data("damaged".utf8).write(to:damaged)
    shelf.add([usable,damaged])
    func waitForOCR() {
        let deadline = Date().addingTimeInterval(20)
        while shelf.working && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.035)) }
        precondition(!shelf.working)
    }
    shelf.recognize(); waitForOCR()
    precondition(shelf.failedOCR.count == 1 && shelf.objects.contains { $0.clip?.plain?.contains("example") == true })
    let handle = try FileHandle(forWritingTo:damaged)
    try handle.truncate(atOffset:0); try handle.write(contentsOf:image); try handle.close()
    shelf.retryFailedOCR(); waitForOCR()
    precondition(shelf.failedOCR.isEmpty && shelf.message.contains("已识别 1 项"))
}
