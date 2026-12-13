import AppKit

func checkLocalActions(_ bench: Workbench) throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false)
    defer { try? FileManager.default.removeItem(at:temp) }
    let source = temp.appendingPathComponent("带 空格 # & 引号'.md")
    try Data("# 路由校验".utf8).write(to:source)
    let link = try LocalActionRequest(action:.markdown,paths:[source.path]).url
    let request = try LocalActionRequest(link)
    precondition(request.files.first?.path == source.path && request.action == .markdown)
    let current = bench.reader.document?.id
    bench.openLocalAction(link,confirm:{ _ in false })
    precondition(bench.reader.document?.id == current && !bench.reader.working)
    bench.openLocalAction(link,confirm:{ r in r.files.first?.path == source.path })
    let deadline = Date().addingTimeInterval(5)
    while bench.reader.working && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.035)) }
    precondition(bench.reader.document?.source == "# 路由校验")
    for invalid in ["mackit-local://action?tool=history&file=/tmp/test",
                    "mackit-local://action?tool=markdown&file=relative.md",
                    "mackit-local://action?tool=search&tool=text",
                    "mackit-local://action?tool=convert&channel=https://test.invalid"] {
        precondition((try? LocalActionRequest(URL(string:invalid)!)) == nil)
    }
}
