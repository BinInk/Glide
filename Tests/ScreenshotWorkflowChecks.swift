import AppKit
import Foundation
import UniformTypeIdentifiers

func checkScreenshotWorkflow(_ bench: Workbench, source: Data) throws {
    try checkLocalActions(bench)
    let checkAccess = bench.screenAccessCheck, requestAccess = bench.screenAccessRequest
    let priorScope = bench.shots.scope, priorDelay = bench.shots.delay
    let priorAX = bench.accessibilityAllowed
    let permissions = GlidePermissionStatus()
    var reads = 0
    bench.screenAccessCheck = { reads += 1; return reads == 2 }
    bench.screenAccessRequest = { fatalError("Status checks must not request access") }
    permissions.refresh(bench)
    precondition(reads == 0)
    permissions.expanded = true
    permissions.refresh(bench)
    precondition(!permissions.screenAllowed && reads == 1)
    permissions.refresh(bench)
    precondition(permissions.screenAllowed && reads == 2)
    permissions.refresh(bench)
    precondition(!permissions.screenAllowed && reads == 3)
    bench.accessibilityAllowed = priorAX
    print("PASS: permission status refresh handles grants and revocation without requesting access")
    bench.screenAccessCheck = { false }
    bench.screenAccessRequest = { false }
    bench.shots.scope = .window; bench.shots.delay = 5
    bench.capture(.recognize)
    precondition(bench.pendingCapture?.scope == .window && bench.pendingCapture?.mode == .recognize && bench.pendingCapture?.delay == 5)
    bench.cancelPendingCapture()
    bench.screenAccessCheck = { true }
    bench.continuePendingCapture()
    precondition(bench.pendingCapture == nil && !bench.busy && !bench.captureNeedsPermission)
    bench.screenAccessCheck = checkAccess; bench.screenAccessRequest = requestAccess
    bench.shots.scope = priorScope; bench.shots.delay = priorDelay
    let model = AnnotationModel()
    precondition(model.load(source))
    let cover = ImageMark(tool:.cover,color:.red,start:CGPoint(x:20,y:20),end:CGPoint(x:80,y:80),width:4)
    let arrow = ImageMark(tool:.arrow,color:.blue,start:CGPoint(x:100,y:90),end:CGPoint(x:120,y:100),width:3)
    model.add(cover)
    model.add(arrow)
    var edited = arrow
    edited.end = CGPoint(x:140,y:120)
    model.replace(edited)
    precondition(model.marks.last?.end == edited.end)
    model.undo()
    precondition(model.marks.last?.end == arrow.end)
    model.redo()
    model.crop(to:CGRect(x:25,y:30,width:44,height:42))
    let png = try model.png()
    let bitmap = NSBitmapImageRep(data:png)!
    precondition(bitmap.pixelsWide == 44 && bitmap.pixelsHigh == 42)
    for x in 0..<bitmap.pixelsWide {
        for y in 0..<bitmap.pixelsHigh {
            let c = bitmap.colorAt(x:x,y:y)!.usingColorSpace(.sRGB)!
            precondition(c.alphaComponent == 1 && c.redComponent < 0.4 && c.greenComponent < 0.4 && c.blueComponent < 0.4, "遮挡导出应覆盖每一像素")
        }
    }
    model.rotateClockwise()
    let rotated = try NSBitmapImageRep(data:model.png())!
    precondition(rotated.pixelsWide == 42 && rotated.pixelsHigh == 44)
    precondition(rotated.colorAt(x:0,y:0)!.usingColorSpace(.sRGB)!.redComponent < 0.4)
    model.undo()
    precondition(model.scene.quarterTurns == nil)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mackitshot")
    defer { try? FileManager.default.removeItem(at:folder) }
    try model.writeProject(to:folder)
    try checkScreenshotComposition(folder)
    let restored = AnnotationModel()
    try restored.readProject(at:folder)
    precondition(restored.scene == model.scene && !restored.hasUnexportedChanges)
    restored.selected = cover.id
    restored.removeSelected()
    precondition(restored.hasUnexportedChanges && restored.marks == [edited])
    restored.undo()
    precondition(!restored.hasUnexportedChanges)
    try Data("损坏".utf8).write(to:folder.appendingPathComponent("scene-v1.plist"))
    try restored.readProject(at:folder)
    precondition(restored.message.contains("预览图") && restored.marks.isEmpty && restored.image?.width == 44)

    let screen = CGRect(x:-1920,y:-380,width:1920,height:1080)
    let quartz = ScreenRegion.quartzRect(CGRect(x:11,y:100,width:40,height:20),localSize:screen.size,display:screen)
    precondition(quartz == CGRect(x:-1909,y:580,width:40,height:20))
    let id = NSScreen.main.flatMap(ScreenRegion.displayID)!
    precondition(ScreenRegion(displayID:id,localRect:CGRect(x: -10,y:0,width:20,height:10)).argument == nil)

    bench.shots.clear()
    bench.finishCapture(png,mode:.copy,wasVisible:false)
    guard let entry = bench.shots.selected else { preconditionFailure("截图结果缺失") }
    let previousShow = bench.show
    var shown: Page?
    bench.show = { shown = $0 }
    if bench.annotation.image == nil { precondition(bench.annotation.load(source)) }
    bench.annotation.add(cover)
    let before = bench.annotation.scene
    bench.openScreenshotResult(entry.id)
    precondition(shown == .shots && bench.shots.reviewingExports && bench.shots.chosen == entry.id)
    precondition(bench.annotation.scene == before && bench.annotation.hasUnexportedChanges)
    bench.annotation.undo()
    bench.show = previousShow
    let provider = entry.dragProvider()
    precondition(provider.hasItemConformingToTypeIdentifier(UTType.png.identifier))
    var dragged: Data?
    provider.loadDataRepresentation(forTypeIdentifier:UTType.png.identifier) { bytes,_ in DispatchQueue.main.async { dragged = bytes } }
    let until = Date().addingTimeInterval(5)
    while dragged == nil && Date() < until { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
    precondition(dragged == png)
    bench.shots.pin.show(png)
    precondition(bench.shots.pin.isVisible)
    bench.shots.pin.close()
    precondition(!bench.shots.pin.isVisible)
    bench.shots.clear()
    precondition(bench.shots.selected == nil)
}
