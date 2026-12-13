import AppKit
import Foundation
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

struct MarkdownHeading: Identifiable {
    let id: Int
    let level: Int
    let name: String
    let anchor: String
    static func slug(_ name: String) -> String {
        let keep = CharacterSet.alphanumerics.union(.whitespaces).union(CharacterSet(charactersIn:"-_"))
        let lower = name.lowercased().unicodeScalars.filter(keep.contains)
        return String(String.UnicodeScalarView(lower)).split(whereSeparator: { $0.isWhitespace }).joined(separator:"-")
    }
}

struct MarkdownCodeBlock: Identifiable {
    let id: Int
    let language: String?
    let source: String
}

struct MarkdownDocument {
    let id = UUID()
    let url: URL
    let source: String
    let preview: NSAttributedString
    let headings: [MarkdownHeading]
    let codeBlocks: [MarkdownCodeBlock]
    let missingImages: [String]

    static func read(_ url: URL) throws -> MarkdownDocument {
        guard url.isFileURL else { throw DocumentToolError.message("请选择本地文件。") }
        let data = try Data(contentsOf: url)
        let contents: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            contents = String(data: data, encoding: .utf16)
        } else {
            let bytes = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data[...]
            contents = String(data: bytes, encoding: .utf8)
        }
        guard let source = contents else { throw DocumentToolError.message("无法读取文本编码，请使用 UTF-8 或带 BOM 的 UTF-16 文件。") }
        return try parse(source,url:url)
    }

    static func parse(_ source: String, url: URL) throws -> MarkdownDocument {
        let parsed = try AttributedString(markdown: source, options: .init(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible))
        let result = NSMutableAttributedString(string: "")
        var headings = [MarkdownHeading]()
        var codes = [MarkdownCodeBlock]()
        var missing = [String]()
        var slugs: [String:Int] = [:]
        var lastBlock: Int?
        var lastTableRow: Int?
        var headingOffset: Int?
        var headingLevel = 0
        var lastListItem: Int?
        var images: [URL: NSImage] = [:]

        func finishHeading() {
            if let offset = headingOffset, result.length > offset {
                let name = (result.string as NSString).substring(from: offset).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    let slug = MarkdownHeading.slug(name)
                    let count = slugs[slug, default:0]
                    slugs[slug] = count + 1
                    headings.append(MarkdownHeading(id:offset,level:headingLevel,name:name,anchor:count == 0 ? slug : slug + "-" + String(count)))
                }
            }
            headingOffset = nil
        }

        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            let block = components.first?.identity ?? -1
            var title = 0
            var codeBlock = false
            var language: String?
            var listLevel = 0
            var item: (ordinal: Int, id: Int)?
            var ordered = false
            var quote = false
            var tableHeader = false
            var tableRow: Int?
            var isRule = false
            for component in components {
                switch component.kind {
                case .header(let level): title = level
                case .codeBlock(let lang): codeBlock = true; language = lang
                case .unorderedList, .orderedList:
                    if listLevel == 0, case .orderedList = component.kind { ordered = true }
                    listLevel += 1
                case .listItem(let ordinal):
                    if item == nil { item = (ordinal, component.identity) }
                case .blockQuote: quote = true
                case .tableHeaderRow: tableHeader = true; tableRow = component.identity
                case .tableRow: tableRow = component.identity
                case .thematicBreak: isRule = true
                default: break
                }
            }

            let inline = run.inlinePresentationIntent ?? []
            let isCode = codeBlock || inline.contains(.code)
            let fontSize: CGFloat = title > 0 ? [28, 22, 18, 16, 15, 15][min(title, 6) - 1] : (isCode ? 13 : 15)
            let weight: NSFont.Weight = title > 0 || tableHeader || inline.contains(.stronglyEmphasized) ? .semibold : .regular
            var font = isCode ? NSFont.monospacedSystemFont(ofSize: fontSize, weight: weight) : NSFont.systemFont(ofSize: fontSize, weight: weight)
            if inline.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = codeBlock ? 2 : 4
            paragraph.paragraphSpacing = listLevel > 0 || tableRow != nil ? 4 : 10
            paragraph.paragraphSpacingBefore = title > 0 && result.length > 0 ? 6 : 0
            paragraph.lineBreakMode = .byWordWrapping
            let baseIndent: CGFloat = (quote ? 12 : 0) + CGFloat(max(0, listLevel - 1)) * 18
            paragraph.firstLineHeadIndent = baseIndent
            paragraph.headIndent = baseIndent + (item != nil ? 22 : 0)
            if item != nil {
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
            }
            if tableRow != nil { paragraph.defaultTabInterval = 115; paragraph.tabStops = [] }

            var attrs: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: quote || isRule ? NSColor.secondaryLabelColor : NSColor.labelColor,
                .paragraphStyle: paragraph
            ]
            if isCode { attrs[.backgroundColor] = NSColor.secondaryLabelColor.withAlphaComponent(0.085) }
            if inline.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link, ["http", "https"].contains(link.scheme?.lowercased() ?? "") || link.absoluteString.hasPrefix("#") {
                attrs[.link] = link
            }
            var text = String(parsed[run.range].characters)
            if codeBlock {
                if codes.last?.id == block {
                    let old = codes.removeLast()
                    codes.append(.init(id:block,language:language,source:old.source + text))
                } else { codes.append(.init(id:block,language:language,source:text)) }
            }

            if lastBlock != block {
                finishHeading()
                if result.length > 0 {
                    let separator = tableRow != nil && tableRow == lastTableRow ? "\t" : "\n"
                    // Keep the previous paragraph's styling through its terminal newline.
                    var previousAttrs = result.attributes(at: result.length - 1, effectiveRange: nil)
                    previousAttrs.removeValue(forKey: .link)
                    previousAttrs.removeValue(forKey: .attachment)
                    result.append(NSAttributedString(string: separator, attributes: previousAttrs))
                }
                if let item, item.id != lastListItem {
                    let marker: String
                    if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") { marker = "☑"; text.removeFirst(4) }
                    else if text.hasPrefix("[ ] ") { marker = "☐"; text.removeFirst(4) }
                    else { marker = ordered ? "\(item.ordinal)." : "•" }
                    result.append(NSAttributedString(string: marker + "\t", attributes: attrs))
                } else if quote && item == nil {
                    result.append(NSAttributedString(string: "│  ", attributes: attrs))
                }
                if title > 0 { headingOffset = result.length; headingLevel = title }
                lastBlock = block
                lastListItem = item?.id
                lastTableRow = tableRow
            }
            if codeBlock && text.last == "\n" { text.removeLast() }
            if inline.contains(.lineBreak) { text = "\u{2028}" }
            if let reference = run.imageURL {
                if let image = localImage(reference, nextTo: url, cache: &images) {
                    let attachment = NSTextAttachment()
                    attachment.image = image
                    attachment.bounds = CGRect(origin: .zero, size: image.size)
                    let embedded = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
                    embedded.addAttributes(attrs, range: NSRange(location: 0, length: embedded.length))
                    result.append(embedded)
                    continue
                }
                if !missing.contains(reference.absoluteString) { missing.append(reference.absoluteString) }
                text = text.isEmpty ? "［图片］" : "［图片 · \(text)］"
            }
            result.append(NSAttributedString(string: text, attributes: attrs))
        }
        finishHeading()
        return MarkdownDocument(url: url, source: source, preview: result.copy() as! NSAttributedString, headings: headings, codeBlocks: codes, missingImages: missing)
    }

    static func localImage(_ reference: URL, nextTo document: URL, cache: inout [URL: NSImage]) -> NSImage? {
        guard reference.scheme == nil, reference.host == nil, !reference.path.hasPrefix("/") else { return nil }
        let folder = document.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let asset = folder.appendingPathComponent(reference.path).standardizedFileURL.resolvingSymlinksInPath()
        guard asset.pathComponents.starts(with: folder.pathComponents),
              ["png", "jpg", "jpeg", "tif", "tiff", "bmp", "heic", "heif", "webp", "gif"].contains(asset.pathExtension.lowercased()) else { return nil }
        if let cached = cache[asset] { return cached }
        guard let source = CGImageSourceCreateWithURL(asset as CFURL, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              ["public.png", "public.jpeg", "public.tiff", "com.microsoft.bmp", "public.heic", "public.heif", "org.webmproject.webp", "com.compuserve.gif"].contains(identifier)
        else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 800]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let scale = min(1, 400 / CGFloat(thumbnail.width), 250 / CGFloat(thumbnail.height))
        let size = NSSize(width: CGFloat(thumbnail.width) * scale, height: CGFloat(thumbnail.height) * scale)
        let image = NSImage(cgImage: thumbnail, size: size)
        image.accessibilityDescription = asset.lastPathComponent
        cache[asset] = image
        return image
    }
}

enum MarkdownMode: String, CaseIterable { case preview = "阅读", source = "源码", rendered = "图文", edit = "分栏" }

final class MarkdownToolsModel: ObservableObject {
    @Published private(set) var document: MarkdownDocument?
    @Published private(set) var working = false
    @Published private(set) var error = ""
    var onExport: (URL) -> Void = { _ in }
    @Published private(set) var exporting = false
    @Published private(set) var exportMessage = ""
    @Published var mode: MarkdownMode = .preview
    @Published private(set) var jump: (token: UUID, offset: Int)?
    @Published private(set) var findRequest: UUID?
    private var request = UUID()

    @Published private(set) var tabs: [MarkdownDocument] = []
    let edits: MarkdownEdits
    private let preferences: UserDefaults
    private var watcher: DispatchSourceFileSystemObject?
    private var fileWatcher: DispatchSourceFileSystemObject?
    private struct Stamp: Equatable {
        let changed: Date?
        let bytes: Int?
        let identifier: String
        init?(_ url: URL) {
            guard let v = try? url.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey,.fileResourceIdentifierKey]) else { return nil }
            changed = v.contentModificationDate
            bytes = v.fileSize
            identifier = String(describing:v.fileResourceIdentifier)
        }
    }
    private var stamp: Stamp?
    private var positions: [String:Double]
    private var savePosition: DispatchWorkItem?

    init(preferences: UserDefaults = .standard, draftFolder: URL? = nil) {
        self.edits = MarkdownEdits(folder:draftFolder)
        self.preferences = preferences
        positions = preferences.dictionary(forKey:"markdownReaderOffsets") as? [String:Double] ?? [:]
    }
    deinit {
        watcher?.cancel()
        fileWatcher?.cancel()
        savePosition?.cancel()
        preferences.set(positions,forKey:"markdownReaderOffsets")
    }

    private func positionKey(_ url: URL, mode: MarkdownMode) -> String {
        SHA256.hash(data:Data((mode.rawValue + url.path).utf8)).map { String(format:"%02x",$0) }.joined()
    }

    func position(_ url: URL, mode: MarkdownMode) -> Double { positions[positionKey(url,mode:mode)] ?? 0 }
    func rememberPosition(_ y: Double, url: URL, mode: MarkdownMode) {
        let key = positionKey(url,mode:mode)
        guard y.isFinite, abs((positions[key] ?? 0) - y) > 1 else { return }
        if positions.count >= 256, positions[key] == nil, let old = positions.keys.first { positions.removeValue(forKey:old) }
        positions[key] = y
        savePosition?.cancel()
        let work = DispatchWorkItem { [weak self] in
            if let self { self.preferences.set(self.positions,forKey:"markdownReaderOffsets") }
        }
        savePosition = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4,execute:work)
    }

    func activate(_ tab: MarkdownDocument) {
        request = UUID()
        working = false
        error = ""
        exportMessage = ""
        document = tab
        edits.bind(tab)
        jump = nil
        findRequest = nil
        watch(tab.url)
        open(tab.url, resettingMode:false)
    }

    func closeTab() {
        edits.flush()
        guard let document, let index = tabs.firstIndex(where: { $0.url == document.url }) else { return }
        tabs.remove(at:index)
        request = UUID()
        working = false
        if tabs.isEmpty {
            watcher?.cancel()
            watcher = nil
            fileWatcher?.cancel()
            fileWatcher = nil
            self.document = nil
            error = ""; exportMessage = ""
        } else { activate(tabs[min(index,tabs.count-1)]) }
    }

    private func watch(_ file: URL) {
        watcher?.cancel()
        watcher = nil
        stamp = Stamp(file)
        fileWatcher?.cancel()
        fileWatcher = nil
        func observe(_ url: URL) -> DispatchSourceFileSystemObject? {
            let fd = Darwin.open(url.path,O_EVTONLY)
            guard fd >= 0 else { return nil }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename,.delete,.attrib,.extend],queue:.main)
            source.setEventHandler { [weak self] in self?.refreshIfChanged(file) }
            source.setCancelHandler { Darwin.close(fd) }
            source.resume()
            return source
        }
        watcher = observe(file.deletingLastPathComponent())
        fileWatcher = observe(file)
    }

    private func refreshIfChanged(_ url: URL) {
        guard document?.url == url else { return }
        let next = Stamp(url)
        guard next != stamp else { return }
        stamp = next
        if next != nil { open(url,resettingMode:false) }
        else { request = UUID(); working = false; error = "文件已移走或删除，仍可复制当前预览。" }
    }

    func copyCode(_ block: MarkdownCodeBlock, to board: NSPasteboard = .general) {
        board.clearContents()
        exportMessage = board.setString(block.source,forType:.string) ? "代码已复制。" : "无法复制代码。"
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText] + ["md", "markdown", "mdown", "mkd"].compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "打开文档"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }
    func open(_ url: URL, resettingMode: Bool = true) {
        let before = Stamp(url)
        let token = UUID()
        exportMessage = ""
        request = token
        working = true
        error = ""
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try MarkdownDocument.read(url) }
            DispatchQueue.main.async {
                guard self.request == token else { return }
                self.working = false
                switch result {
                case .success(let document):
                    self.document = document
                    self.edits.bind(document)
                    if let i = self.tabs.firstIndex(where: { $0.url == document.url }) { self.tabs[i] = document }
                    else { self.tabs.append(document) }
                    if resettingMode { self.mode = self.edits.dirty ? .edit : .preview }
                    self.watch(url)
                    if self.stamp != before { self.stamp = before; self.refreshIfChanged(url) }
                    self.jump = nil
                    self.findRequest = nil
                case .failure(let error): self.error = error.localizedDescription
                }
            }
        }
    }
    func exportPDF() { export(html:false) }
    func exportHTML() { export(html:true) }
    private func export(html: Bool) {
        guard let document, !working, !exporting else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [html ? .html : .pdf]
        panel.nameFieldStringValue = document.url.deletingPathExtension().lastPathComponent + (html ? ".html" : ".pdf")
        panel.directoryURL = document.url.deletingLastPathComponent()
        panel.prompt = html ? "导出 HTML" : "导出 PDF"
        if !document.missingImages.isEmpty { panel.message = "有配图未载入，导出将保留文字提示。" }
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        exporting = true
        exportMessage = ""
        error = ""
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                if html { try MarkdownHTML.write(document,to:destination); return "自包含 HTML" }
                return String(try MarkdownPDF.write(document,to:destination)) + " 页"
            }
            DispatchQueue.main.async {
                self.exporting = false
                guard self.document?.id == document.id else { return }
                switch result {
                case .success(let pages): self.onExport(destination); self.exportMessage = "已导出 " + destination.lastPathComponent + "（" + pages + "）"
                case .failure(let failure): self.error = failure.localizedDescription
                }
            }
        }
    }
    func go(to heading: MarkdownHeading) { jump = (UUID(), heading.id) }
    func find() { findRequest = UUID() }
}

private struct MarkdownText: NSViewRepresentable {
    let model: MarkdownToolsModel
    let document: MarkdownDocument
    let mode: MarkdownMode
    let jump: (token: UUID, offset: Int)?
    let findRequest: UUID?

    final class Coordinator: NSObject, NSTextViewDelegate {
        var current: MarkdownDocument?
        weak var model: MarkdownToolsModel?
        var scrollObserver: NSObjectProtocol?
        var restoring = false
        deinit { if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) } }
        var documentID: UUID?
        var mode: MarkdownMode?
        var jumpToken: UUID?
        var findToken: UUID?

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL {
                if url.absoluteString.hasPrefix("#"), let anchor = url.fragment?.removingPercentEncoding,
                   let heading = current?.headings.first(where:{ $0.anchor == anchor }) { model?.go(to:heading) }
                else if ["http","https"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let text = scroll.documentView as? NSTextView else { return scroll }
        let state = context.coordinator
        state.model = model
        text.delegate = state
        scroll.contentView.postsBoundsChangedNotifications = true
        state.scrollObserver = NotificationCenter.default.addObserver(forName:NSView.boundsDidChangeNotification,object:scroll.contentView,queue:.main) { [weak state, weak scroll] _ in
            guard let state, !state.restoring, let url = state.current?.url, let mode = state.mode, let y = scroll?.contentView.bounds.minY else { return }
            state.model?.rememberPosition(y,url:url,mode:mode)
        }
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = true
        text.drawsBackground = false
        scroll.drawsBackground = false
        text.textContainerInset = NSSize(width: 18, height: 15)
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue]
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        let state = context.coordinator
        if state.documentID != document.id || state.mode != mode {
            let value = mode == .preview ? document.preview : NSAttributedString(string: document.source, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.labelColor
            ])
            state.restoring = true
            let offset = model.position(document.url,mode:mode)
            text.textStorage?.setAttributedString(value)
            text.setSelectedRange(NSRange(location: 0, length: 0))
            text.scrollRangeToVisible(NSRange(location: 0, length: 0))
            state.documentID = document.id
            state.mode = mode
            state.current = document
            DispatchQueue.main.async {
                guard state.documentID == document.id, state.mode == mode else { return }
                if let container = text.textContainer { text.layoutManager?.ensureLayout(for:container) }
                let y = min(offset,max(0,text.bounds.height-scroll.contentView.bounds.height))
                scroll.contentView.scroll(to:NSPoint(x:0,y:y))
                scroll.reflectScrolledClipView(scroll.contentView)
                state.restoring = false
            }
        }
        if mode == .preview, let jump, state.jumpToken != jump.token {
            state.jumpToken = jump.token
            text.scrollRangeToVisible(NSRange(location: jump.offset, length: 1))
        }
        if let findRequest, state.findToken != findRequest {
            state.findToken = findRequest
            let action = NSMenuItem()
            action.tag = NSTextFinder.Action.showFindInterface.rawValue
            text.performTextFinderAction(action)
        }
    }
}

struct MarkdownToolsPanel: View {
    @ObservedObject var model: MarkdownToolsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let document = model.document {
                if model.tabs.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing:6) {
                            ForEach(model.tabs,id:\.url) { tab in
                                Button(tab.url.lastPathComponent) { model.activate(tab) }
                                    .controlSize(.small).disabled(tab.url == document.url).help(tab.url.path)
                            }
                        }
                    }.frame(height:24)
                }
                HStack {
                    Image(systemName: "doc.richtext").foregroundStyle(.tint)
                    Text(document.url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                        .help(document.url.path)
                    Spacer()
                    Menu("导出") {
                        Button("PDF 文档…") { model.exportPDF() }
                        Button("自包含 HTML…") { model.exportHTML() }
                    }.fixedSize().disabled(model.working || model.exporting)
                    Button("重新载入") { model.open(document.url) }
                    Button("打开文档…") { model.choose() }
                    Button { model.closeTab() } label: { Image(systemName:"xmark") }.help("关闭当前文档")
                }
                HStack {
                    Picker("显示方式", selection: $model.mode) {
                        ForEach(MarkdownMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 203)
                    Spacer()
                    if !document.codeBlocks.isEmpty {
                        Menu("复制代码") {
                            ForEach(Array(document.codeBlocks.enumerated()),id:\.element.id) { index,block in
                                let sample = String(block.source.split(whereSeparator: \.isNewline).first?.prefix(28) ?? "")
                                Button("\(index+1) · " + (block.language ?? "代码") + " · " + sample) { model.copyCode(block) }
                            }
                        }.menuStyle(.borderlessButton).fixedSize()
                    }
                    if !document.headings.isEmpty && model.mode == .preview {
                        Menu("目录") {
                            ForEach(document.headings) { item in
                                Button(String(repeating: "  ", count: max(0, item.level - 1)) + item.name) { model.go(to: item) }
                            }
                        }.menuStyle(.borderlessButton).fixedSize()
                    }
                    Button { model.find() } label: { Image(systemName: "magnifyingglass") }
                        .disabled([MarkdownMode.rendered,.edit].contains(model.mode))
                        .help("查找文档内容").accessibilityLabel("查找文档内容")
                }
                Group {
                    switch model.mode {
                    case .rendered: MarkdownRenderedView(document:document)
                    case .edit: MarkdownEditPanel(edits:model.edits,reader:model)
                    case .source,.preview: MarkdownText(model:model,document:document,mode:model.mode,jump:model.jump,findRequest:model.findRequest)
                    }
                }
                    .frame(maxWidth: .infinity, minHeight: 170, idealHeight: 340, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.09)))
            } else if !model.working {
                Button { model.choose() } label: {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.richtext").foregroundStyle(.tint).font(.system(size: 33, weight: .light))
                        Text("打开 Markdown 文档").font(.headline)
                        Text("点按选择文件，或将 .md 文档拖到这里").font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, minHeight: 185)
                        .background(.tint.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.tint.opacity(0.36), style: StrokeStyle(lineWidth: 1, dash: [5, 5])))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if let missing = model.document?.missingImages, !missing.isEmpty {
                Menu("有 \(missing.count) 个配图未载入") {
                    ForEach(missing,id:\.self) { item in Text(item) }
                }.menuStyle(.borderlessButton).fixedSize()
            }
            if model.exporting { ProgressView("正在导出文档…").controlSize(.small) }
            if !model.exportMessage.isEmpty { Text(model.exportMessage).font(.callout).foregroundStyle(.secondary) }
            if model.working { ProgressView("正在排版…").controlSize(.small) }
            if !model.error.isEmpty { Text(model.error).font(.callout).foregroundStyle(.red) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first(where: \.isFileURL) else { return false }
            model.open(first)
            return true
        }
    }
}
