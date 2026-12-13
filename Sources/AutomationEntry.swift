import AppKit
import SwiftUI

extension Workbench {
    func openLocalAction(_ url: URL, confirm: ((LocalActionRequest) -> Bool)? = nil) {
        do {
            let request = try LocalActionRequest(url)
            guard request.files.isEmpty || (confirm ?? Self.confirmLocalAction)(request) else { return }
            for file in request.files where !FileManager.default.fileExists(atPath:file.path) {
                throw LocalActionRequest.Invalid(reason:"找不到输入文件：" + file.path)
            }
            switch request.action {
            case .screenshot: show(.shots)
            case .history: show(.history)
            case .search: show(.home); openCommands()
            case .text: show(.text)
            case .markdown:
                show(.reader)
                if let file = request.files.first { reader.open(file) }
            case .convert:
                show(.images)
                guard !images.working else { status = "当前转换批次进行中，请完成后再次打开。"; return }
                images.add(request.files)
            case .shelf:
                show(.shelf); shelf.add(request.files)
            }
        } catch { report(error.localizedDescription) }
    }

    private static func confirmLocalAction(_ request: LocalActionRequest) -> Bool {
        NSApp.unhide(nil); NSApp.activate()
        let a = NSAlert()
        a.messageText = "将这些本地文件交给「" + request.action.name + "」？"
        a.informativeText = "来自快捷指令、终端或其他应用的请求。确认后读取列出的文件。"
        let scroll = NSScrollView(frame:CGRect(x:0,y:0,width:420,height:100))
        let text = NSTextView(frame:scroll.bounds)
        text.isEditable = false
        text.isSelectable = true
        text.string = request.files.map { $0.resolvingSymlinksInPath().path }.joined(separator:"\n")
        text.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        scroll.documentView = text; scroll.hasVerticalScroller = true
        a.accessoryView = scroll
        a.addButton(withTitle:"取消"); a.addButton(withTitle:"打开")
        return a.runModal() == .alertSecondButtonReturn
    }
}

struct AutomationActionsCard: View {
    let bench: Workbench
    private func copy(_ string: String) {
        bench.board.clearContents()
        bench.status = bench.board.setString(string,forType:.string) ? "已复制，可粘贴到快捷指令。" : "复制失败。"
    }
    var body: some View {
        DisclosureGroup("快捷指令与命令行") {
            VStack(alignment:.leading,spacing:8) {
                Text("在 macOS 快捷指令里添加「打开 URL」，粘贴工具链接。文件动作会显示本地路径供确认。").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Menu("复制工具链接") {
                        ForEach(LocalAction.allCases,id:\.self) { tool in
                            Button(tool.name) { if let link = try? LocalActionRequest(action:tool,paths:[]).url { copy(link.absoluteString) } }
                        }
                    }.fixedSize()
                    Button("在 Finder 显示命令行工具") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/mackit")])
                    }
                }
                Text("mackit help 可查看可用子命令。format-json 从标准输入读取并输出，可用于「运行 Shell 脚本」。").font(.caption).foregroundStyle(.secondary)
            }.padding(.top,7)
        }
    }
}
