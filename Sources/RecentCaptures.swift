import AppKit
import SwiftUI

extension Workbench {
    func noteSavedScreenshot(_ url: URL) {
        noteResult(url)
        if let file = results.first, file.url == url { shots.linkFile(file) }
    }

    // A file exported alongside its image gets one row, with a Finder action.
    var otherResults: [ShelfEntry] {
        let links = shots.recent.compactMap(\.savedFile)
        return results.filter { !links.contains($0) }
    }

    @discardableResult
    func copyScreenshot(id: UUID?, feedback: Bool = false) -> Bool {
        guard let item = shots.recent.first(where: { $0.id == id }) else {
            status = "没有可取回的截图。"
            if feedback { notify(status) }
            return false
        }
        board.clearContents()
        let success = board.setData(item.png, forType: .png)
        status = success ? "已复制截图，可按 ⌘V 粘贴" : "无法复制截图，请重试。"
        if feedback { notify(status) }
        return success
    }

    @discardableResult
    func editClipboardImage(_ entry: ClipRecord) -> Bool {
        let id = entry.id, date = entry.created
        guard entry.kind == .image, let data = entry.formats.values.first else {
            status = "请选择一张图片。"; return false
        }
        return editImage(data, fromPicker: true) { model in
            model.history.records.contains { $0.id == id && $0.created == date }
        }
    }

    func editScreenshot(_ id: UUID) {
        guard let item = shots.recent.first(where: { $0.id == id }) else {
            status = "这张截图已移除。"; return
        }
        _ = editImage(item.png, fromPicker: false) { model in
            model.shots.recent.contains { $0.id == id }
        }
    }

    // Reuse only the flattened export. A hidden source layer could expose a redaction.
    func editContentImage(_ bytes:Data) { _ = editImage(bytes,fromPicker:true) { _ in true } }
    private func editImage(_ data: Data, fromPicker: Bool, available: @escaping (Workbench) -> Bool) -> Bool {
        guard !busy, !annotation.isExporting, !editorIsVisible() else {
            status = "请先完成当前截图或标注。"; return false
        }
        guard available(self) else { status = "这张图片已移除。"; return false }
        if fromPicker { prepareCaptureTarget() }
        guard annotation.confirmReplacement() else { status = "已保留当前标注。"; return false }
        let revision = annotation.canvasRevision
        busy = true
        status = "正在打开图片…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try AnnotationModel.decode(data) }
            DispatchQueue.main.async {
                self.busy = false
                func fail(_ message: String) {
                    self.status = message
                    if fromPicker { self.notify(message) }
                }
                guard available(self) else { fail("这张图片已移除。"); return }
                guard revision == self.annotation.canvasRevision, !self.annotation.isExporting, !self.editorIsVisible() else {
                    fail("画布已更新，已保留当前标注。"); return
                }
                do {
                    let image = try result.get()
                    self.cancelPendingCapture()
                    self.shots.invalidateOCR()
                    self.shots.reviewingExports = false
                    self.resetCapturePractice()
                    self.annotation.install(image, original: data)
                    self.status = ""
                    if fromPicker, let present = self.openAnnotation { present() }
                    else { self.show(.shots) }
                } catch { fail(error.localizedDescription) }
            }
        }
        return true
    }
}

// Images are materialized only inside the submenu, never on the top-level status menu.
// A menu item retains an ID, so a newer capture cannot silently change its target.
final class RecaptureMenu: NSObject, NSMenuDelegate {
    private let model: Workbench
    let menu = NSMenu(title: "重新复制截图")

    init(_ model: Workbench) {
        self.model = model
        super.init()
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for (index, result) in model.shots.recent.enumerated() {
            let when = result.date.formatted(date: Calendar.current.isDateInToday(result.date) ? .omitted : .abbreviated, time: .standard)
            let title = (index == 0 ? "最新 · " : "") + when + "    " + result.dimensions
            let item = menu.addItem(withTitle: title, action: #selector(restore(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = result.id
            if let image = result.thumbnail?.copy() as? NSImage {
                let scale = min(60 / max(1, image.size.width), 36 / max(1, image.size.height))
                image.size = NSSize(width: max(1,image.size.width * scale), height: max(1,image.size.height * scale))
                item.image = image
            }
        }
        if menu.items.isEmpty { menu.addItem(withTitle: "暂无截图", action: nil, keyEquivalent: "") }
    }

    func menuDidClose(_ menu: NSMenu) {
        menu.items.forEach { $0.image = nil }
    }

    @objc func restore(_ sender: NSMenuItem) {
        model.copyScreenshot(id: sender.representedObject as? UUID, feedback: true)
    }
}
