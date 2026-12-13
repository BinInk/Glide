import AppKit
import Darwin
import UniformTypeIdentifiers

func checkRoutines(in scratch: URL) throws {
    let fixture = scratch.appendingPathComponent("routines-"+UUID().uuidString,isDirectory:true)
    let fm = FileManager.default
    try fm.createDirectory(at:fixture,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:fixture) }
    let suite = "Glide.RoutineChecks."+UUID().uuidString
    let preferences = UserDefaults(suiteName:suite)!, board = NSPasteboard.withUniqueName()
    defer { preferences.removePersistentDomain(forName:suite); board.releaseGlobally() }
    let center = RoutineCenter(preferences:preferences,board:board)
    try checkWorkspaceBindings(fixture:fixture,board:board)
    let dir = try RoutineTarget.local(fixture,kind:.directory)
    let web = try RoutineTarget.web("https://example.invalid/work")
    center.workspace.name = "工作空间测试"
    center.workspace.add(dir); center.workspace.add(web); center.workspace.add(web)
    precondition(center.workspace.restorable && center.workspace.targets.count == 2)
    for bad in ["file:///tmp","javascript:bad","https://name:pass@example.invalid","mailto:example"] {
        do { _ = try RoutineTarget.web(bad); preconditionFailure("Unsafe workspace URL") } catch {}
    }
    let left = RoutineScreen(key:"left",frame:CGRect(x:-1200,y:0,width:1200,height:900))
    let primary = RoutineScreen(key:"main",frame:CGRect(x:0,y:22,width:800,height:600))
    let rect = CGRect(x:-900,y:225,width:600,height:450)
    let position = RoutineWindow(app:"test",index:0,bounds:rect,screens:[primary,left])!
    precondition(position.resolve([primary,left]) == rect)
    precondition(position.resolve([primary]) == CGRect(x:200,y:172,width:400,height:300))
    precondition(position.resolve([]) == nil)
    let overflow = RoutineWindow(app:"test",index:0,bounds:CGRect(x:-1000,y:-10,width:1024,height:1200),screens:[left])!
    precondition(primary.frame.contains(overflow.resolve([primary])!))
    center.workspace.windows = [position]
    center.save()
    let sid = center.workspace.id
    let copy = RoutineCenter(preferences:preferences,board:board)
    precondition(copy.spaces.first == center.workspace && copy.actions.first?.id == sid)
    precondition(!center.organizer.watching && !center.organizer.moving)
    let boardStamp = board.changeCount
    center.section = .recipes
    center.loadRecipe(RoutineRecipe.examples[0])
    center.text = "PRIVATE_TEST_LINE\nPRIVATE_TEST_LINE\n\n新的行"
    center.save()
    let fresh = RoutineCenter(preferences:preferences,board:board)
    precondition(fresh.recipes.count == 1 && fresh.text.isEmpty && fresh.files.isEmpty)
    precondition(!(preferences.persistentDomain(forName:suite)?.values.compactMap { $0 as? Data }
        .contains { String(decoding:$0,as:UTF8.self).contains("PRIVATE_TEST_LINE") } ?? true))
    fresh.prepare(fresh.recipes[0].id)
    precondition(fresh.section == .recipes && !fresh.running && board.changeCount == boardStamp)
    fresh.prepare(sid)
    precondition(fresh.section == .workspace && fresh.preview == nil)
    center.run()
    let deadline = Date().addingTimeInterval(5)
    while center.running && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
    precondition(center.outputText == "PRIVATE_TEST_LINE\n新的行" && board.changeCount == boardStamp)
    center.copyResult()
    precondition(board.string(forType:.string) == center.outputText)
    center.run(); center.text = "改动"
    precondition(!center.running && center.output == nil)
    let bad = RoutineRecipe(input:.files,steps:[.clean,.ocr])
    do { _ = try RoutineEngine.run(bad,text:"",files:[]); preconditionFailure("Invalid chain ran") } catch {}
    do { _ = try JSONDecoder().decode(RoutineStep.self,from:Data("\"任意命令\"".utf8)); preconditionFailure("Unknown step accepted") } catch {}
    let incoming = fixture.appendingPathComponent("incoming",isDirectory:true)
    try fm.createDirectory(at:incoming,withIntermediateDirectories:false)
    let folder = try RoutineFolder(incoming)
    func make(_ name:String,_ contents:String = "hello") throws -> URL {
        let path = incoming.appendingPathComponent(name)
        try Data(contents.utf8).write(to:path,options:.withoutOverwriting)
        return path
    }
    let a = try make("甲.txt"," a\n\n重复")
    let b = try make("乙.md","重复\n b")
    let executable = try make("执行.txt")
    try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:executable.path)
    _ = try make("tmp.crdownload"); _ = try make("test.download"); _ = try make("demo.command")
    _ = try make("尚未写入.txt","")
    let link = incoming.appendingPathComponent("链接.txt")
    try fm.createSymbolicLink(at:link,withDestinationURL:a)
    let combined = try RoutineEngine.run(.init(input:.files,steps:[.read,.clean,.unique]),text:"",files:[ShelfEntry(a)!,ShelfEntry(b)!])
    precondition(combined.data == Data(" a\n重复\n b".utf8))
    do { try combined.save(a); preconditionFailure("Replaced original file") } catch {}
    do { _ = try RoutineEngine.run(.init(input:.files,steps:[.read]),text:"",files:[ShelfEntry(link)!]); preconditionFailure("Followed symlink") } catch {}
    let all = try RoutineSort.scan(folder,rule:.type)
    precondition(all.ready.count == 2 && all.skipped == 6)
    let dateScan = try RoutineSort.scan(folder,rule:.date)
    precondition(dateScan.ready.first?.group.count == 7)
    let metadata = try PropertyListSerialization.data(fromPropertyList:["https://docs.example.org/api/secret?auth=hidden"],format:.binary,options:0)
    precondition(RoutineSort.sourceGroup(metadata) == "来源 · docs.example.org")
    let noOrigin = try RoutineSort.scan(folder,rule:.source)
    precondition(noOrigin.ready.allSatisfy { $0.group == "来源未知" })
    var arrivals = RoutineArrivalFilter(all)
    let late = try make("新加入.txt")
    let second = try RoutineSort.scan(folder,rule:.type,automatic:true)
    precondition(arrivals.admitted(second).isEmpty)
    precondition(arrivals.admitted(second,at:Date().addingTimeInterval(45)).map(\.name) == [late.lastPathComponent])
    try Data("内容变化".utf8).write(to:b)
    let changed = try RoutineSort.change(folder,files:all.ready)
    precondition(changed.moves.count == 1 && changed.issues.count == 1 && fm.fileExists(atPath:b.path))
    _ = try make("甲.txt","新文件")
    let conflict = try RoutineSort.change(folder,files:changed.moves,undo:true)
    let stillNew = try Data(contentsOf:a)
    precondition(conflict.moves.isEmpty && conflict.issues.count == 1 && stillNew == Data("新文件".utf8))
    try fm.removeItem(at:a)
    let restored = try RoutineSort.change(folder,files:changed.moves,undo:true)
    let original = try Data(contentsOf:a)
    precondition(restored.moves.count == 1 && original == Data(" a\n\n重复".utf8))
    let docs = incoming.appendingPathComponent("文档")
    let previous = try RoutineSort.scan(folder,rule:.type)
    try fm.moveItem(at:docs,to:fixture.appendingPathComponent("old"))
    try fm.createSymbolicLink(at:docs,withDestinationURL:fixture)
    let substituted = try RoutineSort.change(folder,files:previous.ready)
    precondition(substituted.moves.isEmpty && substituted.issues.count == previous.ready.count)
    let tampered = try RoutineSort.scan(folder,rule:.type)
    precondition(tampered.ready.isEmpty && fm.fileExists(atPath:a.path))
    let icon = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:64,pixelsHigh:20,bitsPerSample:8,samplesPerPixel:4,
        hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let png = icon.representation(using:.png,properties:[:])!
    let image = fixture.appendingPathComponent("rotate.png")
    try png.write(to:image,options:.withoutOverwriting)
    let rotated = try RoutineEngine.run(.init(input:.image,steps:[.rotate,.png]),text:"",files:[ShelfEntry(image)!])
    let rep = NSBitmapImageRep(data:rotated.data)!
    precondition(rep.pixelsWide == 20 && rep.pixelsHigh == 64)
    let small = try RoutineEngine.run(RoutineRecipe.examples[2],text:"",files:[ShelfEntry(image)!])
    precondition(small.type == .jpeg && small.data.count <= 500000)
    let savedOriginal = try Data(contentsOf:image)
    precondition(savedOriginal == png)
    print("PASS: routines named actions, display fallback, folder preview, conflicts, overwrite protection, undo, arrival filter and local text/image/file chains")
}

private func checkWorkspaceBindings(fixture:URL,board:NSPasteboard) throws {
    let suite = "Glide.SpaceChecks." + UUID().uuidString
    let preferences = UserDefaults(suiteName:suite)!
    defer { preferences.removePersistentDomain(forName:suite) }
    let old = try JSONSerialization.data(withJSONObject:[
        "id":UUID().uuidString,"name":"旧工作空间","targets":[],"windows":[]
    ])
    let legacy = try JSONDecoder().decode(RoutineWorkspace.self,from:old)
    precondition(legacy.aiModel == nil && legacy.focusMinutes == nil)
    let model = RoutineCenter(preferences:preferences,board:board)
    let option = UUID()
    var activated = [UUID](), starts = [Int]()
    model.availableModels = { [(option,"测试模型")] }
    model.activateModel = { id in activated.append(id); return false }
    model.focusMinutes = { starts.append($0) }
    model.workspace.name = "AI 开发"
    model.workspace.aiModel = option
    model.workspace.focusMinutes = 40
    model.save()
    let saved = RoutineCenter(preferences:preferences,board:board)
    precondition(saved.spaces.first == model.workspace && saved.bindingIssue(model.workspace) != nil)
    saved.availableModels = model.availableModels
    precondition(saved.bindingIssue(model.workspace) != nil)
    model.restore(model.workspace)
    precondition(activated.isEmpty && starts.isEmpty)
    model.preview = model.workspace
    model.availableModels = { [] }
    model.restore(model.workspace)
    precondition(activated.isEmpty && starts.isEmpty && model.spaceMessage.contains("模型不可用"))
    model.availableModels = { [(option,"测试模型")] }
    model.preview = model.workspace
    model.restore(model.workspace)
    precondition(activated == [option] && starts.isEmpty && model.spaceMessage.contains("切换失败"))
    model.activateModel = { id in activated.append(id); return true }
    model.preview = model.workspace
    model.restore(model.workspace)
    precondition(activated == [option,option] && starts == [40])
    let timeout = Date().addingTimeInterval(2)
    while model.spaceBusy && Date() < timeout { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
    precondition(!model.spaceBusy && model.spaceMessage.contains("40 分钟"))
    model.workspace.focusMinutes = -5
    precondition(!model.workspace.restorable)
    let document = fixture.appendingPathComponent("示例.md")
    try Data("# 本地文档".utf8).write(to:document)
    let target = try RoutineTarget.local(document,kind:.document)
    precondition(target.valid && target.documentReader?.lastPathComponent == "TextEdit.app")
    let alias = fixture.appendingPathComponent("别名.md")
    try FileManager.default.createSymbolicLink(at:alias,withDestinationURL:document)
    let shell = fixture.appendingPathComponent("危险.command")
    try Data("test".utf8).write(to:shell)
    let script = fixture.appendingPathComponent("伪装.txt")
    try Data("#!/bin/sh".utf8).write(to:script)
    let executable = fixture.appendingPathComponent("可执行.md")
    try Data("test".utf8).write(to:executable)
    try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:executable.path)
    for path in [alias,shell,script,executable] {
        do { _ = try RoutineTarget.local(path,kind:.document); preconditionFailure("Unexpected document type") }
        catch {}
    }
    try Data("新内容".utf8).write(to:document,options:.atomic)
    precondition(!target.valid)
    print("PASS: legacy workspace, confirmed model/timer bindings, missing model rejection, document identity and type restrictions")
}
