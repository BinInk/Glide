import AppKit
import SwiftUI

func dualExportChecks(scratch: URL) throws {
    let manager = FileManager.default
    let directory = scratch.appendingPathComponent("双输出 \(UUID())",isDirectory:true)
    try manager.createDirectory(at:directory,withIntermediateDirectories:true)
    let suite = "DualCaptureChecks." + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    let board = NSPasteboard.withUniqueName()
    defer { prefs.removePersistentDomain(forName:suite); board.releaseGlobally() }
    let model = AnnotationModel(preferences:prefs)
    let context = CGContext(data:nil,width:320,height:180,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray:0.95,alpha:1))
    context.fill(CGRect(x:0,y:0,width:320,height:180))
    let source = NSBitmapImageRep(cgImage:context.makeImage()!).representation(using:.png,properties:[:])!
    precondition(model.load(source))
    model.crop(to:CGRect(x:3,y:5,width:300,height:160))
    model.add(ImageMark(tool:.cover,color:.ink,start:CGPoint(x:30,y:30),end:CGPoint(x:110,y:50),width:4))
    var exported = [Data](), files = [URL](), receipts = 0, returns = 0
    model.onOutput = { exported.append($0) }
    model.onDualSave = { url in
        precondition((try? Data(contentsOf:url)) == exported.last,"历史数据与磁盘 PNG 不一致")
        files.append(url)
    }
    model.onDualReceipt = { _ in receipts += 1 }
    func complete() {
        let deadline = Date().addingTimeInterval(12)
        while model.isExporting && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.005)) }
        precondition(!model.isExporting)
    }
    func noPrompt(_:URL?,_:Bool) -> URL? { preconditionFailure("不应重复询问目录") }
    func dual() { model.copyAndSave(to:board,choose:noPrompt) { returns += 1 } }
    func count() -> Int { (try! manager.contentsOfDirectory(atPath:directory.path)).count }
    board.clearContents()
    board.setString("原内容",forType:.string)
    model.copyAndSave(to:board,choose:{ _,_ in nil }) { preconditionFailure() }
    precondition(model.dualFolder == nil && board.string(forType:.string) == "原内容" && count() == 0)

    let panel = QuickCaptureWindow(contentRect:CGRect(x:-1800,y:-1600,width:600,height:400),
                                   styleMask:.borderless,backing:.buffered,defer:false)
    panel.captureModel = model
    panel.dualCapture = {
        model.copyAndSave(to:board,choose:{ current,exporting in
            precondition(current == nil && exporting)
            return directory
        }) { returns += 1 }
    }
    let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command,.shift],timestamp:0,
                                 windowNumber:panel.windowNumber,context:nil,characters:"S",
                                 charactersIgnoringModifiers:"S",isARepeat:false,keyCode:1)!
    let editor = NSTextView()
    panel.contentView = editor
    panel.makeFirstResponder(editor)
    precondition(panel.performKeyEquivalent(with:event))
    precondition(model.isExporting)
    complete()
    precondition(returns == 1 && receipts == 1 && files.count == 1 && exported.count == 1 && count() == 1)
    let flattened = try model.png()
    precondition(board.data(forType:.png) == flattened && exported[0] == flattened)
    precondition(NSBitmapImageRep(data:flattened)?.pixelsWide == 300 && !model.hasUnexportedChanges)
    precondition(model.dualFolder != nil && AnnotationModel(preferences:prefs).dualFolder == model.dualFolder)
    // A long save path and the additional destination menu must both fit
    // the floating editor's existing minimum width, without showing a window.
    let host = NSHostingView(rootView:AnnotationPanel(model:model,capture:{},board:board).padding(9))
    let editorWindow = NSWindow(contentRect:CGRect(x:-1800,y:-1600,width:500,height:310),
                                styleMask:[.titled,.resizable],backing:.buffered,defer:false)
    editorWindow.contentView = host
    func checkSize() {
        editorWindow.setContentSize(CGSize(width:500,height:310))
        RunLoop.main.run(until:Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()
        precondition(host.fittingSize.width <= 500, "标注窗口过宽 \(host.fittingSize.width)")
    }
    checkSize()

    // The same frame can be taken again without writing a second file. A user
    // edit on disk must be preserved even if the canvas has not changed.
    dual(); complete()
    precondition(count() == 1 && files[0] == files[1])
    let edited = Data("用户已修改".utf8)
    try edited.write(to:files[0],options:.atomic)
    dual(); complete()
    precondition(count() == 2 && (try? Data(contentsOf:files[0])) == edited)
    let calls = returns
    model.rotateClockwise()
    dual()
    board.clearContents()
    board.setString("其他应用的新内容",forType:.string)
    complete()
    precondition(returns == calls && receipts == calls && count() == 3)
    precondition(board.string(forType:.string) == "其他应用的新内容" && model.message.contains("剪贴板已更新"))
    dual(); complete()
    precondition(returns == calls + 1 && count() == 3 && board.data(forType:.png) == exported.last)
    let prior = board.changeCount
    model.rotateClockwise()
    dual(); model.cancelExport(); complete()
    dual(); model.rotateClockwise(); complete()
    precondition(count() == 3 && board.changeCount == prior && model.hasUnexportedChanges)

    // Explicitly force identical timestamps and prepare both outputs before
    // either is published. No blind overwrite after a preflight existence check.
    let stamp = Date(timeIntervalSince1970:1_700_000_000)
    let folder = model.dualFolder!
    let first = DualCaptureExport(png:flattened,in:folder,previous:nil,progress:Progress(totalUnitCount:1))
    let second = DualCaptureExport(png:source,in:folder,previous:nil,progress:Progress(totalUnitCount:1))
    let a = try first.publish(now:stamp), b = try second.publish(now:stamp)
    precondition(a != b && (try? Data(contentsOf:a)) == flattened && (try? Data(contentsOf:b)) == source)
    let reuse = DualCaptureExport(png:flattened,in:folder,previous:a,progress:Progress(totalUnitCount:1))
    try manager.removeItem(at:a)
    try manager.createSymbolicLink(at:a,withDestinationURL:b)
    do { _ = try reuse.publish(); preconditionFailure("旧 PNG 已变为符号链接") } catch {}
    let staged = DualCaptureExport(png:flattened,in:folder,previous:nil,progress:Progress(totalUnitCount:1))
    let moved = directory.appendingPathExtension("moved")
    try manager.moveItem(at:directory,to:moved)
    try manager.createDirectory(at:directory,withIntermediateDirectories:true)
    do { _ = try staged.publish(); preconditionFailure("目录已替换") } catch {}
    dual(); complete()
    precondition(model.dualFolder == nil && AnnotationModel(preferences:prefs).dualFolder == nil)
    checkSize()
    precondition(count() == 0 && model.message.contains("已复制，未保存") && board.data(forType:.png) == exported.last)
    precondition(returns == calls + 1 && receipts == returns)
    let replacement = try CaptureSaveFolder(directory)
    model.setDualFolder(replacement)
    model.copyForUser(to:board) {}
    complete()
    precondition(count() == 0,"普通复制不应自动保存")
    let beforeSave = board.changeCount
    let single = directory.appendingPathComponent("仅保存.png")
    model.saveOutput(to:single)
    complete()
    precondition(files.last == single && board.changeCount == beforeSave)
    model.saveOutput(to:directory.appendingPathComponent("工程.mackitshot"),project:true)
    complete()
    precondition(files.last == single && board.changeCount == beforeSave)
    print("PASS: ⇧⌘S single PNG to clipboard + disk, remembered folder, collision, retry, replaced folder, newer copy, cancellation and unchanged ordinary exports")
}
