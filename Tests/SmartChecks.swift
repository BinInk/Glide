import AppKit

func checkSmartTools(in scratch:URL) throws {
    let suite = "Glide.QuickChecks."+UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    let board = NSPasteboard.withUniqueName()
    let work = scratch.appendingPathComponent("内容快选",isDirectory:true)
    try FileManager.default.createDirectory(at:work,withIntermediateDirectories:true)
    let bench = Workbench(board:board,preferences:prefs,recorder:ScreenRecorder(draftFolder:work.appendingPathComponent("drafts")))
    defer {
        bench.content.close(); bench.uploads.close(); bench.uploads.cleanUp()
        prefs.removePersistentDomain(forName:suite); board.releaseGlobally()
    }
    func wait(_ note:String, _ condition:()->Bool) {
        let until = Date().addingTimeInterval(12)
        while Date() < until && !condition() { RunLoop.main.run(until:Date().addingTimeInterval(0.025)) }
        precondition(condition(),note)
    }
    let fake = "Authorization: Bearer demo-test-abcdef\n林 lin@example.org\n电话 138 0000 0000\napi_key=super-dummy\nrequest = 501"
    let scrub = GlidePrivacy.scrub(fake)
    precondition(scrub.count == 4 && !scrub.text.contains("demo-test") && !scrub.text.contains("super-dummy") && scrub.text.contains("501"))
    precondition(GlidePrivacy.scrub(scrub.text).count == 0)
    let veryLong = String(repeating:"a",count:256*1024)
    let t = Date()
    precondition(GlidePrivacy.scrub(veryLong).count == 0)
    print(String(format:"BENCH 256 KiB privacy check %.2f ms",-t.timeIntervalSinceNow*1000))
    let link = "https://example.org/x?a=a%2Fb&a=page+2&utm_source=share&gclid=0#top"
    precondition(SmartText(link).suggestions.first?.1 == "https://example.org/x?a=a%2Fb&a=page+2#top")
    let locked = "https://example.com/clip?X-Amz-Signature=demo&utm_source=ref"
    precondition(SmartText.clean(locked) == (locked,true))
    precondition(SmartText("1767225600123").kind == .timestamp)
    let json = #"{"a":12345678901234567890123,"a":5.000}"#
    precondition(SmartText(json).suggestions.contains { $0.0 == "压成一行" && $0.1 == json })
    precondition(SmartText(fake).suggestions[0].1 == scrub.text)
    let mark = "# 山径 / 记录\n\n今日天气晴。"
    let folder = try CaptureSaveFolder(work)
    let first = try ContentFile.publish(Data(mark.utf8),stem:"测试",suffix:"md",in:folder)
    let second = try ContentFile.publish(Data(json.utf8),stem:"测试",suffix:"md",in:folder)
    precondition(first != second && second.lastPathComponent == "测试 (2).md")
    let read = try String(contentsOf:first,encoding:.utf8)
    precondition(read == mark)
    let escaped = try ContentFile.publish(Data("local".utf8),stem:"../../hidden",suffix:"txt",in:folder)
    precondition(escaped.deletingLastPathComponent().standardizedFileURL.path == work.standardizedFileURL.path)
    let sensitive = NSPasteboardItem()
    sensitive.setString(fake,forType:.string)
    sensitive.setString("",forType:.init("org.nspasteboard.ConcealedType"))
    board.clearContents(); board.writeObjects([sensitive])
    bench.pasteToFile(directory:work)
    precondition(bench.content.entry == nil)
    precondition(!bench.directTranslation && SelectionAction.translate.writing == nil)
    precondition(LocalTranslation("Copy").from == .en && LocalTranslation("Copy").to == .zh)
    precondition(LocalTranslation("こんにちは世界").from == .ja)
    precondition(LocalTranslation("내일 만나요").from == .ko)
    precondition(LocalTranslation("1234!").step == .choose)
    precondition(LocalTranslation("明天上午开会").to == .en)
    let originalPrompt = bench.channels.prompt
    let revision = board.changeCount
    let translator = SelectionBar(bench:bench,snapshot:try SelectionSnapshot("On the pier"))
    translator.performAction(.translate)
    let a = translator.translation!
    translator.transition(a.id,to:.needsPack)
    precondition(translator.translation?.step == .needsPack)
    translator.translateLocally(from:.en,to:.ja)
    let b = translator.translation!
    translator.transition(a.id,to:.result("过期结果"))
    precondition(translator.translation?.id == b.id && translator.translation?.step == b.step)
    translator.backOrClose()
    translator.transition(b.id,to:.result("取消后"))
    precondition(translator.translation == nil && translator.snapshot == nil && board.changeCount == revision)
    let ready = SelectionBar(bench:bench,snapshot:try SelectionSnapshot("Morning"))
    ready.performAction(.translate)
    ready.transition(ready.translation!.id,to:.result("早上好"))
    precondition(bench.channels.prompt == originalPrompt && !bench.channels.working && board.changeCount == revision)
    ready.copyTranslation()
    precondition(board.string(forType:.string) == "早上好" && ready.translation == nil)
    bench.directTranslation = true
    let automatic = SelectionBar(bench:bench)
    automatic.useCopiedText()
    precondition(automatic.translation?.to == .en && prefs.bool(forKey:"localTranslationOnSelection"))
    automatic.dismiss()
    bench.directTranslation = false
    let entry = SelectionBar(bench:bench)
    entry.show(text:"Meet at the east pier at eight on Saturday morning.")
    let selectionPanel = NSApp.windows.first { $0.title == "划词工具" && $0.isVisible }!
    func selectionKey(_ code: UInt16,_ name:String) {
        let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:selectionPanel.windowNumber,context:nil,characters:name,charactersIgnoringModifiers:name,isARepeat:false,keyCode:code)!
        selectionPanel.sendEvent(event)
    }
    selectionKey(18,"1")
    wait("the real system language check should resolve") {
        guard let task = entry.translation else { return false }
        return task.step != .checking
    }
    precondition(selectionPanel.frame.height>96 && entry.translation?.to == .zh)
    if entry.translation?.step == .needsPack { print("OBSERVED: system reports English to Chinese pack required, no download requested") }
    selectionKey(53,"\u{1b}")
    precondition(entry.translation == nil && !selectionPanel.isVisible)
    precondition(bench.channels.prompt == originalPrompt && !bench.channels.working)
    print("PASS: selection panel key 1, Apple availability state, expanded frame and Esc")
    let hiddenCopy = NSPasteboardItem()
    hiddenCopy.setString(fake,forType:.string)
    hiddenCopy.setString("",forType:.init("org.nspasteboard.ConcealedType"))
    board.clearContents(); board.writeObjects([hiddenCopy])
    print("PASS: local translation detection, download state, stale results, cancellation, explicit clipboard and no AI preparation")
    let selection = SelectionBar(bench:bench)
    selection.useCopiedText()
    precondition(selection.snapshot == nil && !selection.failure.isEmpty)
    board.clearContents(); board.setString("一段文字",forType:.string)
    let copiedRevision = board.changeCount
    selection.useCopiedText()
    precondition(selection.snapshot?.text == "一段文字" && board.changeCount == copiedRevision)
    board.clearContents(); board.setString(mark,forType:.string)
    var parts = URLComponents()
    parts.scheme = "mackit-local"; parts.host = "paste-file"; parts.queryItems = [.init(name:"file",value:work.path)]
    let host = AppDelegate(model:bench)
    host.handle([parts.url!])
    wait("Finder destination preview") { bench.content.text != nil && !bench.content.pending }
    precondition(bench.content.suffix == "md" && bench.content.folder == folder)
    let planned = work.appendingPathComponent(bench.content.name+".md")
    precondition(!FileManager.default.fileExists(atPath:planned.path))
    board.clearContents(); board.setString("替换",forType:.string); bench.content.save()
    precondition(bench.content.notice.contains("更改") && !bench.content.pending)
    board.clearContents(); board.setString(mark,forType:.string)
    host.handle([parts.url!]);wait("second preview") { !bench.content.pending }
    bench.content.save()
    bench.content.close()
    precondition(bench.content.pending && bench.content.entry != nil)
    wait("Finder create confirmed") { !bench.content.pending }
    let saved = try String(contentsOf:planned,encoding:.utf8)
    precondition(saved == mark && bench.results.first?.url.lastPathComponent == planned.lastPathComponent)
    bench.content.close()
    print("PASS: privacy mask, signed link, lossless smart actions and Finder paste preview with guarded, collision-safe output")

    var attempts = [Bool]()
    let fallback = try LocalOCR.retry(preferCompatible:false,scan:nil) { compatible in
        attempts.append(compatible)
        if !compatible { throw CocoaError(.fileReadUnknown) }
        return 123
    }
    precondition(fallback == 123 && attempts == [false,true])
    let interrupted = PrivacyScan()
    attempts = []
    let stale: Int? = try? LocalOCR.retry(preferCompatible:true,scan:interrupted) { compatible in
        attempts.append(compatible); interrupted.cancel()
        throw CocoaError(.userCancelled)
    }
    precondition(stale == nil && attempts == [true])
    print("PASS: OCR revision fallback retries once and respects cancellation")
    let regions = GlidePrivacy.scanTiles(width:5280,height:12960)
    precondition(regions.count == 12 && regions.allSatisfy {
        $0.width <= 3328 && $0.height <= 2432 && $0 == $0.integral
    })
    precondition(regions.first!.intersection(regions[1]).width >= 896)
    precondition(regions.first!.intersection(regions[2]).height >= 160)
    precondition(regions.last!.maxX == 5280 && regions.last!.maxY == 12960)
    precondition(GlidePrivacy.scanTiles(width:740,height:220).count == 1)
    let input = NSImage(size:NSSize(width:740,height:220))
    input.lockFocus()
    NSColor.white.setFill(); NSBezierPath(rect:NSRect(origin:.zero,size:input.size)).fill()
    let style: [NSAttributedString.Key:Any] = [.font:NSFont.monospacedSystemFont(ofSize:42,weight:.medium),.foregroundColor:NSColor.black]
    ("mailbox@example.com" as NSString).draw(at:CGPoint(x:50,y:130),withAttributes:style)
    ("TEAM 825193" as NSString).draw(at:CGPoint(x:50,y:36),withAttributes:style)
    input.unlockFocus()
    let png = try ContentFile.png(input.tiffRepresentation!)
    let canvas = bench.annotation
    precondition(canvas.load(png))
    canvas.suggestPrivacyBlocks()
    let cancelled = canvas.privacyScan!
    canvas.stopPrivacyScan()
    precondition(!canvas.scanningPrivacy && (try? cancelled.check()) == nil && canvas.marks.isEmpty)
    canvas.suggestPrivacyBlocks()
    canvas.rotateClockwise()
    precondition(!canvas.scanningPrivacy && canvas.marks.isEmpty)
    canvas.undo()
    canvas.suggestPrivacyBlocks()
    precondition((try? canvas.png()) == nil)
    wait("privacy OCR finished") { !canvas.scanningPrivacy }
    precondition(canvas.marks.count == 1,canvas.message)
    let flat = try canvas.png()
    let safeText = ClipRecord.imageText(flat)
    precondition(!safeText.contains("example") && safeText.contains("825193"),safeText)
    precondition(canvas.message.contains("已遮挡 1 行"))
    canvas.undo()
    precondition(canvas.marks.isEmpty && canvas.message.contains("遮挡已移除"))
    canvas.redo()
    precondition(canvas.hasCover && canvas.message.contains("遮挡已更新"))
    canvas.applyPrivacyBlocks([CGRect(x:2,y:3,width:12,height:18)], revision:canvas.canvasRevision)
    canvas.undo()
    precondition(canvas.marks.count == 1 && canvas.message.contains("部分遮挡已移除"))
    canvas.undo(); precondition(canvas.marks.isEmpty)
    let prior = canvas.canvasRevision
    canvas.crop(to:CGRect(x:30,y:25,width:420,height:165))
    canvas.applyPrivacyBlocks([CGRect(x:12,y:22,width:45,height:60)],revision:prior)
    precondition(canvas.marks.isEmpty)
    for _ in 0...3 {
        let a = CGRect(x:11,y:16,width:36,height:24), b = CGRect(x:60,y:65,width:43,height:28)
        canvas.applyPrivacyBlocks([a,b],revision:canvas.canvasRevision)
        precondition(canvas.marks.count == 2 && canvas.marks[0].extent.applying(canvas.imageToOutput) == a)
        let pixels = try NSBitmapImageRep(data:canvas.png())!
        let sample = pixels.colorAt(x:20,y:pixels.pixelsHigh-25)?.usingColorSpace(.deviceRGB)
        precondition((sample?.redComponent ?? 1) < 0.2 && sample?.alphaComponent == 1)
        canvas.undo(); precondition(canvas.marks.isEmpty)
        canvas.redo(); precondition(canvas.marks.count == 2)
        canvas.undo(); canvas.rotateClockwise()
    }
    print("PASS: Vision detects sample email, solid PNG hides it and preserves other line, all four crop rotations, scan cancellation, export lock, stale results and undo/redo mask feedback")
    // Check the overlap and both Y origins using actual Vision, without relying on monitor scale.
    let page = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1220,pixelsHigh:4250,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:page)
    NSColor.white.setFill()
    NSBezierPath(rect:NSRect(x:0,y:0,width:1220,height:4250)).fill()
    for y in [180,2100,3824] { ("sample@example.com" as NSString).draw(at:CGPoint(x:60,y:y),withAttributes:style) }
    NSGraphicsContext.restoreGraphicsState()
    let tiled = try GlidePrivacy.blocks(page.cgImage!,task:PrivacyScan()) { _,_,_ in }
    precondition(tiled.count == 3 && [180,2100,3824].allSatisfy { row in
        tiled.contains { $0.contains(CGPoint(x:250,y:row+24)) }
    },"cropped OCR alignment or overlap error: \(tiled)")
    print("PASS: tiled privacy OCR first and last rows and deduplicated overlap in native coordinates")
    bench.shots.remember(png)
    let current = bench.shots.recent[0]
    let row = UploadItem(current)
    let temp = try bench.uploads.resolve(row,bench:bench)
    let data = try Data(contentsOf:temp)
    precondition(data == png)
    let note = try bench.uploads.stagedNote(mark)
    let opened = try String(contentsOf:note,encoding:.utf8)
    precondition(opened == mark && note.pathExtension == "md")
    bench.uploads.cleanUp()
    precondition(!FileManager.default.fileExists(atPath:temp.path) && !FileManager.default.fileExists(atPath:note.path))
    let hold = work.appendingPathComponent("temp.crdownload")
    try data.write(to:hold)
    try FileManager.default.createSymbolicLink(at:work.appendingPathComponent("link.png"),withDestinationURL:hold)
    let files = UploadDock.loadDownloads(work)
    precondition(files.count == 4 && !files.contains { $0.url.pathExtension == "crdownload" })
    bench.uploads.pin(ShelfEntry(work)!)
    precondition(UploadDock(preferences:prefs).pinned.count == 1)
    bench.uploads.unpin(ShelfEntry(work)!)
    precondition(UploadDock(preferences:prefs).pinned.isEmpty)
    let oldFile = UploadItem(ShelfEntry(first)!,"旧文件")
    try FileManager.default.moveItem(at:first,to:work.appendingPathComponent("moved.md"))
    try Data("replacement".utf8).write(to:first)
    do { _ = try bench.uploads.resolve(oldFile,bench:bench); preconditionFailure("returned replaced file") } catch {}
    bench.history = History(restored:[ClipRecord.text("山径 825193")!])
    bench.shelf.add([planned])
    bench.openCommands()
    bench.commandQuery = "旧关键词"
    bench.commandQuery = "825193"
    wait("Library search") { !bench.finderSearch.scanning }
    let found = bench.finderSearch.matches
    precondition(found.contains { $0.page == .history } && found.contains { $0.page == .shots })
    bench.shots.clear()
    let shotHit = found.first { $0.page == .shots }!
    precondition(!bench.finderSearch.available(shotHit,bench))
    do { _ = try bench.uploads.resolve(row,bench:bench);preconditionFailure("returned deleted screenshot") } catch {}
    bench.commandQuery = "山径"
    wait("Shelf search") { !bench.finderSearch.scanning }
    precondition(bench.finderSearch.matches.contains { $0.page == .shelf })
    bench.commandOpen = false
    precondition(bench.finderSearch.matches.isEmpty)
    print("PASS: upload file identity, exact temporary PNG, download filters and favorite folders, search clipboard, screenshot OCR and shelf, removal checks")
}
