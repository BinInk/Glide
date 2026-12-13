import AppKit
import AVFoundation
import Carbon
import SwiftUI

enum PreviewFixture {
    static func documentImage() -> Data {
        let size = CGSize(width: 1440, height: 800)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
        let graphics = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let ink = NSColor(srgbRed: 0.22, green: 0.21, blue: 0.19, alpha: 1)
        let muted = NSColor(srgbRed: 0.43, green: 0.40, blue: 0.35, alpha: 1)
        let clay = NSColor(srgbRed: 0.77, green: 0.43, blue: 0.27, alpha: 1)
        func text(_ label: String, _ x: CGFloat, _ y: CGFloat, _ pointSize: CGFloat, _ weight: NSFont.Weight, color: NSColor) {
            (label as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: pointSize, weight: weight), .foregroundColor: color
            ])
        }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor, radius: CGFloat = 0) {
            color.setFill()
            NSBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius).fill()
        }
        rect(0, 0, size.width, size.height, NSColor(srgbRed: 0.97, green: 0.95, blue: 0.90, alpha: 1))
        let divider = muted.withAlphaComponent(0.18)
        text("骑行手记", 76, 681, 51, .semibold, color: ink)
        text("本周骑行距离", 78, 619, 27, .regular, color: muted)
        text("6 月 8 日 – 14 日", 1063, 692, 25, .medium, color: muted)
        rect(78, 578, 1284, 2, divider)
        text("48.6", 78, 385, 108, .medium, color: ink)
        text("公里", 347, 410, 30, .regular, color: muted)
        text("周六 · 14.0 公里", 83, 306, 28, .semibold, color: clay)
        text("沿江骑行至海湾公园", 83, 252, 26, .regular, color: muted)
        let days = ["一", "二", "三", "四", "五", "六", "日"]
        let distances: [CGFloat] = [4.2, 6.4, 3.0, 6.0, 8.2, 14.0, 6.8]
        for (index, distance) in distances.enumerated() {
            let x = 594.0 + CGFloat(index) * 104.0
            let h = distance * 22.0
            rect(x, 178, 56, h, index == 5 ? clay : NSColor(srgbRed: 0.77, green: 0.74, blue: 0.65, alpha: 1), radius: 7)
            text(days[index], x + 13, 128, 25, .regular, color: muted)
        }
        rect(78, 85, 1284, 2, divider)
        text("骑行路线与里程记录", 80, 35, 21, .medium, color: muted)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    static func load(_ model: Workbench, image: Data, scratch: URL) throws {
        let weekly = "周六沿江骑行 14 公里，从东岸码头出发。"
        let documents = scratch.appendingPathComponent("骑行计划")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let name = documents.appendingPathComponent("六月骑行手记.md")
        try Data("# 六月骑行手记\n\n记录一周的路线与里程。\n".utf8).write(to: name)
        let file = ShelfEntry(name)!
        let clips = [
            ClipRecord(kind: .image, plain: nil, formats: [NSPasteboard.PasteboardType.png.rawValue: image],
                       title: "骑行手记 · 周里程", source: "com.apple.Preview"),
            ClipRecord.text(weekly, source: "com.apple.Notes")!,
            ClipRecord.text("https://example.org/rides/june", source: "com.apple.Safari")!,
            ClipRecord(kind: .files, plain: nil, files: [file], title: name.lastPathComponent, source: "com.apple.finder"),
            ClipRecord.text("""
            周末骑行 · 海湾往返
            周六上午，预计 2 小时，沿途有补水点。

            集合时间
            07:30 在东岸码头北门等候，07:45 出发。

            路线
            从码头沿滨江步道向南，到海湾公园折返。
            经过木桥时请下车推行。

            出发清单
            头盔、车灯、水壶和备用内胎。
            """, source: "com.apple.TextEdit")!
        ]
        model.history = History(restored: clips)
        if let first = model.history.records.first {
            _ = model.history.index(ClipRecord.imageText(image), id:first.id, created:first.created)
        }
        model.recording = true
        model.autoPaste = false
        model.annotateByDefault = true
        model.toggleFavorite(weekly)
        precondition(model.annotation.load(image))
        model.annotation.add(ImageMark(tool: .number, color: .blue, start: CGPoint(x: 1042, y: 489),
                                       end: CGPoint(x: 1042, y: 489), text: "1", width: 7))
        model.annotation.add(ImageMark(tool: .arrow, color: .blue, start: CGPoint(x: 1090, y: 487),
                                       end: CGPoint(x: 1134, y: 473), width: 5))
        model.annotation.tool = .arrow
        model.annotation.color = .blue
        model.shots.remember(image)
        model.noteResult(name)
        model.recordCommand(.annotate)
        model.recordCommand(.history)
    }
}

func checkBrandCompatibility(root: URL, scratch: URL, board: NSPasteboard, png: Data) throws {
    func plist(_ name: String) throws -> [String: Any] {
        let url = root.appendingPathComponent("Bundle").appendingPathComponent(name)
        return try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as! [String: Any]
    }
    let app = try plist("App.plist"), finder = try plist("Finder.plist")
    precondition(app["CFBundleIdentifier"] as? String == "local.mackit.workbench")
    precondition(finder["CFBundleIdentifier"] as? String == "local.mackit.workbench.finder")
    let urls = app["CFBundleURLTypes"] as? [[String: Any]] ?? []
    precondition(urls.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains("mackit-local") == true })
    precondition(AIKeychain().service == "local.mackit.workbench.AIChannels")
    let suite = "MacKit.Glide.Migration." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let custom = KeyChord(code: UInt32(kVK_F15), mods: UInt32(controlKey | optionKey))
    let pinned = "六月路线汇总"
    let channel = UUID()
    let metadata = ["channels": [["id": channel.uuidString, "name": "迁移样本", "wire": AIWire.chat.rawValue,
                      "base": "https://example.org/v1", "model": "writer", "bearerForMessages": false, "hasKey": true]], "current": channel.uuidString] as [String: Any]
    prefs.setPersistentDomain(["savedClips": [pinned], "didFinishGuide": true, "recordHistory": true,
        "globalKeys": try JSONEncoder().encode([String(ShortcutAction.history.rawValue): custom]),
        "AIChannelLibrary.v1": try JSONSerialization.data(withJSONObject: metadata)], forName: suite)

    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let isolated = scratch.appendingPathComponent("isolated-user/Library/Application Support")
    precondition(support.resolvingSymlinksInPath().standardizedFileURL.path == isolated.resolvingSymlinksInPath().standardizedFileURL.path, "Preview check requires an isolated Application Support")
    let database = support.appendingPathComponent("MacKit/Clipboard/history.sqlite3")
    let disabled = Workbench(board: board, preferences: prefs)
    precondition(disabled.shots.archive.folder.path.hasSuffix("/MacKit/Screenshots"))
    precondition(disabled.shelf.archiveURL.path.hasSuffix("/MacKit/Shelf/collections.plist"))
    precondition(!disabled.needsGuide && disabled.favorites == [pinned] && disabled.shortcuts.keys[.history] == custom)
    precondition(disabled.channels.active?.keyAccount == channel && disabled.channels.active?.model == "writer")

    // A persisted v0.6.0 record is seeded directly in the SQLite table using its legacy plist fields.
    let old = ClipRecord.text("已有剪贴板记录", source: "com.apple.TextEdit")!
    let oldFields: [String: Any] = ["id": old.id, "kind": old.kind.rawValue, "plain": old.plain!,
        "formats": [:], "files": [], "title": old.title, "source": old.source, "created": old.created,
        "payloadCost": old.cost, "recognized": "", "indexed": false]
    try seedLegacyRecord(database, item: old, fields: oldFields)
    prefs.set(true, forKey: "clipPersistence")
    let restored = Workbench(board: board, preferences: prefs)
    precondition(restored.history.records.first?.id == old.id && restored.history.entries == ["已有剪贴板记录"])
    let new = ClipRecord.text("升级后的记录")!
    board.clearContents()
    board.setString(new.plain!, forType: .string)
    restored.refreshHistory(source: "com.apple.TextEdit")
    restored.flushClipboardHistory()
    let reopened = Workbench(board: board, preferences: prefs)
    precondition(Set(reopened.history.entries) == Set([old.plain!, new.plain!]))

    let shelfFile = support.appendingPathComponent("MacKit/Shelf/collections.plist")
    let group = UUID()
    let oldGroup: [[String: Any]] = [["id": group.uuidString, "name": "旧版收集箱", "items": [["clip": ["_0": oldFields]]]]]
    try FileManager.default.createDirectory(at: shelfFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: oldGroup, format: .binary, options: 0).write(to: shelfFile)
    prefs.set(true, forKey: "restoreShelf"); prefs.set(group.uuidString, forKey: "shelfSelection")
    let shelf = FileShelfModel(preferences: prefs)
    precondition(shelf.current == group && shelf.currentName == "旧版收集箱" && shelf.objects.first?.clip?.id == old.id)
    let template = UUID()
    let legacyTemplates = [["id": template.uuidString, "title": "会议纪要", "ext": "md", "body": "# {{name}}"]]
    prefs.set(try JSONSerialization.data(withJSONObject: legacyTemplates), forKey: "userTemplates")
    let savedTemplate = TemplateLibrary(prefs).templates.first
    precondition(savedTemplate?.id == template && savedTemplate?.ext == "md")

    let shots = support.appendingPathComponent("MacKit/Screenshots")
    try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
    let shotID = UUID()
    try png.write(to: shots.appendingPathComponent(shotID.uuidString + ".png"))
    prefs.set(true, forKey: "saveRecentScreenshots")
    let recovered = ScreenshotSession(preferences: prefs)
    precondition(recovered.recent.first?.id == shotID)
    let drafts = support.appendingPathComponent("顺手工具箱/录制草稿")
    try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: true)
    let draft = drafts.appendingPathComponent("ready-" + UUID().uuidString + ".mov")
    try seedLegacyMovie(draft)
    let recoveredMovie = ScreenRecorder()
    let deadline = Date().addingTimeInterval(5)
    while recoveredMovie.restoringDraft && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    precondition(recoveredMovie.phase == .ready && FileManager.default.fileExists(atPath: draft.path))
    print("PASS  Installed preference keys, Finder URL identity, Keychain account, v0.6.0 SQLite record, new writes after reopening, shelf collections, custom Finder templates, screenshot archive, playable recording draft at its legacy path")
}

import SQLite3
private func seedLegacyRecord(_ database: URL, item: ClipRecord, fields: [String: Any]) throws {
    try FileManager.default.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
    let payload = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
    var db: OpaquePointer?
    precondition(sqlite3_open(database.path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    let schema = "CREATE TABLE clips(id TEXT PRIMARY KEY, stamp REAL NOT NULL, payload BLOB NOT NULL)"
    precondition(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)
    var statement: OpaquePointer?
    precondition(sqlite3_prepare_v2(db, "INSERT INTO clips VALUES(?,?,?)", -1, &statement, nil) == SQLITE_OK)
    defer { sqlite3_finalize(statement) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    sqlite3_bind_text(statement, 1, item.id, -1, transient)
    sqlite3_bind_double(statement, 2, item.created.timeIntervalSince1970)
    let code = payload.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32(payload.count), transient) }
    precondition(code == SQLITE_OK && sqlite3_step(statement) == SQLITE_DONE)
}

private func seedLegacyMovie(_ url: URL) throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 32, AVVideoHeightKey: 32
    ])
    writer.add(input)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    precondition(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    var frame: CVPixelBuffer?
    precondition(CVPixelBufferCreate(kCFAllocatorDefault, 32, 32, kCVPixelFormatType_32BGRA, nil, &frame) == noErr)
    CVPixelBufferLockBaseAddress(frame!, [])
    memset(CVPixelBufferGetBaseAddress(frame!), 120, CVPixelBufferGetBytesPerRow(frame!) * 32)
    CVPixelBufferUnlockBaseAddress(frame!, [])
    precondition(adaptor.append(frame!, withPresentationTime: .zero))
    precondition(adaptor.append(frame!, withPresentationTime: CMTime(value: 1, timescale: 5)))
    writer.endSession(atSourceTime: CMTime(value: 2, timescale: 5))
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    precondition(done.wait(timeout: .now() + 5) == .success && writer.status == .completed)
}

extension PreviewFixture {
    static func prepareAI(_ model: Workbench) {
        let channels = model.channels
        for (template, name, alias) in [(AIProviderPreset.ollama, "qwen3:8b", "本地写作"),
                                         (.studio, "gemma-3-12b", "离线翻译")] {
            channels.beginAdding(template)
            channels.draft.model = name
            channels.draftAlias = alias
            channels.save()
            if template == .ollama {
                channels.toggleFavorite(channels.activeOptionID!)
                channels.addModel()
                channels.draft.wire = .responses
                channels.draft.model = "gpt-oss:20b"
                channels.draftAlias = "代码审阅"
                channels.save()
            }
        }
        let links = channels.links
        for (offset,n) in [3,7,11,5,9,14,8].enumerated() {
            for i in 0..<n {
                let date = Calendar.current.date(byAdding:.day,value:offset-6,to:Date())!
                let link = links[i % links.count]
                let data = try! JSONSerialization.data(withJSONObject:["usage":["prompt_tokens":250+i*10,"completion_tokens":136+i*9]])
                channels.usage.record(AIRequestReceipt(model:link.title,elapsed:0.85+Double(i)*0.12,data:data,success:true,date:date),option:link.id)
            }
        }
        channels.switchTo(links.first!)
        channels.prepareWriting(AIWritingAction.summarize.prompt("周末骑行 · 海湾往返\n\n周六 07:30 在东岸码头北门集合，07:45 出发。沿滨江步道向南，到海湾公园折返。经过木桥时请下车推行。"))
        channels.section = .providers
        model.textTools.open(.timestamp)
        model.textTools.timestamp = "1767225600123"
    }
}
