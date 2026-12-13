import SwiftUI
import UniformTypeIdentifiers
import QuickLookUI

final class ShelfDropView: NSView {
    weak var model: FileShelfModel?
    weak var statusButton: NSStatusBarButton?
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .URL, .png, .tiff, .string, .rtf, .html])
    }
    required init?(coder: NSCoder) { nil }
    override func mouseDown(with event: NSEvent) { statusButton?.mouseDown(with: event) }
    override func rightMouseDown(with event: NSEvent) { statusButton?.rightMouseDown(with: event) }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard model?.receive(sender.draggingPasteboard) == true else { return false }
        if statusButton != nil { model?.showFloating() }
        return true
    }
}
private struct ShelfDropTarget: NSViewRepresentable {
    var model: FileShelfModel
    func makeNSView(context: Context) -> ShelfDropView {
        let view = ShelfDropView(frame: .zero)
        view.model = model
        return view
    }
    func updateNSView(_ view: ShelfDropView, context: Context) {}
}

private final class ShelfDragSource: NSView, NSDraggingSource {
    weak var model: FileShelfModel?
    private var start: NSPoint?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { start = nil }
    override func mouseDragged(with event: NSEvent) {
        guard let start, let model, hypot(start.x - event.locationInWindow.x, start.y - event.locationInWindow.y) >= 3 else { return }
        self.start = nil
        let cursor = convert(event.locationInWindow, from: nil)
        let frame = NSRect(x: cursor.x - 18, y: cursor.y - 18, width: 36, height: 36)
        let items = model.writers().map { writer in
            let item = NSDraggingItem(pasteboardWriter: writer)
            let icon = (writer as? NSURL).flatMap { $0.path }.map { NSWorkspace.shared.icon(forFile: $0) }
                ?? NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "暂存内容")
            item.setDraggingFrame(frame, contents: icon)
            return item
        }
        guard !items.isEmpty else { return }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = .stack
        session.animatesToStartingPositionsOnCancelOrFail = true
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}
private struct ShelfDragHandle: NSViewRepresentable {
    var model: FileShelfModel
    func makeNSView(context: Context) -> ShelfDragSource { let view = ShelfDragSource(); view.model = model; return view }
    func updateNSView(_ view: ShelfDragSource, context: Context) {}
}
enum ShelfPreview {
    static func content(_ item: ShelfObject) -> NSView? {
        if let file = item.file {
            guard file.stillAtPath && !file.cloudPlaceholder, let view = QLPreviewView(frame: .zero, style: .normal) else { return nil }
            view.previewItem = file.url as NSURL
            return view
        }
        guard let clip = item.clip else { return nil }
        if clip.kind == .image, let raw = clip.formats.values.first, let image = NSImage(data: raw) {
            let view = NSImageView(image: image)
            view.imageScaling = .scaleProportionallyUpOrDown
            return view
        }
        let scroll = NSScrollView()
        let text = NSTextView()
        text.string = clip.plain ?? clip.title
        text.isEditable = false
        text.isSelectable = true
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainerInset = NSSize(width: 16, height: 12)
        text.font = .systemFont(ofSize: 15)
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        return scroll
    }
}

private struct ShelfShareButton: NSViewRepresentable {
    var model: FileShelfModel
    final class Handler: NSObject {
        var model: FileShelfModel
        init(_ model: FileShelfModel) { self.model = model }
        @objc func share(_ sender: NSButton) {
            let items: [Any] = model.actionItems.compactMap { item -> Any? in
                if let file = item.file { return file.stillAtPath && !file.cloudPlaceholder ? file.url : nil }
                guard let clip = item.clip else { return nil }
                if clip.kind == .image { return clip.formats.values.first.flatMap(NSImage.init(data:)) }
                if clip.kind == .link, let data = clip.formats[NSPasteboard.PasteboardType.URL.rawValue],
                   let url = String(data: data, encoding: .utf8).flatMap(URL.init(string:)) { return url }
                return clip.plain
            }
            if !items.isEmpty { NSSharingServicePicker(items: items).show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY) }
        }
    }
    func makeCoordinator() -> Handler { Handler(model) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "系统分享")!,
                              target: context.coordinator, action: #selector(Handler.share(_:)))
        button.toolTip = "分享所选内容"
        button.bezelStyle = .rounded
        return button
    }
    func updateNSView(_ view: NSButton, context: Context) { view.isEnabled = !model.actionItems.isEmpty }
}

struct FileShelfPanel: View {
    @ObservedObject var model: FileShelfModel
    var floating = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Menu(model.currentName) {
                    ForEach(model.groups) { group in Button(group.name) { model.selectGroup(group.id) } }
                    Divider()
                    Button("新建暂存架…") { model.promptNewGroup() }
                }.fixedSize()
                Spacer()
                if !floating { Button("浮动暂存架") { model.showFloating() } }
                Menu {
                    Button("添加文件…") { model.choose() }
                    Button("添加剪贴板内容") { model.receive(.general) }
                    Button(model.persistent ? "关闭跨次保留…" : "重启后恢复暂存架") {
                        if model.persistent { model.confirmDisable = true } else { model.setPersistent(true) }
                    }
                    Button("清空这个架子", role: .destructive) { model.clear() }
                } label: { Image(systemName: "ellipsis.circle") }.fixedSize()
            }
            HStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down").foregroundStyle(.tint)
                Text("拖入文件、图片、链接或文字").font(.callout)
                Spacer()
                Button("选择…") { model.choose() }
            }.padding(8)
                .background(.tint.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                .background(ShelfDropTarget(model: model))
            if !model.objects.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.objects) { item in
                            HStack(spacing: 7) {
                                Button {
                                    if model.selectedIDs.contains(item.id) { model.selectedIDs.remove(item.id) }
                                    else { model.selectedIDs.insert(item.id) }
                                } label: {
                                    Image(systemName: model.selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                }.buttonStyle(.borderless).help("选择" + item.title)
                                Image(systemName: item.clip?.kind.icon ?? "doc").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title).font(.callout).lineLimit(1)
                                    Text(item.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                Menu {
                                    Button("预览") { model.openPreview(item) }
                                    Button("上移") { model.move(item, by: -1) }
                                    Button("下移") { model.move(item, by: 1) }
                                    if let file = item.file, !file.stillAtPath { Button("重新定位…") { model.promptRelocate(file) } }
                                    Button("移除", role: .destructive) { model.remove(item) }
                                } label: { Image(systemName: "ellipsis") }.fixedSize()
                            }.padding(.horizontal, 8).padding(.vertical, 4)
                        }
                    }
                }.frame(minHeight: 48, maxHeight: .infinity)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Label("拖出 \(model.actionItems.count) 项", systemImage: "hand.draw")
                        .font(.callout).foregroundStyle(.tint).padding(6)
                        .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(ShelfDragHandle(model: model))
                    Spacer()
                    Button("复制") { model.copyFiles() }
                    ShelfShareButton(model: model).frame(width: 32, height: 24)
                    Menu("处理") {
                        Button("转格式或压缩图片…") { model.openImageTools() }
                        Button("识别图片文字") { model.recognize() }
                        Button("导出 ZIP…") { model.chooseZIP() }
                    }.fixedSize().disabled(model.working)
                }
            } else { Spacer(minLength: 12) }
            if !model.failedOCR.isEmpty {
                DisclosureGroup("识字失败项") {
                    ForEach(Array(model.failedOCR.enumerated()),id: \.offset) { _,reason in Text(reason).font(.caption) }
                    Button("仅重试失败项") { model.retryFailedOCR() }.disabled(model.working)
                }
            }
            if !model.message.isEmpty || model.working {
                HStack {
                    Text(model.message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    if model.working { Button("取消") { model.cancel() } }
                }
            }
        }.alert("删除磁盘上的暂存架记录？", isPresented: $model.confirmDisable) {
            Button("取消", role: .cancel) {}
            Button("关闭保留", role: .destructive) { model.setPersistent(false) }
        } message: { Text("当前架子会保留至退出，原文件保留在原目录。") }
    }
}
