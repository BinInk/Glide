import AppKit
import PDFKit
import SwiftUI
import Darwin
import UniformTypeIdentifiers

enum PDFTask: String, CaseIterable {
    case merge = "合并与排序", split = "按页拆分", compress = "压缩图片", extract = "提取内嵌图片"
}

struct PDFPageEntry: Identifiable {
    let id = UUID()
    let url: URL
    let page: Int
    let version: PDFSourceVersion
    var label: String { url.lastPathComponent + " · 第 " + String(page + 1) + " 页" }
}

struct PDFSourceVersion: Equatable {
    let device: UInt64
    let inode: UInt64
    let size: Int
    let modified: Date
    init(_ url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let device = attributes[.systemNumber] as? NSNumber, let inode = attributes[.systemFileNumber] as? NSNumber,
              let size = attributes[.size] as? NSNumber, let date = attributes[.modificationDate] as? Date else { throw PDFWork.error("无法核对 PDF 文件身份。") }
        self.device = device.uint64Value; self.inode = inode.uint64Value; self.size = size.intValue; self.modified = date
    }
}

enum PDFWork {
    static func error(_ message: String) -> Error { DocumentToolError.message(message) }
    static func load(_ url: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0, !doc.isLocked else { throw error("无法读取或需要密码：" + url.lastPathComponent) }
        guard !doc.isEncrypted, doc.allowsCopying, doc.allowsDocumentAssembly else { throw error("此 PDF 受到保护，无法重新组装或提取内容。") }
        return doc
    }
    static func entries(for url: URL) throws -> [PDFPageEntry] {
        let version = try PDFSourceVersion(url)
        let doc = try load(url)
        return (0..<doc.pageCount).map { PDFPageEntry(url: url, page: $0, version: version) }
    }

    private static func extract(from page: PDFPage, into folder: URL, prefix: String,
                                cancellation: BatchCancellation) throws -> Int {
        guard let pageRef = page.pageRef else { return 0 }
        var current = pageRef.dictionary
        var resources: CGPDFDictionaryRef?
        for _ in 0..<40 {
            guard let node = current else { break }
            if CGPDFDictionaryGetDictionary(node, "Resources", &resources) { break }
            var parent: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(node, "Parent", &parent) else { break }
            current = parent
        }
        var seen = Set<CGPDFDictionaryRef>()
        var count = 0
        func walk(_ resources: CGPDFDictionaryRef?, depth: Int = 0) throws {
            guard let resources, seen.insert(resources).inserted else { return }
            guard depth <= 64 else { throw error("PDF 图片资源嵌套过深，无法完整提取。") }
            var objects: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return }
            var failure: Error?
            CGPDFDictionaryApplyBlock(objects, { _, object, _ in
                do {
                    try cancellation.check()
                    var stream: CGPDFStreamRef?
                    guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                          let dictionary = CGPDFStreamGetDictionary(stream) else { return true }
                    var subtype: UnsafePointer<CChar>?
                    guard CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return true }
                    if String(cString: subtype) == "Form" {
                        var children: CGPDFDictionaryRef?
                        if CGPDFDictionaryGetDictionary(dictionary, "Resources", &children) { try walk(children, depth: depth + 1) }
                    } else if String(cString: subtype) == "Image" {
                        var encoding: UnsafePointer<CChar>?
                        var filters: CGPDFArrayRef?
                        if !CGPDFDictionaryGetName(dictionary, "Filter", &encoding),
                           CGPDFDictionaryGetArray(dictionary, "Filter", &filters), let filters, CGPDFArrayGetCount(filters) > 0 {
                            CGPDFArrayGetName(filters, CGPDFArrayGetCount(filters) - 1, &encoding)
                        }
                        guard let encoding, ["DCTDecode", "DCT", "JPXDecode"].contains(String(cString: encoding)) else { return true }
                        var format = CGPDFDataFormat.raw
                        if let bytes = CGPDFStreamCopyData(stream, &format), format == .jpegEncoded || format == .JPEG2000 {
                            count += 1
                            let name = prefix + "-图片-" + String(count) + (format == .jpegEncoded ? ".jpg" : ".jp2")
                            try (bytes as Data).write(to: folder.appendingPathComponent(name), options: .withoutOverwriting)
                        }
                    }
                    return true
                } catch { failure = error; return false }
            }, nil)
            if let failure { throw failure }
        }
        try walk(resources)
        return count
    }

    static func export(_ pages: [PDFPageEntry], task: PDFTask, directory: URL, cancellation: BatchCancellation) throws -> URL {
        guard let first = pages.first else { throw error("请先添加 PDF 页面。") }
        let fm = FileManager.default
        let folders = task == .split || task == .extract
        let stage = directory.appendingPathComponent(".mackit-" + UUID().uuidString + (folders ? "" : ".pdf"))
        defer { try? fm.removeItem(at: stage) }
        if folders { try fm.createDirectory(at: stage, withIntermediateDirectories: false) }
        var docs: [URL: PDFDocument] = [:]
        var versions: [URL: PDFSourceVersion] = [:]
        let merged = PDFDocument()
        struct Link {
            let annotation: PDFAnnotation
            let source: URL
            let page: Int
            let point: CGPoint
            let zoom: CGFloat
        }
        var internalLinks: [Link] = []
        var copiedPages: [URL: [Int: PDFPage]] = [:]
        var count = 0
        for (i, entry) in pages.enumerated() {
            try cancellation.check()
            if docs[entry.url] == nil {
                guard try PDFSourceVersion(entry.url) == entry.version else { throw error("源 PDF 已修改，请重新添加：" + entry.url.lastPathComponent) }
                docs[entry.url] = try load(entry.url)
                versions[entry.url] = entry.version
            } else if versions[entry.url] != entry.version { throw error("同一 PDF 的页面来自不同版本，请清空后重新添加。") }
            guard let page = docs[entry.url]?.page(at: entry.page), let copy = page.copy() as? PDFPage else { throw error("无法读取页面：" + entry.label) }
            for (original, duplicate) in zip(page.annotations, copy.annotations) {
                guard let target = (original.action as? PDFActionGoTo)?.destination ?? original.destination,
                      let targetPage = target.page, let sourceDocument = docs[entry.url] else { continue }
                let targetPageIndex = sourceDocument.index(for: targetPage)
                let samePage = targetPageIndex == entry.page
                if samePage {
                    let linked = PDFDestination(page: copy, at: target.point)
                    linked.zoom = target.zoom
                    duplicate.action = PDFActionGoTo(destination: linked)
                } else if task == .split {
                    copy.removeAnnotation(duplicate)
                } else if task == .merge || task == .compress {
                    internalLinks.append(Link(annotation: duplicate, source: entry.url, page: targetPageIndex, point: target.point, zoom: target.zoom))
                }
            }
            switch task {
            case .merge, .compress:
                merged.insert(copy, at: merged.pageCount)
                if copiedPages[entry.url]?[entry.page] == nil { copiedPages[entry.url, default: [:]][entry.page] = copy }
            case .split:
                let doc = PDFDocument()
                doc.insert(copy, at: 0)
                let file = stage.appendingPathComponent(String(format: "%04d", i + 1) + "-" + entry.url.deletingPathExtension().lastPathComponent + ".pdf")
                guard doc.write(to: file) else { throw error("拆分页写入失败。") }
            case .extract: count += try extract(from: page, into: stage, prefix: String(format: "%04d", i + 1), cancellation: cancellation)
            }
        }
        if task == .extract && count == 0 { throw error("选中的页面中没有独立编码的 JPEG 或 JPEG 2000 图片。") }
        if !folders {
            for link in internalLinks {
                if let page = copiedPages[link.source]?[link.page] {
                    let destination = PDFDestination(page: page, at: link.point)
                    destination.zoom = link.zoom
                    link.annotation.action = PDFActionGoTo(destination: destination)
                } else { link.annotation.page?.removeAnnotation(link.annotation) }
            }
            let options: [PDFDocumentWriteOption: Any] = task == .compress ? [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true] : [:]
            guard merged.write(to: stage, withOptions: options) else { throw error("无法写入 PDF。") }
        }
        try cancellation.check()
        let stem = first.url.deletingPathExtension().lastPathComponent + "-" + task.rawValue
        for number in 1...Int.max {
            let name = stem + (number == 1 ? "" : " (\(number))") + (folders ? "" : ".pdf")
            let result = directory.appendingPathComponent(name)
            if renamex_np(stage.path, result.path, UInt32(RENAME_EXCL)) == 0 { return result }
            let code = errno
            if code == EEXIST { continue }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
        throw error("无法选择输出名称。")
    }
}

final class PDFToolsModel: ObservableObject {
    @Published var pages: [PDFPageEntry] = []
    @Published var selection: UUID?
    @Published var mode: PDFTask = .merge
    @Published private(set) var working = false
    @Published var message = ""
    @Published var output: URL?
    private var cancellation: BatchCancellation?
    func add(_ urls: [URL]) {
        guard !working else { return }
        let token = BatchCancellation()
        cancellation = token
        working = true
        BatchScheduler.shared.submit("读取 PDF 页面") {
            var rows: [PDFPageEntry] = []
            var errors: [String] = []
            for url in urls {
                do { try token.check() } catch { errors.append("已取消读取其余文件。"); break }
                do { rows += try PDFWork.entries(for: url) } catch { errors.append(error.localizedDescription) }
            }
            let added = rows; let issues = errors
            DispatchQueue.main.async {
                self.cancellation = nil
                self.pages += added
                self.selection = self.selection ?? added.first?.id
                self.message = issues.joined(separator: "\n")
                self.working = false
            }
        }
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func move(_ direction: Int) {
        guard !working, let at = pages.firstIndex(where: { $0.id == selection }), pages.indices.contains(at + direction) else { return }
        pages.swapAt(at, at + direction)
    }
    func remove() {
        guard !working, let at = pages.firstIndex(where: { $0.id == selection }) else { return }
        pages.remove(at: at)
        selection = pages.isEmpty ? nil : pages[min(at, pages.count - 1)].id
    }
    var canCancel: Bool { cancellation != nil }
    func cancel() { cancellation?.cancel() }
    func export() {
        guard !pages.isEmpty, !working else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true; picker.canChooseFiles = false; picker.canCreateDirectories = true
        picker.prompt = "导出到此处"
        if picker.runModal() == .OK, let directory = picker.url { export(to: directory) }
    }
    func export(to directory: URL) {
        guard !pages.isEmpty, !working else { return }
        let entries = pages; let task = mode; let token = BatchCancellation()
        cancellation = token; working = true; message = ""; output = nil
        BatchScheduler.shared.submit("PDF " + task.rawValue) {
            let result = Result { try PDFWork.export(entries, task: task, directory: directory, cancellation: token) }
            DispatchQueue.main.async {
                self.working = false; self.cancellation = nil
                switch result {
                case .success(let url):
                    self.output = url
                    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
                    self.message = "已导出 " + url.lastPathComponent + (url.pathExtension == "pdf" ? " · " + size : "")
                case .failure(let error): self.message = error.localizedDescription
                }
            }
        }
    }
}

struct PDFToolsPanel: View {
    @ObservedObject var model: PDFToolsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("添加 PDF…") { model.choose() }
                if !model.pages.isEmpty {
                    Text("\(model.pages.count) 页").foregroundStyle(.secondary)
                    Spacer()
                    Button("上移") { model.move(-1) }; Button("下移") { model.move(1) }
                    Button("移除页") { model.remove() }
                    Button("清空") { model.pages = []; model.selection = nil; model.output = nil; model.message = "" }
                }
            }.disabled(model.working)
            List(model.pages, selection: $model.selection) { entry in Text(entry.label).lineLimit(1).tag(entry.id) }
                .overlay {
                    if model.pages.isEmpty { Text("选择或拖入 PDF，按列表顺序导出页面。").foregroundStyle(.secondary) }
                }.frame(minHeight: 90)
            Picker("操作", selection: $model.mode) { ForEach(PDFTask.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().disabled(model.working)
            if model.mode == .split { Text("每页生成一个文件，外部链接与页内跳转会保留。").font(.callout).foregroundStyle(.secondary) }
            if model.mode == .extract { Text("提取 PDF 资源中独立编码的 JPEG 与 JPEG 2000 原图。").font(.callout).foregroundStyle(.secondary) }
            if model.mode == .compress { Text("优化页面内的图片以适合屏幕阅读。含矢量文字的文档可能不会变小。").font(.callout).foregroundStyle(.secondary) }
            if !model.message.isEmpty { Text(model.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                if let output = model.output { Button("显示成品") { NSWorkspace.shared.activateFileViewerSelecting([output]) } }
                Spacer()
                if model.working { ProgressView().controlSize(.small); if model.canCancel { Button("取消导出") { model.cancel() } } }
                Button("选择目录并导出…") { model.export() }.buttonStyle(GlidePrimaryStyle()).disabled(model.pages.isEmpty || model.working)
            }
        }.dropDestination(for: URL.self) { urls, _ in
            guard !model.working, !urls.isEmpty else { return false }
            model.add(urls); return true
        }
    }
}
