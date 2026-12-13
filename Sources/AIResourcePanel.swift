import SwiftUI
import AppKit

final class AIResourceManager: ObservableObject {
    @Published var draft = ResourceDraft() { didSet { preview = nil; message = "" } }
    @Published var directory: URL? { didSet { preview = nil; message = "" } }
    @Published private(set) var preview: ResourceChange?
    @Published private(set) var lastChange: ResourceUndo?
    @Published private(set) var message = ""
    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "选择项目目录"
        if panel.runModal() == .OK { directory = panel.url }
    }
    func review() {
        guard let directory else { message = "请先选择项目目录。"; return }
        do { preview = try ClientResources.prepare(root: directory, draft: draft); message = "" }
        catch { preview = nil; message = error.localizedDescription }
    }
    func cancel() { preview = nil; message = "已取消此次变更。" }
    func apply() {
        guard let change = preview else { return }
        do { lastChange = try change.apply(); message = "已写入 " + change.target.path; preview = nil }
        catch { message = error.localizedDescription; preview = nil }
    }
}
extension AIResourceManager {
    func confirmUndo() {
        guard let lastChange else { return }
        let alert = NSAlert()
        alert.messageText = lastChange.previous == nil ? "移除刚写入的资源文件？" : "恢复上次写入前的配置？"
        alert.informativeText = lastChange.file.url.path
        alert.addButton(withTitle: "撤销写入")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { undo() }
    }
    func undo() {
        guard let lastChange else { return }
        do { try lastChange.apply(); self.lastChange = nil; message = "已撤销对 " + lastChange.file.url.path + " 的写入。"; preview = nil }
        catch { message = error.localizedDescription }
    }
}
struct AIResourcePanel: View {
    @ObservedObject var model: AIResourceManager
    var body: some View {
        DisclosureGroup("项目提示词、技能与 MCP 服务") {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Button("选择项目…") { model.choose() }
                    Text(model.directory?.path ?? "选择要配置的本地项目").font(.caption).lineLimit(1).truncationMode(.middle)
                }
                HStack {
                    Picker("客户端", selection: $model.draft.client) {
                        ForEach(ResourceClient.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                    }.fixedSize()
                    Picker("资源", selection: $model.draft.kind) {
                        ForEach(ResourceKind.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                    }.fixedSize()
                }
                TextField("资源名，例如 meeting-notes", text: $model.draft.name).textFieldStyle(.roundedBorder)
                if model.draft.kind == .skill { TextField("这项技能用于什么任务", text: $model.draft.description).textFieldStyle(.roundedBorder) }
                if model.draft.kind == .mcp {
                    Picker("连接方式", selection: $model.draft.transport) {
                        ForEach(ResourceTransport.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                    }.pickerStyle(.segmented).fixedSize()
                    if model.draft.transport == .stdio {
                        TextField("启动程序或可执行文件路径", text: $model.draft.command).textFieldStyle(.roundedBorder)
                        Text("参数，每行一个").font(.caption)
                        TextEditor(text: $model.draft.arguments).font(.system(.caption, design: .monospaced)).frame(height: 52)
                    } else { TextField("HTTPS 服务地址", text: $model.draft.address).textFieldStyle(.roundedBorder) }
                } else {
                    Text("正文").font(.caption)
                    TextEditor(text: $model.draft.body).font(.system(.body, design: .monospaced)).frame(height: 72)
                }
                if let preview = model.preview {
                    Divider()
                    Text(preview.target.path).font(.caption).textSelection(.enabled)
                    Text(preview.permission).font(.callout).foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            if !preview.removed.isEmpty { Text(preview.removed.split(separator: "\n", omittingEmptySubsequences: false).map { "− " + $0 }.joined(separator: "\n")).foregroundStyle(.red) }
                            Text(preview.added.split(separator: "\n", omittingEmptySubsequences: false).map { "+ " + $0 }.joined(separator: "\n")).foregroundStyle(.primary)
                        }.font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 170).padding(5).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                    HStack { Button("取消") { model.cancel() }; Button("确认写入项目") { model.apply() }.buttonStyle(GlidePrimaryStyle()) }
                } else { Button("预览文件变更") { model.review() }.disabled(model.directory == nil) }
                if let last = model.lastChange {
                    Button("撤销上次写入 · " + last.file.url.lastPathComponent) { model.confirmUndo() }
                        .help(last.file.url.path)
                }
                if !model.message.isEmpty { Text(model.message).font(.caption).textSelection(.enabled) }
            }.padding(.top, 8)
        }
    }
}
