import AppKit

func checkRecentCaptures(in scratch: URL) throws {
    let suite = "Glide.Recapture." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    defer { prefs.removePersistentDomain(forName: suite); board.releaseGlobally() }
    let model = Workbench(board:board, preferences:prefs,
                          recorder:ScreenRecorder(draftFolder:scratch.appendingPathComponent("recapture-drafts")),
                          clipboardStore:scratch.appendingPathComponent("recapture-history.sqlite3"))
    func wait(_ test: () -> Bool) {
        let end = Date().addingTimeInterval(6)
        while !test() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(test())
    }
    let png = AnnotationPractice.image()!
    precondition(model.annotation.load(png))
    model.annotation.add(ImageMark(tool:.cover, color:.ink, start:CGPoint(x:120,y:100), end:CGPoint(x:310,y:180), width:5))
    let flat = try model.annotation.png()
    precondition(flat != png && !model.shots.persist && !model.recording)
    let menu = RecaptureMenu(model)
    let folder = scratch.appendingPathComponent("双操作")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    var done = false
    model.annotation.copyAndSave(to:board,choose:{ _,_ in folder },onCopy:{ done = true })
    wait { done && model.shots.selected?.thumbnail != nil }
    let first = model.shots.selected!
    guard let file = first.savedFile else { fatalError("缺少导出文件") }
    let disk = try Data(contentsOf:file.url)
    precondition(model.otherResults.isEmpty && model.results == [file])
    precondition(first.png == disk && disk == board.data(forType:.png) && first.pixels.width == model.annotation.fullSize.width)
    menu.menuNeedsUpdate(menu.menu)
    let option = menu.menu.items.first!
    precondition(option.image != nil && option.title.contains(first.dimensions))
    model.shots.remember(png)
    board.clearContents()
    board.setString("新的剪贴板内容", forType:.string)
    let start = CFAbsoluteTimeGetCurrent()
    menu.menu.performActionForItem(at: 0)
    let elapsed = 1000 * (CFAbsoluteTimeGetCurrent() - start)
    precondition(board.data(forType:.png) == first.png && model.shots.selected?.png == png)
    precondition(model.history.records.isEmpty && model.shots.recent.count == 2)
    precondition(ToolCommand.matching("找回").first == .recoverShot)
    model.openCommands()
    ToolCommand.recoverShot.run(in:model)
    precondition(!model.commandOpen && board.data(forType:.png) == png)
    var shown = 0
    model.show = { page in precondition(page == .shots); shown += 1 }
    model.editScreenshot(first.id)
    wait { !model.busy }
    precondition(shown == 1 && model.annotation.original == disk && model.annotation.marks.isEmpty && !model.annotation.canUndo)
    let record = ClipRecord(kind:.image,plain:nil,formats:[NSPasteboard.PasteboardType.png.rawValue:png],title:"测试图")
    model.history = History(restored:[record])
    let change = board.changeCount
    var editors = 0
    model.openAnnotation = { editors += 1 }
    precondition(model.editClipboardImage(record))
    model.history.remove(record.id)
    wait { !model.busy }
    precondition(editors == 0 && model.annotation.original == disk && !model.editClipboardImage(record))
    model.history = History(restored:[record])
    precondition(model.editClipboardImage(record))
    model.annotation.rotateClockwise()
    wait { !model.busy }
    precondition(editors == 0 && model.annotation.original == disk && model.annotation.canUndo)
    model.annotation.undo()
    precondition(model.editClipboardImage(record))
    wait { !model.busy }
    precondition(editors == 1 && model.annotation.original == png && board.changeCount == change)
    model.shots.clear()
    menu.menu.performActionForItem(at:0)
    precondition(board.changeCount == change && model.otherResults == [file])
    menu.menuDidClose(menu.menu)
    precondition(option.image == nil)
    print(String(format:"PASS: menu recopy %.2f ms (%d bytes), correct PNG after reorder, duplicate-free save row, stale menu, no hidden layers, clipboard→editor revision guard",elapsed,first.png.count))
}
