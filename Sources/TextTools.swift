import AppKit
import SwiftUI
import CryptoKit

enum TextOperation: String, CaseIterable {
    case unique = "逐行去重", trim = "清理空行", sort = "按行排序", json = "格式化 JSON"
    case compactJSON = "压成一行", timestamp = "时间戳"
    case fromYaml = "YAML → JSON", toYaml = "JSON → YAML 流式文本"
    case encode64 = "Base64 编码", decode64 = "Base64 解码", encodeURL = "URL 组件编码", decodeURL = "URL 解码"
    case unix = "Unix 秒 → UTC", millis = "Unix 毫秒 → UTC", uuid = "生成 UUID", sha = "SHA-256", diff = "逐行对比"
    func apply(to source: String, other: String = "") throws -> String {
        switch self {
        case .json, .compactJSON:
            var layout = JSONLayout(source)
            let pretty = try layout.formatted()
            guard self == .compactJSON else { return pretty }
            // Retain the source tokens, including very large numbers and duplicate keys.
            var quoted = false, escape = false
            var compact = [UInt8]()
            for byte in pretty.utf8 {
                if !quoted && [9,10,13,32].contains(byte) { continue }
                compact.append(byte)
                if escape { escape = false }
                else if byte == 92 { escape = true }
                else if byte == 34 { quoted.toggle() }
            }
            return String(decoding:compact,as:UTF8.self)
        case .timestamp:
            let value = try LocalTextTime(source)
            return [.seconds, .milliseconds].contains(value.interpreted) ? value.utc : String(value.milliseconds)
        case .fromYaml: return try YAMLLayout.json(source)
        case .toYaml:
            var layout = JSONLayout(source)
            return "---\n" + (try layout.formatted()) + "\n"
        case .encode64: return Data(source.utf8).base64EncodedString()
        case .decode64:
            let compact = source.filter { !$0.isWhitespace }
            guard let data = Data(base64Encoded: compact), let text = String(data: data, encoding: .utf8) else { throw DocumentToolError.message("请输入有效的 Base64 编码 UTF-8 文本。") }
            return text
        case .encodeURL:
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
            return source.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        case .decodeURL:
            guard let decoded = source.removingPercentEncoding else { throw DocumentToolError.message("URL 编码不完整，请检查百分号后的十六进制数。") }
            return decoded
        case .sha: return SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
        case .uuid: return UUID().uuidString.lowercased()
        case .unix, .millis:
            guard let raw = Int64(source.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw DocumentToolError.message("请填入整数时间戳。") }
            let time = Double(raw) / (self == .millis ? 1000 : 1)
            guard time >= -62135596800 && time <= 253402300799.999 else { throw DocumentToolError.message("日期超出公元 1 至 9999 年。") }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.string(from: Date(timeIntervalSince1970: time))
        case .diff:
            let before = source.components(separatedBy: "\n")
            let after = other.components(separatedBy: "\n")
            guard before.count + after.count <= 8000 else { throw DocumentToolError.message("每次最多比较合计 8000 行。") }
            let changes = after.difference(from: before)
            return changes.map {
                switch $0 {
                case let .insert(offset, line, _): return "+ 新文第 \(offset + 1) 行  " + line
                case let .remove(offset, line, _): return "− 原文第 \(offset + 1) 行  " + line
                }
            }.joined(separator: "\n").nonemptyOrEqual
        default: break
        }
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        let hadTerminator = normalized.hasSuffix("\n")
        if hadTerminator { lines.removeLast() }
        let processed: [String]
        switch self {
        case .unique:
            var seen = Set<String>()
            processed = lines.filter { seen.insert($0).inserted }
        case .trim:
            processed = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        case .sort:
            processed = lines.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        default: throw DocumentToolError.message("没有可用的文本操作。")
        }
        return processed.joined(separator: "\n") + (hadTerminator && !processed.isEmpty ? "\n" : "")
    }
}

private extension String { var nonemptyOrEqual: String { isEmpty ? "两段文字相同。" : self } }

enum LocalTextGroup: String, CaseIterable {
    case lines = "文本", json = "JSON", url = "URL", base64 = "Base64", time = "时间戳", uuid = "UUID", hash = "SHA-256"
    var operations: [TextOperation] {
        switch self {
        case .lines: return [.unique, .trim, .sort, .diff]
        case .json: return [.json,.compactJSON,.fromYaml,.toYaml]
        case .url: return [.encodeURL,.decodeURL]
        case .base64: return [.encode64,.decode64]
        case .time: return [.timestamp,.unix,.millis]
        case .uuid: return [.uuid]
        case .hash: return [.sha]
        }
    }
}

extension TextOperation {
    var group: LocalTextGroup {
        LocalTextGroup.allCases.first { $0.operations.contains(self) } ?? .lines
    }
    var opposite: TextOperation? {
        switch self {
        case .json: return .compactJSON
        case .compactJSON: return .json
        case .fromYaml: return .toYaml
        case .toYaml: return .fromYaml
        case .encode64: return .decode64
        case .decode64: return .encode64
        case .encodeURL: return .decodeURL
        case .decodeURL: return .encodeURL
        default: return nil
        }
    }
    var shortTitle: String {
        switch self {
        case .json: return "格式化"
        case .toYaml: return "JSON → YAML"
        case .encode64, .encodeURL: return "编码"
        case .decode64, .decodeURL: return "解码"
        default: return rawValue
        }
    }
}

final class TextToolsModel: ObservableObject {
    @Published var source = "" { didSet {
        // External OCR and file handoffs must land in a visible editor.
        if mode == .uuid || mode.group == .time { mode = .unique }
        else { resetText() }
    } }
    @Published var comparison = "" { didSet { resetText() } }
    @Published var mode: TextOperation = .unique { didSet { invalidate() } }
    @Published var timestamp = "" { didSet { convertTime() } }
    @Published var unit = LocalTextTime.Unit.auto { didSet { convertTime() } }
    @Published var uuidCount = 1
    @Published private(set) var timeValue: LocalTextTime?
    @Published private(set) var result: String?
    @Published private(set) var error: String?
    @Published private(set) var working = false
    private(set) var preview = ""
    private(set) var truncated = false
    private var request: UUID?
    private let queue = OperationQueue()
    init() {
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }
    func open(_ operation: TextOperation) {
        mode = operation
        if operation.group == .time {
            unit = operation == .unix ? .seconds : operation == .millis ? .milliseconds : .auto
            if timestamp.isEmpty {
                if operation == .unix { timestamp = String(Int64(Date().timeIntervalSince1970)) }
                else { timestamp = String(Int64(Date().timeIntervalSince1970 * 1000)) }
            }
        } else if operation == .uuid { process() }
    }
    func now(_ date: Date = Date()) {
        unit = .auto
        timestamp = String(Int64((date.timeIntervalSince1970 * 1000).rounded()))
    }
    private func convertTime() {
        guard mode.group == .time else { return }
        timeValue = nil; error = nil
        guard !timestamp.isEmpty else { return }
        do { timeValue = try LocalTextTime(timestamp,unit:unit) }
        catch { self.error = error.localizedDescription }
    }
    private func resetText() {
        guard mode != .uuid && mode.group != .time else { return }
        invalidate()
    }
    private func invalidate() {
        request = nil
        queue.cancelAllOperations()
        if working { working = false }
        if result != nil { result = nil }
        if error != nil { error = nil }
        preview = ""; truncated = false
    }
    func cancel() {
        invalidate()
    }
    func reverse() {
        guard let next = mode.opposite else { return }
        if let result {
            source = result
            mode = next
            process()
        } else { mode = next }
    }
    func process() {
        invalidate()
        if mode.group == .time { convertTime(); return }
        if mode == .uuid {
            preview = (0..<max(1,min(100,uuidCount))).map { _ in UUID().uuidString.lowercased() }.joined(separator:"\n")
            result = preview
            return
        }
        let input = source, other = mode == .diff ? comparison : "", operation = mode
        let ticket = UUID()
        request = ticket
        let transform = { () -> Result<(String,String,Bool),Error> in
            Result {
                let output = try operation.apply(to:input, other:other)
                let long = output.utf8.count > 32_768
                let preview = long ? String(output.prefix(8192)) : output
                return (output,preview,long && preview.utf8.count < output.utf8.count)
            }
        }
        let publish: (Result<(String,String,Bool),Error>) -> Void = { [weak self] value in
            guard let self, self.request == ticket else { return }
            self.request = nil
            self.working = false
            switch value {
            case let .success((whole,visible,shortened)):
                self.preview = visible; self.truncated = shortened; self.result = whole
            case .failure(let error): self.error = error.localizedDescription
            }
        }
        if input.utf8.count > 8192 || operation == .diff || operation == .fromYaml || operation == .sort {
            working = true
            queue.addOperation {
                let output = transform()
                DispatchQueue.main.async { publish(output) }
            }
        } else { publish(transform()) }
    }
}

struct TextToolsPanel: View {
    @ObservedObject var model: TextToolsModel
    let copy: (String) -> Void
    var prepareAI: (AIWritingAction, String) -> Void = { _, _ in }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Picker("文本工具", selection:Binding(get:{ model.mode.group },set:{ model.open($0.operations[0]) })) {
                ForEach(LocalTextGroup.allCases,id:\.self) { group in Text(group.rawValue).tag(group) }
            }.labelsHidden().pickerStyle(.segmented)
            switch model.mode.group {
            case .time: timePanel
            case .uuid: uuidPanel
            default: editorPanel
            }
            if let error = model.error {
                Label(error, systemImage:"exclamationmark.circle").lineLimit(3).help(error)
                    .foregroundStyle(.secondary).font(.callout).textSelection(.enabled)
            }
        }
    }
    private var editorPanel: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                if model.mode.group == .hash {
                    Text("计算 UTF-8 原文的 SHA-256").font(.callout)
                } else {
                    Picker("操作",selection:$model.mode) {
                        ForEach(model.mode.group.operations,id:\.self) { operation in Text(operation.shortTitle).tag(operation) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    if model.mode.group == .url || model.mode.group == .base64 {
                        Text(model.mode.group == .url ? "URL 组件 · 保留 + 的字面含义" : "UTF-8 文本")
                            .foregroundStyle(.secondary).font(.caption)
                    }
                }
                Spacer()
                if model.mode.opposite != nil {
                    Button { model.reverse() } label: {
                        Label(model.result == nil ? "切换方向" : "反向转换", systemImage:"arrow.left.arrow.right")
                    }.help("将结果作为新输入，按反方向转换").disabled(model.working)
                }
            }
            HStack(alignment:.top,spacing:14) {
                VStack(alignment:.leading,spacing:6) {
                    input(model.mode == .diff ? "原文" : "输入",text:$model.source)
                    if model.mode == .diff { input("对比文本",text:$model.comparison) }
                }
                VStack(alignment:.leading,spacing:6) {
                    HStack {
                        Text("结果").font(.system(size:12,weight:.medium))
                        Spacer()
                        if model.truncated { Text("仅预览开头 · 可复制全文").font(.caption).foregroundStyle(.secondary) }
                    }.frame(height:22)
                    output
                }
            }
            HStack(spacing:10) {
                if model.working {
                    ProgressView().controlSize(.small)
                    Button("取消") { model.cancel() }
                } else {
                    Button(model.mode.group == .hash ? "计算" : "处理文本") { model.process() }
                        .buttonStyle(GlidePrimaryStyle()).keyboardShortcut(.return,modifiers:.command)
                        .help("处理当前文本（⌘↩）")
                        .disabled(model.source.isEmpty && model.mode != .diff && model.mode != .sha)
                }
                copyButton
                Spacer()
                Menu("用 AI 处理…") {
                    ForEach(AIWritingAction.allCases,id:\.self) { action in
                        Button(action.rawValue) { prepareAI(action,model.result ?? model.source) }
                    }
                }.fixedSize().disabled((model.result ?? model.source).isEmpty || model.working)
            }
        }
    }
    private func input(_ label: String, text: Binding<String>) -> some View {
        Group {
            HStack {
                Text(label).font(.system(size:12,weight:.medium))
                Spacer()
                let bytes = text.wrappedValue.utf8.count
                Text(bytes > 8192 ? "\(bytes) B" : "\(text.wrappedValue.count) 字符")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }.frame(height:22)
            LocalSourceEditor(text:text, label:label)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .padding(7).background(GlideStyle.field,in:RoundedRectangle(cornerRadius:6))
                .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(.primary.opacity(0.12)))
        }
    }
    private var copyButton: some View {
        Button("复制结果") { if let result = model.result { copy(result) } }
            .disabled(model.result?.isEmpty != false)
            .keyboardShortcut("c",modifiers:[.shift,.command]).help("复制完整结果（⇧⌘C）")
    }
    private var output: some View {
        ScrollView {
            Text(verbatim:model.preview).font(.system(size:13,design:.monospaced))
                .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(10)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(GlideStyle.sidebar,in:RoundedRectangle(cornerRadius:6))
    }
    private var uuidPanel: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Picker("数量",selection:$model.uuidCount) {
                    ForEach([1,5,10,50,100],id:\.self) { n in Text("\(n)").tag(n) }
                }.pickerStyle(.segmented).fixedSize().onChange(of:model.uuidCount) { _,_ in model.process() }
                Spacer()
                Button("重新生成") { model.process() }.buttonStyle(GlidePrimaryStyle())
                copyButton
            }
            output
        }
    }
    private var timePanel: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("输入").font(.system(size:13,weight:.medium))
                Picker("输入类型",selection:$model.unit) {
                    ForEach(LocalTextTime.Unit.allCases,id:\.self) { unit in Text(unit.rawValue).tag(unit) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button("当前时间") { model.now() }
            }
            TextField("时间戳或日期，如 2026-01-01 09:30:00",text:$model.timestamp)
                .textFieldStyle(.plain).font(.system(size:14,design:.monospaced))
                .padding(10).background(GlideStyle.field,in:RoundedRectangle(cornerRadius:6))
                .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(.primary.opacity(0.12)))
            if let time = model.timeValue {
                if model.unit == .auto {
                    Text("按" + ([.milliseconds,.seconds].contains(time.interpreted) ? time.interpreted.rawValue + "解析，可手动切换单位。" : "日期解析，优先采用输入中的时区。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                VStack(spacing:0) {
                    timeRow("本地时间",time.local).disabled(!time.localAvailable)
                    timeRow("UTC",time.utc)
                    timeRow("Unix 秒",time.seconds)
                    timeRow("Unix 毫秒",String(time.milliseconds))
                }
            }
        }
    }
    private func timeRow(_ label: String,_ value: String) -> some View {
        VStack(spacing:0) {
            HStack {
                Text(label).font(.callout).foregroundStyle(.secondary).frame(width:86,alignment:.leading)
                Text(verbatim:value).font(.system(size:13,design:.monospaced)).textSelection(.enabled)
                Spacer()
                Button { copy(value) } label: {
                    Label("复制",systemImage:"doc.on.doc").padding(6)
                }.buttonStyle(GlideRowStyle()).accessibilityLabel("复制" + label)
            }.frame(height:44)
            Divider()
        }
    }
}

/// Plain text input for code and API payloads. Never substitute curly quotes,
/// turn two hyphens into an em dash or replace an active IME composition.
struct LocalSourceEditor: NSViewRepresentable {
    @Binding var text: String
    let label: String
    var writing = false
    var readOnly = false
    var focusRequest: UUID?
    func makeCoordinator() -> Coordinator { Coordinator($text) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        scroll.drawsBackground = false
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.font = writing ? .systemFont(ofSize:14) : .monospacedSystemFont(ofSize:13,weight:.regular)
        view.textColor = .labelColor
        view.insertionPointColor = GlideStyle.controlAccent
        view.selectedTextAttributes = [.backgroundColor:GlideStyle.controlAccent.withAlphaComponent(0.17),.foregroundColor:NSColor.labelColor]
        view.delegate = context.coordinator
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.binding = $text
        guard let view = scroll.documentView as? NSTextView else { return }
        view.setAccessibilityLabel(label)
        view.isEditable = !readOnly
        if let focusRequest, context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { [weak view] in
                guard let view, view.isEditable, let window = view.window, window.attachedSheet == nil else { return }
                if let active = window.firstResponder as? NSTextView, active !== view, active.isEditable { return }
                window.makeFirstResponder(view)
            }
        }
        guard !view.hasMarkedText(), !context.coordinator.mirrored.utf8.elementsEqual(text.utf8) else { return }
        context.coordinator.mirrored = text
        view.string = text
        if writing { view.setSelectedRange(NSRange(location:view.string.utf16.count,length:0)) }
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var focusRequest: UUID?
        var binding: Binding<String>
        var mirrored = ""
        init(_ binding: Binding<String>) { self.binding = binding }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, !view.hasMarkedText() else { return }
            mirrored = view.string
            binding.wrappedValue = mirrored
        }
    }
}
