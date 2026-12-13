import AppKit
import SwiftUI

enum ScreenshotFlow: String, CaseIterable { case compress = "压缩并复制", text = "识字并整理", ai = "识字并准备 AI 摘要" }
final class ScreenshotWorkflow: ObservableObject {
    @Published var presented = false
    @Published private(set) var input: Data?
    @Published private(set) var flow = ScreenshotFlow.compress
    @Published var kilobytes = "500" { didSet { if kilobytes != oldValue { cancel(); sample = nil } } }
    @Published private(set) var sample: CompressionSample?
    @Published private(set) var text = ""
    @Published private(set) var working = false
    @Published var error = ""
    private var cancellation: BatchCancellation?
    func prepare(_ png: Data, as action: ScreenshotFlow) {
        cancel()
        flow = action; input = png; sample = nil; text = ""; error = ""; presented = true
    }
    func cancel() { cancellation?.cancel(); cancellation = nil; working = false }
    func process() {
        guard let input, !working else { return }
        let limit = Int(kilobytes) ?? 0
        let flow = self.flow
        if flow == .compress && !(1...1000000).contains(limit) { error = "输入 1–1,000,000 kB 的目标大小。"; return }
        let token = BatchCancellation()
        cancellation = token; working = true; error = ""
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                var sample: CompressionSample?
                var output = ""
                if flow == .compress {
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
                    defer { try? FileManager.default.removeItem(at:file) }
                    try input.write(to:file,options:.withoutOverwriting)
                    sample = try TargetJPEG.measure(file,byteLimit:limit * 1000,maxEdge:nil,quality:0.88,cancellation:token)
                } else {
                    output = try Workbench.recognizeText(in:input)
                    if output.isEmpty { throw DocumentToolError.message("没有识别到文字。") }
                }
                DispatchQueue.main.async {
                    guard self.cancellation === token else { return }
                    self.sample = sample; self.text = output; self.working = false
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.cancellation === token else { return }
                    self.error = error.localizedDescription; self.working = false
                }
            }
        }
    }
    func complete(in bench: Workbench) {
        if let sample {
            bench.board.clearContents()
            guard bench.board.setData(sample.data,forType:NSPasteboard.PasteboardType("public.jpeg")) else { error = "复制失败，请重试。"; return }
            bench.status = "已复制 JPEG · \(sample.data.count) 字节。"
        } else if !text.isEmpty {
            if flow == .ai { bench.channels.prepareWriting(text,action:.summarize); bench.show(.channels) }
            else { bench.textTools.source = text; bench.show(.text) }
        } else { return }
        presented = false
    }
}
struct ScreenshotWorkflowSheet: View {
    @ObservedObject var workflow: ScreenshotWorkflow
    let bench: Workbench
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(workflow.flow.rawValue).font(.title3.bold())
            if let data = workflow.input, let image = NSImage(data:data) {
                HStack { Image(nsImage:image).resizable().scaledToFit().frame(width:120,height:68); Text("输入截图 · \(data.count) 字节").font(.caption) }
            }
            if workflow.flow == .compress {
                HStack { Text("目标上限"); TextField("500",text:$workflow.kilobytes).frame(width:95); Text("kB") }
            }
            Button(workflow.flow == .compress ? "压缩并预览" : "识别文字") { workflow.process() }.disabled(workflow.working)
            if let sample = workflow.sample, let image = NSImage(data:sample.data) {
                HStack { Image(nsImage:image).resizable().scaledToFit().frame(width:120,height:68); Text(sample.dimensions + " · " + String(sample.data.count) + " 字节") }
            }
            if !workflow.text.isEmpty { ScrollView { Text(workflow.text).textSelection(.enabled) }.frame(maxHeight:150) }
            if workflow.working { ProgressView().controlSize(.small) }
            if !workflow.error.isEmpty { Text(workflow.error).foregroundStyle(.orange) }
            HStack { Button("取消") { workflow.cancel(); workflow.presented = false }; Spacer()
                Button(workflow.flow == .compress ? "复制 JPEG" : workflow.flow == .ai ? "预览发送内容" : "打开文本整理") { workflow.complete(in:bench) }
                    .disabled(workflow.sample == nil && workflow.text.isEmpty)
            }
        }.padding(18).frame(width:430).onDisappear { workflow.cancel() }
    }
}
