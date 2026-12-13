import AppKit
import SwiftUI

func checkLargeAnnotationOutput(board: NSPasteboard) throws {
    precondition(board.name != NSPasteboard.general.name)
    let size = CGSize(width:3840,height:2160)
    let space = CGColorSpace(name:CGColorSpace.sRGB)!
    let c = CGContext(data:nil,width:Int(size.width),height:Int(size.height),bitsPerComponent:8,
                      bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    let colors = [CGColor(gray:0.95,alpha:1),CGColor(gray:0.35,alpha:1)] as CFArray
    let gradient = CGGradient(colorsSpace:space,colors:colors,locations:[0,1])!
    c.drawLinearGradient(gradient,start:.zero,end:CGPoint(x:3840,y:2160),options:[])
    let file = NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.jpeg,properties:[.compressionFactor:0.9])!
    let model = AnnotationModel()
    precondition(model.load(file))
    let cover = ImageMark(tool:.cover,color:.red,start:CGPoint(x:200,y:200),end:CGPoint(x:500,y:550),width:6)
    model.add(cover)
    let window = NSWindow(contentRect:CGRect(x:-1800,y:-1600,width:550,height:320),styleMask:.titled,backing:.buffered,defer:false)
    var copies = 0
    let host = NSHostingView(rootView:AnnotationPanel(model:model,capture:{},onCopy:{ copies += 1 },board:board))
    window.contentView = host; window.orderBack(nil)
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until:Date().addingTimeInterval(0.08))
    func canvas(_ v: NSView) -> NSView? {
        if v.identifier?.rawValue == "annotation-canvas" { return v }
        for sub in v.subviews { if let found = canvas(sub) { return found } }
        return nil
    }
    let view = canvas(host)!
    func copyFromCanvas() { precondition(NSApp.sendAction(#selector(NSText.copy(_:)),to:view,from:nil)) }
    func wait() {
        let deadline = Date().addingTimeInterval(15)
        while model.isExporting && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.015)) }
        precondition(!model.isExporting,"4K 导出超时")
    }

    var mainResponsive = false
    DispatchQueue.main.async { mainResponsive = model.isExporting }
    let started = ProcessInfo.processInfo.systemUptime
    copyFromCanvas()
    let dispatchMilliseconds = (ProcessInfo.processInfo.systemUptime-started)*1000
    copyFromCanvas()
    precondition(model.isExporting && copies == 0)
    wait()
    precondition(mainResponsive && copies == 1,"PNG 编码期间主队列须响应，重复复制只交付一次")
    let totalMilliseconds = (ProcessInfo.processInfo.systemUptime-started)*1000
    print(String(format:"PASS: 3840×2160 canvas Copy returned in %.1f ms, PNG delivered in %.1f ms; main queue processed input during export",dispatchMilliseconds,totalMilliseconds))
    let output = NSBitmapImageRep(data:board.data(forType:.png)!)!
    precondition(output.pixelsWide == 3840 && output.pixelsHigh == 2160)

    copyFromCanvas()
    board.clearContents(); board.setString("新输入",forType:.string)
    wait()
    precondition(board.string(forType:.string) == "新输入" && copies == 1)

    copyFromCanvas()
    model.add(ImageMark(tool:.number,color:.blue,start:.zero,end:.zero,text:"1",width:3))
    wait()
    precondition(board.string(forType:.string) == "新输入" && copies == 1 && model.hasUnexportedChanges)

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
    defer { try? FileManager.default.removeItem(at:folder) }
    let destination = folder.appendingPathComponent("共享画面.png")
    model.saveOutput(to:destination); model.cancelExport(); wait()
    precondition(!FileManager.default.fileExists(atPath:destination.path))
    model.saveOutput(to:destination)
    let newer = Data("同时创建的文件".utf8)
    try newer.write(to:destination)
    wait()
    let unchanged = try Data(contentsOf:destination)
    precondition(unchanged == newer,"延迟文件发布不得替换新创建的目标")
    model.saveOutput(to:destination); wait()
    let saved = try Data(contentsOf:destination)
    precondition(NSBitmapImageRep(data:saved)?.pixelsWide == 3840 && !model.hasUnexportedChanges)

    let project = folder.appendingPathComponent("标注.mackitshot")
    model.saveOutput(to:project,project:true); wait()
    let restored = AnnotationModel()
    try restored.readProject(at:project)
    precondition(restored.scene == model.scene && restored.image?.width == 3840)
    let provider = model.dragProvider()
    var dragged: Data?
    provider.loadDataRepresentation(forTypeIdentifier:"public.png") { data,_ in DispatchQueue.main.async { dragged = data } }
    let dragDeadline = Date().addingTimeInterval(10)
    while dragged == nil && Date() < dragDeadline { RunLoop.main.run(until:Date().addingTimeInterval(0.02)) }
    precondition(dragged == saved,"按需拖出与已保存 PNG 应一致")
}
