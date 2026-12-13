import Foundation

func checkBatchScheduling(in scratch: URL) throws {
    let image = scratch.appendingPathComponent("排队原图.tiff")
    try AnnotationPractice.image()!.write(to:image)
    let output = scratch.appendingPathComponent("排队输出")
    try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
    let photos = ImageToolsModel()
    photos.add([image])
    let shelf = FileShelfModel(preferences:UserDefaults(suiteName:UUID().uuidString)!,archiveURL:scratch.appendingPathComponent("queue.plist"))
    shelf.add([image])
    let gate = DispatchSemaphore(value:0)
    BatchScheduler.shared.submit("验收占位") { _ = gate.wait(timeout:.now() + 5) }
    photos.export(into:output)
    shelf.recognize()
    precondition(BatchScheduler.shared.jobs.suffix(3).map(\.title) == ["验收占位","图片转换","暂存架识字"])
    photos.cancelExport()
    gate.signal()
    let deadline = Date().addingTimeInterval(20)
    while (photos.working || shelf.working || !BatchScheduler.shared.jobs.isEmpty) && Date() < deadline {
        RunLoop.main.run(until:Date().addingTimeInterval(0.03))
    }
    precondition(photos.items.first?.failure != nil && photos.items.first?.output == nil && shelf.failedOCR.isEmpty)
    precondition(shelf.objects.contains { $0.clip?.plain?.contains("example") == true })
    photos.retryFailures()
    let retry = Date().addingTimeInterval(20)
    while photos.working && Date() < retry { RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }
    precondition(photos.items.first?.output != nil)
}
