import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import Darwin

enum ImageOutput: String, CaseIterable {
    case png = "PNG"
    case jpeg = "JPEG"
    case tiff = "TIFF"
    case heic = "HEIC"
    case webp = "WebP"
    static let encoders: Set<String> = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
    static let decoders: Set<String> = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
    var writable: Bool { Self.encoders.contains(type.identifier) }

    var type: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .tiff: return .tiff
        case .heic: return .heic
        case .webp: return .webP
        }
    }
    var fileExtension: String { self == .jpeg ? "jpg" : rawValue.lowercased() }
}

enum DocumentToolError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let message): return message
        }
    }
}

enum ImageTranscoder {
    static func decode(_ input: URL, maxEdge: Int?) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw DocumentToolError.message("无法读取此图片，请检查文件格式。")
        }
        guard CGImageSourceGetCount(source) == 1 else {
            throw DocumentToolError.message("这张图片含有多帧或多页，请选择静态图片。")
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            throw DocumentToolError.message("无法读取图片尺寸。")
        }
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let decoded: CGImage?
        if let maxEdge, maxEdge < 1 { throw DocumentToolError.message("最长边须大于 0。") }
        if orientation == 1 && (maxEdge ?? Int.max) >= max(width, height) {
            decoded = CGImageSourceCreateImageAtIndex(source, 0, nil)
        } else {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(maxEdge ?? Int.max, max(width, height))
            ]
            decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        guard let image = decoded else { throw DocumentToolError.message("无法解码图片。") }
        return image
    }

    static func convert(_ input: URL, into directory: URL, format: ImageOutput, quality: Double,
                        byteLimit: Int? = nil, maxEdge: Int? = nil, edits: ImageEdits = ImageEdits(), cancellation: BatchCancellation? = nil) throws -> URL {
        try cancellation?.check()
        guard format.writable else { throw DocumentToolError.message("本机 ImageIO 无法编码 " + format.rawValue + "。") }
        let temporary = directory.appendingPathComponent(".mackit-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        if let byteLimit {
            guard format == .jpeg else { throw DocumentToolError.message("目标体积压缩需要 JPEG 格式。") }
            let sample = try TargetJPEG.measure(input, byteLimit: byteLimit, maxEdge: maxEdge, quality: quality, edits: edits, cancellation: cancellation)
            try sample.data.write(to: temporary, options: .withoutOverwriting)
        } else {
            let image = try edits.apply(to: decode(input, maxEdge: maxEdge))
            let output = format == .jpeg ? try TargetJPEG.canvas(image, width: image.width, height: image.height) : image
            let options: [CFString: Any] = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: min(1, max(0, quality))] : [:]
            guard let writer = CGImageDestinationCreateWithURL(temporary as CFURL, format.type.identifier as CFString, 1, nil) else {
                throw DocumentToolError.message("无法写入所选目录。")
            }
            CGImageDestinationAddImage(writer, output, options as CFDictionary)
            guard CGImageDestinationFinalize(writer) else { throw DocumentToolError.message("编码失败，请检查磁盘空间。") }
        }

        try cancellation?.check()
        let stem = input.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let name = number == 1 ? stem : "\(stem) (\(number))"
            let url = directory.appendingPathComponent(name).appendingPathExtension(format.fileExtension)
            if renamex_np(temporary.path, url.path, UInt32(RENAME_EXCL)) == 0 { return url }
            let error = errno
            if error == EEXIST { number += 1; continue }
            if error == ENOTSUP || error == EINVAL {
                do {
                    try Data(contentsOf: temporary, options: .mappedIfSafe).write(to: url, options: .withoutOverwriting)
                    return url
                } catch let copyError as NSError where copyError.domain == NSCocoaErrorDomain && copyError.code == NSFileWriteFileExistsError {
                    number += 1
                    continue
                }
            }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(error))
        }
    }
}

struct ImageTaskItem: Identifiable {
    let source: URL
    var id: URL { source }
    var output: URL?
    var failure: String?
    var sizeChange: String?
}

final class ImageToolsModel: ObservableObject {
    @Published var pdfSelected = false
    let pdf = PDFToolsModel()
    @Published var showEdits = false
    @Published var formatMatrix = false
    @Published var edits = ImageEdits()
    private var cancellation: BatchCancellation?
    @Published var items: [ImageTaskItem] = []
    @Published var format: ImageOutput = .png
    @Published var quality = 0.86
    @Published var limitBytes = false
    @Published var targetKilobytes = "500"
    @Published var maxEdgeText = ""
    @Published var preview: CompressionSample?
    @Published private(set) var previewing = false
    struct Settings: Equatable {
        let format: ImageOutput
        let quality: Double
        let byteLimit: Int?
        let maxEdge: Int?
        let edits: ImageEdits
    }
    private func settings() throws -> Settings {
        var byteLimit: Int?
        if limitBytes && format == .jpeg {
            guard let value = Int(targetKilobytes.trimmingCharacters(in: .whitespacesAndNewlines)), (1...1_000_000).contains(value)
            else { throw DocumentToolError.message("体积上限请输入 1 到 1,000,000 kB 之间的整数。") }
            byteLimit = value * 1000
        }
        let edgeText = maxEdgeText.trimmingCharacters(in: .whitespacesAndNewlines)
        var maxEdge: Int?
        if !edgeText.isEmpty {
            guard let edge = Int(edgeText), (1...100_000).contains(edge)
            else { throw DocumentToolError.message("最长边请输入 1 到 100,000 之间的整数，留空保留原尺寸。") }
            maxEdge = edge
        }
        return Settings(format: format, quality: quality, byteLimit: byteLimit, maxEdge: maxEdge, edits: edits)
    }
    func previewCompression() {
        guard !working, !previewing, let source = items.first?.source else { return }
        do {
            let settings = try settings()

            previewing = true
            message = ""
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { () -> CompressionSample in
                    if let limit = settings.byteLimit {
                        return try TargetJPEG.measure(source, byteLimit: limit, maxEdge: settings.maxEdge, quality: settings.quality, edits: settings.edits)
                    }
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacKit-preview-" + UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                    defer { try? FileManager.default.removeItem(at: folder) }
                    let output = try ImageTranscoder.convert(source, into: folder, format: settings.format, quality: settings.quality,
                                                             maxEdge: settings.maxEdge, edits: settings.edits)
                    let data = try Data(contentsOf: output)
                    guard let encoded = CGImageSourceCreateWithData(data as CFData, nil),
                          let props = CGImageSourceCopyPropertiesAtIndex(encoded, 0, nil) as? [CFString: Any],
                          let width = props[kCGImagePropertyPixelWidth] as? Int,
                          let height = props[kCGImagePropertyPixelHeight] as? Int else { throw DocumentToolError.message("无法读取预览尺寸。") }
                    return CompressionSample(data: data, width: width, height: height,
                                             sourceBytes: try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, quality: settings.quality)
                }
                DispatchQueue.main.async {
                    self.previewing = false
                    guard (try? self.settings()) == settings, self.items.first?.source == source else { return }
                    switch result {
                    case .success(let sample): self.preview = sample
                    case .failure(let error): self.message = error.localizedDescription
                    }
                }
            }
        } catch { message = error.localizedDescription }
    }
    @Published private(set) var working = false
    @Published private(set) var completed = 0
    @Published private(set) var message = ""
    private var lastExport: (directory: URL, settings: Settings)?
    var canRetry: Bool {
        guard let lastExport, lastExport.settings == (try? settings()) else { return false }
        return !working && items.contains { $0.failure != nil }
    }

    func add(_ urls: [URL]) {
        guard !working else { return }
        pdfSelected = false
        var known = Set(items.map(\.source))
        let previousCount = items.count
        for url in urls where url.isFileURL {
            let canonical = url.standardizedFileURL
            if known.insert(canonical).inserted { items.append(ImageTaskItem(source: canonical)) }
        }
        if items.count != previousCount { lastExport = nil; message = "" }
    }
    func selectImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = "添加图片"
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func clear() {
        guard !working else { return }
        items = []
        lastExport = nil
        message = ""
    }
    func export() {
        guard !items.isEmpty, !working else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "导出到此处"
        panel.directoryURL = items.first?.source.deletingLastPathComponent()
        if panel.runModal() == .OK, let directory = panel.url { export(into: directory) }
    }
    func export(into directory: URL) {
        guard !working, !items.isEmpty else { return }
        do { lastExport = (directory, try settings()) }
        catch { message = error.localizedDescription; return }
        items = items.map { ImageTaskItem(source: $0.source) }
        convert(indices: Array(items.indices), into: directory)
    }
    func retryFailures() {
        guard canRetry, let lastExport else { return }
        let indices = items.indices.filter { items[$0].failure != nil }
        for index in indices { items[index].failure = nil }
        convert(indices: indices, into: lastExport.directory)
    }
    func cancelExport() { cancellation?.cancel() }
    private func convert(indices: [Int], into directory: URL) {
        working = true
        let cancellation = BatchCancellation()
        self.cancellation = cancellation
        completed = items.count - indices.count
        message = ""
        let sources = items.map(\.source)
        guard let settings = lastExport?.settings else { working = false; return }
        BatchScheduler.shared.submit("图片转换") {
            for index in indices {
                let source = sources[index]
                let result = autoreleasepool {
                    Result { () -> (URL, String) in
                        let output = try ImageTranscoder.convert(source, into: directory, format: settings.format,
                                                                 quality: settings.quality, byteLimit: settings.byteLimit, maxEdge: settings.maxEdge, edits: settings.edits, cancellation: cancellation)
                        let sourceSize = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize
                        let outputSize = try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize
                        let sizes = [sourceSize, outputSize].compactMap { $0 }.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
                        return (output, sizes.joined(separator: " → "))
                    }
                }
                DispatchQueue.main.async {
                    switch result {
                    case .success(let result): self.items[index].output = result.0; self.items[index].sizeChange = result.1
                    case .failure(let error): self.items[index].failure = error.localizedDescription
                    }
                    self.completed += 1
                    if self.completed == sources.count {
                        self.working = false
                        self.cancellation = nil
                        let errors = self.items.filter { $0.failure != nil }.count
                        self.message = errors == 0 ? "已导出 \(sources.count) 张图片" : "已导出 \(sources.count - errors) 张，\(errors) 张失败"
                    }
                }
            }
        }
    }
}

struct ImageToolsPanel: View {
    @ObservedObject var model: ImageToolsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("工具", selection: $model.pdfSelected) { Text("图片").tag(false); Text("PDF").tag(true) }
                .pickerStyle(.segmented).labelsHidden().frame(width: 160)
            if model.pdfSelected { PDFToolsPanel(model: model.pdf) }
            else { ScrollView { imagePanel.padding(.trailing, 4) } }
        }
    }
    private var imagePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.items.isEmpty {
                Button { model.selectImages() } label: {
                    VStack(spacing: 9) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 30, weight: .light)).foregroundStyle(.tint)
                        Text("选择或拖入图片").font(.headline)
                        Text("可一次添加多张静态图片").font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, minHeight: 138)
                        .background(.tint.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.tint.opacity(0.36), style: StrokeStyle(lineWidth: 1, dash: [5, 5])))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                HStack {
                    Text("待转换图片 · \(model.items.count)").font(.headline)
                    Spacer()
                    Button("添加图片") { model.selectImages() }
                    Button("清空") { model.clear() }
                }.disabled(model.working)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(model.items) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.output == nil ? "photo" : "checkmark.circle.fill")
                                    .foregroundStyle(item.output == nil ? Color.secondary : Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.source.lastPathComponent).lineLimit(1)
                                    if let output = item.output { Text(output.lastPathComponent + "  ·  " + (item.sizeChange ?? "")).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(output.path) }
                                    if let error = item.failure { Text(error).foregroundStyle(.red).font(.caption) }
                                }
                                Spacer()
                                if let result = item.output {
                                    Button { NSWorkspace.shared.activateFileViewerSelecting([result]) } label: {
                                        Image(systemName: "folder")
                                    }.buttonStyle(.borderless).help("在 Finder 中显示导出的图片").accessibilityLabel("显示导出文件")
                                }
                            }
                        }
                    }.padding(10)
                }.frame(minHeight: 64, idealHeight: 125, maxHeight: 165)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
            }
            HStack {
                Text("目标格式").font(.headline)
                Spacer()
                Picker("目标格式", selection: $model.format) {
                    ForEach(ImageOutput.allCases, id: \.self) { Text($0.rawValue).tag($0).disabled(!$0.writable) }
                }.labelsHidden().frame(maxWidth: 120)
                Button("格式支持") { model.formatMatrix.toggle() }
            }.disabled(model.working)
            if model.formatMatrix {
                ForEach(ImageOutput.allCases, id: \.self) { fmt in
                    LabeledContent(fmt.rawValue, value: (ImageOutput.decoders.contains(fmt.type.identifier) ? "可读取" : "无法读取") + "  ·  " + (fmt.writable ? "可编码" : "本机未提供编码器"))
                }.font(.caption)
                Text("仅处理单帧静图。多帧和多页输入会在列表中说明。").font(.caption).foregroundStyle(.secondary)
            }
            if model.format == .jpeg {
                HStack {
                    Text("JPEG 质量")
                    Slider(value: $model.quality, in: 0.1...1).accessibilityLabel("JPEG 质量").disabled(model.working)
                    Text(model.quality, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 40)
                }
            }
            HStack {
                Text("最长边").font(.callout)
                TextField("原尺寸", text: $model.maxEdgeText).textFieldStyle(.roundedBorder).frame(width: 76)
                Text("px").foregroundStyle(.secondary)
                if model.format == .jpeg {
                    Toggle("限制体积", isOn: $model.limitBytes)
                    if model.limitBytes {
                        TextField("500", text: $model.targetKilobytes).textFieldStyle(.roundedBorder).frame(width: 70)
                        Text("kB").foregroundStyle(.secondary)

                    }
                }
            }.disabled(model.working)
            DisclosureGroup("裁剪、旋转与文字水印", isExpanded: $model.showEdits) {
                HStack {
                    Picker("顺时针", selection: $model.edits.turns) {
                        ForEach(0..<4, id: \.self) { Text("\($0 * 90)°").tag($0) }
                    }
                    Picker("居中裁剪", selection: $model.edits.crop) {
                        ForEach(CropRatio.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
                TextField("右下角文字水印（可选）", text: $model.edits.watermark).textFieldStyle(.roundedBorder)
                Text("导出时重新编码像素，移除原始 GPS 定位标签。").foregroundStyle(.secondary).font(.caption)
            }.disabled(model.working)
            Text(model.format == .jpeg && model.limitBytes ? "先调整质量，必要时按比例缩小。透明区域填充白色；每张成品单独核对体积。" : model.format == .jpeg ? "透明区域将填充白色。同名结果自动编号。" : "保留透明区域。同名结果自动编号。")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                if model.working {
                    ProgressView().controlSize(.small)
                    Text("\(model.completed) / \(model.items.count)").monospacedDigit()
                    Button("取消剩余") { model.cancelExport() }
                } else if !model.message.isEmpty { Text(model.message).font(.callout) }
                Spacer()
                if !model.items.isEmpty && !model.working { Button(model.previewing ? "生成中…" : "预览首张") { model.previewCompression() }.disabled(model.previewing) }
                if model.canRetry { Button("重试失败项") { model.retryFailures() } }
                Button("选择目录并导出…") { model.export() }
                    .buttonStyle(GlidePrimaryStyle()).disabled(model.items.isEmpty || model.working)
            }
        }
        .sheet(isPresented: Binding(get: { model.preview != nil }, set: { if !$0 { model.preview = nil } })) {
            if let sample = model.preview, let image = NSImage(data: sample.data) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("导出预览").font(.title3.bold())
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 480, height: 290)
                    HStack {
                        Text(sample.dimensions + " px  ·  " + String(sample.sourceBytes) + " → " + String(sample.data.count) + " 字节")
                            .font(.callout).monospacedDigit()
                        Spacer()
                        Button("完成") { model.preview = nil }.keyboardShortcut(.cancelAction)
                    }
                }.padding(20)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.working, urls.contains(where: \.isFileURL) else { return false }
            model.add(urls)
            return true
        }
    }
}
