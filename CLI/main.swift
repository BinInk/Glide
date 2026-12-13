import AppKit
import Foundation

func fail(_ code: Int32, _ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let help = """
mackit url TOOL [ABSOLUTE_PATH ...]     输出可用于「打开 URL」的工具链接
mackit open TOOL [ABSOLUTE_PATH ...]    打开本机工具并确认传入文件
mackit format-json                     从标准输入读取 UTF-8 JSON，写入标准输出
TOOL: screenshot history markdown convert shelf text search
退出码：0 成功，64 参数错误，65 数据无效，66 文件不可用，69 应用不可用，74 读写失败。
"""
let args = Array(CommandLine.arguments.dropFirst())
guard let op = args.first else { fail(64,help) }
switch op {
case "help","--help","-h": print(help)
case "format-json":
    guard args.count == 1 else { fail(64,help) }
    do {
        var data = Data()
        while let chunk = try FileHandle.standardInput.read(upToCount:64*1024), !chunk.isEmpty {
            guard data.count + chunk.count <= 4*1024*1024 else { fail(65,"单次输入最多 4 MB。") }
            data.append(chunk)
        }
        guard let string = String(data:data,encoding:.utf8) else { fail(65,"需要 UTF-8 JSON。") }
        var json = JSONLayout(string)
        do { print(try json.formatted()) }
        catch { fail(65,error.localizedDescription) }
    } catch { fail(74,error.localizedDescription) }
case "url","open":
    guard args.count >= 2, let action = LocalAction(rawValue:args[1]) else { fail(64,help) }
    let route: LocalActionRequest
    do { route = try LocalActionRequest(action:action,paths:Array(args.dropFirst(2))) }
    catch { fail(64,error.localizedDescription) }
    if op == "url" { print(route.url.absoluteString); exit(0) }
    guard route.files.allSatisfy({ FileManager.default.fileExists(atPath:$0.path) }) else { fail(66,"输入文件不可用。") }
    let executable = URL(fileURLWithPath:CommandLine.arguments[0]).standardizedFileURL.resolvingSymlinksInPath()
    let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard Bundle(url:app)?.bundleIdentifier == "local.mackit.workbench" else { fail(69,"请从 Glide.app 的 Contents/Helpers 目录运行此工具。") }
    var done = false
    NSWorkspace.shared.open([route.url],withApplicationAt:app,configuration:.init()) { _, error in
        if let error { fail(69,error.localizedDescription) }; done = true
    }
    let deadline = Date().addingTimeInterval(15)
    while !done && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }
    if !done { fail(69,"调用应用超时。") }
default: fail(64,help)
}
