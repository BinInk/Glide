import AppKit
import SwiftUI
import ImageIO
import CoreText
import UniformTypeIdentifiers

enum AnnotationTool: String, CaseIterable, Codable {
    case select = "选择", arrow = "箭头", box = "矩形", pen = "画笔", text = "文字"
    case highlight = "高亮", number = "编号", mosaic = "马赛克", cover = "遮挡", crop = "裁剪"
    var gestureHint: String {
        switch self {
        case .select: return "拖动对象或端点，[ 与 ] 调整大小，双击文字修改"
        case .crop: return "拖动框选保留区域，⌘Z 恢复"
        case .number: return "点按放置下一个步骤编号"
        case .highlight: return "拖动添加半透明色块"
        case .arrow: return "从起点拖向箭头所指的位置"
        case .box: return "拖动画框，松手后可改颜色和线宽"
        case .pen: return "按住鼠标，直接在图上画线"
        case .mosaic: return "拖动框选马赛克区域"
        case .cover: return "拖动框选要用实色覆盖的区域"
        case .text: return "点按图片输入文字，回车确认"
        }
    }
    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .number: return "number.circle"
        case .highlight: return "highlighter"
        case .arrow: return "arrow.up.right"
        case .box: return "rectangle"
        case .pen: return "pencil.tip"
        case .mosaic: return "square.grid.3x3.fill"
        case .cover: return "rectangle.fill"
        case .text: return "character.textbox"
        }
    }
    var shortcut: String {
        switch self {
        case .select: return "V"
        case .crop: return "C"
        case .number: return "N"
        case .highlight: return "H"
        case .arrow: return "A"
        case .box: return "R"
        case .pen: return "P"
        case .mosaic: return "M"
        case .cover: return "B"
        case .text: return "T"
        }
    }
}

enum MarkColor: String, CaseIterable, Codable {
    case ink = "墨黑", white = "纸白", red = "珊瑚红", gold = "明黄", green = "青绿", blue = "湖蓝"
    var color: NSColor {
        switch self {
        case .white: return .white
        case .gold: return NSColor(srgbRed:1,green:0.76,blue:0.06,alpha:1)
        case .ink: return NSColor(srgbRed:0.12,green:0.12,blue:0.12,alpha:1)
        case .red: return NSColor(srgbRed: 0.88, green: 0.19, blue: 0.16, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.09, green: 0.39, blue: 0.80, alpha: 1)
        case .green: return NSColor(srgbRed: 0.06, green: 0.46, blue: 0.30, alpha: 1)
        }
    }
}

struct ImageMark: Identifiable, Equatable, Codable {
    var id = UUID()
    let tool: AnnotationTool
    var color: MarkColor
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint] = []
    var text = ""
    var width: CGFloat

    private var labelInk: NSColor { color == .white || color == .gold ? .black : .white }

    var extent: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x-start.x), height: abs(end.y-start.y))
    }

    func textLayout(_ imageSize: CGSize) -> (CTFramesetter, CGRect, CGFloat) {
        let font = NSFont.systemFont(ofSize: width * 5, weight: .semibold)
        let label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: labelInk])
        let setter = CTFramesetterCreateWithAttributedString(label)
        let pad = min(width * 1.3, min(imageSize.width, imageSize.height) * 0.05)
        let measured = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil,
            CGSize(width: max(1, imageSize.width - pad * 2), height: .greatestFiniteMagnitude), nil)
        let w = min(imageSize.width, ceil(measured.width) + pad * 2 + 1)
        let h = min(imageSize.height, ceil(measured.height) + pad * 2 + 1)
        return (setter, CGRect(x: min(max(0, start.x), imageSize.width - w), y: min(max(0, start.y-h), imageSize.height-h), width: w, height: h), pad)
    }

    func hitBounds(imageSize: CGSize) -> CGRect {
        switch tool {
        case .text: return textLayout(imageSize).1
        case .number: return CGRect(x: start.x-width*3.6, y: start.y-width*3.6, width: width*7.2, height: width*7.2)
        case .pen: return points.reduce(extent) { $0.union(CGRect(origin: $1, size: .zero)) }
        default: return extent
        }
    }

    func contains(_ p: CGPoint, size: CGSize, tolerance: CGFloat) -> Bool {
        func nearSegment(_ a: CGPoint, _ b: CGPoint) -> Bool {
            let dx = b.x-a.x, dy = b.y-a.y
            let lengthSquared = dx*dx + dy*dy
            let t = lengthSquared == 0 ? 0 : min(1,max(0,((p.x-a.x)*dx + (p.y-a.y)*dy)/lengthSquared))
            return hypot(p.x-a.x-t*dx,p.y-a.y-t*dy) <= tolerance + width
        }
        switch tool {
        case .arrow: return nearSegment(start,end)
        case .pen:
            var previous = start
            for point in points {
                if nearSegment(previous,point) { return true }
                previous = point
            }
            return nearSegment(previous,end)
        default: return hitBounds(imageSize:size).insetBy(dx:-tolerance,dy:-tolerance).contains(p)
        }
    }

    func draw(in context: CGContext, imageSize: CGSize, source: CGImage? = nil) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(color.color.cgColor)
        context.setFillColor(color.color.cgColor)
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                          width: abs(end.x - start.x), height: abs(end.y - start.y))
        switch tool {
        case .select:
            break
        case .crop:
            context.setStrokeColor(CGColor(gray: 1, alpha: 1))
            context.setLineDash(phase: 0, lengths: [width * 2, width])
            context.stroke(rect)
        case .highlight:
            context.setFillColor(color.color.withAlphaComponent(0.32).cgColor)
            context.fill(rect)
        case .number:
            let radius = width * 3.6
            context.fillEllipse(in: CGRect(x: start.x-radius, y: start.y-radius, width: radius*2, height: radius*2))
            let label = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: width * 4, weight: .bold), .foregroundColor: labelInk])
            let line = CTLineCreateWithAttributedString(label)
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: start.x - bounds.midX, y: start.y - bounds.midY)
            CTLineDraw(line, context)
        case .box:
            context.stroke(rect)
        case .mosaic:
            let area = rect.integral.intersection(CGRect(origin:.zero,size:imageSize))
            guard area.width > 0, area.height > 0 else { return }
            context.setFillColor(CGColor(gray:0.12,alpha:1)); context.fill(area)
            let block = max(8, width * 3)
            if let source,
               let piece = source.cropping(to:CGRect(x:area.minX,y:imageSize.height-area.maxY,width:area.width,height:area.height)),
               let small = CGContext(data:nil,width:max(1,Int(ceil(area.width/block))),height:max(1,Int(ceil(area.height/block))),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) {
                small.interpolationQuality = .medium
                small.draw(piece,in:CGRect(x:0,y:0,width:small.width,height:small.height))
                if let pixels = small.makeImage() {
                    context.interpolationQuality = .none
                    context.draw(pixels,in:area)
                }
            } else {
                context.setFillColor(CGColor(gray:0.12,alpha:1)); context.fill(area)
            }
        case .cover:
            context.setFillColor(CGColor(gray: 0.09, alpha: 1))
            context.setShouldAntialias(false)
            context.fill(rect.integral)
        case .arrow:
            let dx = end.x - start.x, dy = end.y - start.y
            let length = hypot(dx, dy)
            guard length > 0 else { return }
            let head = min(length * 0.45, width * 4.7)
            let ux = dx / length, uy = dy / length
            let neck = CGPoint(x: end.x - head * ux, y: end.y - head * uy)
            context.move(to: start)
            context.addLine(to: neck)
            context.strokePath()
            context.move(to: end)
            context.addLine(to: CGPoint(x: neck.x - uy * head * 0.49, y: neck.y + ux * head * 0.49))
            context.addLine(to: CGPoint(x: neck.x + uy * head * 0.49, y: neck.y - ux * head * 0.49))
            context.closePath()
            context.fillPath()
        case .pen:
            context.move(to: start)
            for point in points { context.addLine(to: point) }
            context.addLine(to: end)
            context.strokePath()
        case .text:
            let (framesetter, bounds, pad) = textLayout(imageSize)
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: pad, cornerHeight: pad, transform: nil))
            context.fillPath()
            context.textMatrix = .identity
            let path = CGPath(rect: bounds.insetBy(dx: pad, dy: pad), transform: nil)
            CTFrameDraw(CTFramesetterCreateFrame(framesetter, CFRange(), path, nil), context)
        }
    }
}

final class AnnotationModel: ObservableObject {
    @Published private(set) var image: CGImage?
    struct Scene: Codable, Equatable {
        var marks: [ImageMark] = []
        var crop: CGRect?
        var quarterTurns: Int?
    }

    private(set) var canvasRevision = UUID() {
        didSet {
            // Success messages describe a specific frame, including during a drag.
            if !message.isEmpty { message = "" }
            stopPrivacyScan()
        }
    }
    @Published private(set) var scene = Scene() { didSet { canvasRevision = UUID() } }
    @Published private(set) var redoStack: [Scene] = []
    var selectionUnit: CGFloat = 1
    @Published var weights: [String:MarkWeight] = [:]
    @Published var selected: UUID?
    // A freshly drawn shape is editable without entering the move/select tool.
    @Published var recentStyleID: UUID?
    @Published var tool: AnnotationTool { didSet { recentStyleID = nil; preferences?.set(tool.rawValue, forKey: "annotationTool") } }
    @Published var color: MarkColor { didSet { preferences?.set(color.rawValue, forKey: "annotationColor") } }
    @Published var message = ""
    @Published var focusRequest: UUID?
    @Published var privacyScan:PrivacyScan?
    var scanningPrivacy:Bool { privacyScan != nil }
    @Published private(set) var exportStatus: String?
    private var pendingExport: Progress?
    private var quietlyCancelled = false
    private static let outputQueue = DispatchQueue(label:"Glide.annotation.render",qos:.userInitiated)
    var isExporting: Bool { pendingExport != nil }
    let preferences: UserDefaults?
    fileprivate var finishTextEntry: (() -> Void)?
    var onOutput: ((Data) -> Void)?
    var onDualSave: ((URL) -> Void)?
    var onDualReceipt: ((String) -> Void)?
    private static let folderKey = "annotationDualSaveFolder"
    @Published private(set) var dualFolder: CaptureSaveFolder?
    private var lastSavedPNG: (revision:UUID, url:URL)?
    var onPin: ((Data) -> Void)?
    var onOCR: ((Data) -> Void)?
    var onConvert: ((Data) -> Void)?
    private(set) var original: Data?
    private var undoStack: [Scene] = []
    private var exported = Scene()
    var marks: [ImageMark] { scene.marks }
    var hasCover: Bool { marks.contains(where:{ $0.tool == .cover || $0.tool == .mosaic }) }
    var canUndo: Bool { !undoStack.isEmpty }
    var hasUnexportedChanges: Bool { image != nil && scene != exported }
    var fullSize: CGSize { CGSize(width: image?.width ?? 0, height: image?.height ?? 0) }
    var viewport: CGRect { scene.crop ?? CGRect(origin: .zero, size: fullSize) }

    var renderedSize: CGSize {
        let r = viewport
        return (scene.quarterTurns ?? 0) % 2 == 0 ? r.size : CGSize(width:r.height,height:r.width)
    }

    var imageToOutput: CGAffineTransform {
        let r = viewport
        switch scene.quarterTurns ?? 0 {
        case 1: return CGAffineTransform(a:0,b:-1,c:1,d:0,tx:-r.minY,ty:r.maxX)
        case 2: return CGAffineTransform(a:-1,b:0,c:0,d:-1,tx:r.maxX,ty:r.maxY)
        case 3: return CGAffineTransform(a:0,b:1,c:-1,d:0,tx:r.maxY,ty:-r.minX)
        default: return CGAffineTransform(translationX:-r.minX,y:-r.minY)
        }
    }

    func rotateClockwise() {
        commitInput()
        var next = scene
        let turns = ((scene.quarterTurns ?? 0) + 1) % 4
        next.quarterTurns = turns == 0 ? nil : turns
        apply(next)
    }
    init(preferences: UserDefaults? = nil) {
        self.preferences = preferences
        if let data = preferences?.data(forKey: Self.folderKey) {
            dualFolder = try? PropertyListDecoder().decode(CaptureSaveFolder.self,from:data)
        }
        tool = preferences?.string(forKey: "annotationTool").flatMap(AnnotationTool.init(rawValue:)) ?? .box
        color = preferences?.string(forKey: "annotationColor").flatMap(MarkColor.init(rawValue:)) ?? .ink
        for key in Set(AnnotationTool.allCases.compactMap(\.weightKey)) {
            if let i = preferences?.object(forKey:key) as? Int { weights[key] = MarkWeight(rawValue:i) }
        }
    }
    @discardableResult
    func load(_ data: Data) -> Bool {
        do {
            install(try Self.decode(data), original: data)
            return true
        } catch { message = error.localizedDescription; return false }
    }

    static func decode(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 100_000_000 / height else {
            throw DocumentToolError.message("图片无法读取，或尺寸超过一亿像素。")
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw DocumentToolError.message("系统无法解码这张图片。")
        }
        return decoded
    }

    func install(_ decoded: CGImage, original data: Data) {
        if isExporting { quietlyCancelled = true; pendingExport?.cancel() }
        self.image = decoded
        original = data
        recentStyleID = nil
        selected = nil
        scene = Scene()
        undoStack = []
        redoStack = []
        exported = scene
    }

    func commitInput() { finishTextEntry?() }
    fileprivate func beginCanvasEdit() {
        objectWillChange.send()
        canvasRevision = UUID()
    }

    func confirmReplacement() -> Bool {
        finishTextEntry?()
        guard hasUnexportedChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "替换当前标注？"
        alert.informativeText = "当前画面有尚未复制或保存的标注。"
        alert.addButton(withTitle: "保留当前画面")
        alert.addButton(withTitle: "替换")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func writeProject(to destination: URL) throws {
        let frame = try snapshot()
        try frame.writeProject(preview:frame.png(),to:destination)
        exported = scene
    }

    func readProject(at url: URL) throws {
        func read(_ name: String, max: Int) throws -> Data {
            let file = url.appendingPathComponent(name)
            let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size <= max else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return try Data(contentsOf: file)
        }
        do {
            let restored = try PropertyListDecoder().decode(Scene.self, from: read("scene-v1.plist", max: 16_000_000))
            let source = try read("original.image", max: 512_000_000)
            let probe = AnnotationModel()
            guard probe.load(source), (0..<4).contains(restored.quarterTurns ?? 0), restored.marks.count <= 50_000,
                  Set(restored.marks.map(\.id)).count == restored.marks.count else { throw CocoaError(.fileReadCorruptFile) }
            let bounds = CGRect(origin: .zero, size: probe.fullSize)
            if let crop = restored.crop {
                guard crop.width >= 1, crop.height >= 1, crop == crop.integral, bounds.contains(crop) else { throw CocoaError(.fileReadCorruptFile) }
            }
            guard restored.marks.allSatisfy({ mark in
                mark.width.isFinite && (0.1...100_000).contains(mark.width) &&
                mark.tool != .crop && mark.tool != .select && mark.text.utf8.count <= 500_000 &&
                ([mark.start, mark.end] + mark.points).allSatisfy { p in
                    p.x.isFinite && p.y.isFinite && abs(p.x) <= 1_000_000 && abs(p.y) <= 1_000_000
                }
            }) else { throw CocoaError(.fileReadCorruptFile) }
            guard load(source) else { throw CocoaError(.fileReadCorruptFile) }
            scene = restored
            exported = restored
            message = "工程已打开，可继续修改对象。"
        } catch {
            let preview = try read("preview.png", max: 512_000_000)
            guard load(preview) else { throw CocoaError(.fileReadCorruptFile) }
            message = "工程数据损坏，已找回导出的预览图。"
        }
    }

    func saveProject() {
        guard !isExporting, !scanningPrivacy else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "截图标注.mackitshot"
        panel.message = "工程会保留完整原图，包括被遮挡和裁掉的内容。对外分享请使用导出的 PNG。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saveOutput(to:url,project:true)
    }

    func openProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "打开工程"
        panel.message = "请选择保存的 .mackitshot 工程目录。"
        guard panel.runModal() == .OK, let url = panel.url, confirmReplacement() else { return }
        do { try readProject(at: url) }
        catch { message = "工程和预览均无法读取。" + error.localizedDescription }
    }

    func useRendered(_ action: ((Data) -> Void)?, protecting board: NSPasteboard? = nil) {
        let revision = board?.changeCount
        output("正在准备标注图片",work:{ frame,_ in try frame.png() }) { data in
            guard board?.changeCount == revision else { throw DocumentToolError.message("剪贴板已更新，请重新识字。") }
            self.onOutput?(data)
            action?(data)
        }
    }

    func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "打开图片"
        guard panel.runModal() == .OK, let url = panel.url, confirmReplacement() else { return }
        do { load(try Data(contentsOf: url)) }
        catch { message = error.localizedDescription }
    }

    func apply(_ next: Scene) {
        guard next != scene else { return }
        undoStack.append(scene)
        if undoStack.count > 100 { undoStack.removeFirst() }
        if next.crop != scene.crop || next.quarterTurns != scene.quarterTurns || next.marks.last?.id != recentStyleID {
            recentStyleID = nil
        }
        scene = next
        redoStack = []
    }

    func add(_ mark: ImageMark) {
        var next = scene
        next.marks.append(mark)
        apply(next)
    }

    func finishDrawing(_ mark: ImageMark) {
        add(mark)
        if mark.tool == tool && (tool.usesColor || tool.weightKey != nil) {
            recentStyleID = mark.id
        }
    }

    func replace(_ mark: ImageMark) {
        var next = scene
        guard let i = next.marks.firstIndex(where: { $0.id == mark.id }) else { return }
        next.marks[i] = mark
        apply(next)
    }

    func resizeSelection(by factor: CGFloat) {
        guard factor > 0, var mark = marks.first(where:{ $0.id == selected }) else { return }
        let anchor = mark.start
        func resized(_ p: CGPoint) -> CGPoint {
            CGPoint(x:anchor.x + (p.x-anchor.x)*factor,y:anchor.y+(p.y-anchor.y)*factor)
        }
        let end = resized(mark.end)
        guard abs(end.x) <= 1_000_000, abs(end.y) <= 1_000_000,
              (0.5...5000).contains(mark.width*factor) else { return }
        mark.width *= factor
        mark.end = end
        mark.points = mark.points.map(resized)
        replace(mark)
    }

    func removeSelected() {
        var next = scene
        next.marks.removeAll { $0.id == selected }
        apply(next)
        selected = nil
    }

    func crop(to rect: CGRect) {
        let r = viewport.intersection(rect.integral)
        guard r.width >= 1, r.height >= 1 else { return }
        var next = scene
        next.crop = r
        apply(next)
    }

    private func restoreHistory(_ target: Scene) {
        let before = marks.filter { $0.tool == .cover || $0.tool == .mosaic }
        if target.marks.last?.id != recentStyleID { recentStyleID = nil }
        scene = target
        selected = nil
        let after = marks.filter { $0.tool == .cover || $0.tool == .mosaic }
        guard before != after else { return }
        if after.isEmpty {
            message = "遮挡已移除，分享前请检查原文。"
        } else if after.count < before.count {
            message = "部分遮挡已移除，请检查露出的内容。"
        } else {
            message = "遮挡已更新，分享前请复查范围。"
        }
    }

    func undo() {
        commitInput()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(scene)
        restoreHistory(previous)
    }

    func redo() {
        commitInput()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(scene)
        restoreHistory(next)
    }

    private func snapshot() throws -> AnnotationFrame {
        guard !scanningPrivacy else { throw DocumentToolError.message("智能遮挡正在识别，请检查结果后再导出。") }
        commitInput()
        guard let image else { throw CocoaError(.fileReadUnknown) }
        return AnnotationFrame(revision:canvasRevision,image:image,original:original,scene:scene,
                               outputSize:renderedSize,transform:imageToOutput)
    }

    func png() throws -> Data { try snapshot().png() }

    func cancelExport() {
        guard let pendingExport else { return }
        pendingExport.cancel()
        exportStatus = "正在取消导出"
    }

    private func output<T>(_ label: String, frame requestedFrame: AnnotationFrame? = nil,
                           work: @escaping (AnnotationFrame,Progress) throws -> T,
                           completion: ((Result<T,Error>) -> Void)? = nil,
                           publish: @escaping (T) throws -> Void) {
        guard !isExporting, !scanningPrivacy else { completion?(.failure(CocoaError(.userCancelled))); return }
        let frame: AnnotationFrame
        do { frame = try requestedFrame ?? snapshot() }
        catch { message = error.localizedDescription; completion?(.failure(error)); return }
        guard frame.revision == canvasRevision else {
            completion?(.failure(CocoaError(.userCancelled)))
            return
        }
        let progress = Progress(totalUnitCount:1)
        pendingExport = progress
        quietlyCancelled = false
        exportStatus = label
        Self.outputQueue.async {
            let result = Result { () -> T in
                guard !progress.isCancelled else { throw CocoaError(.userCancelled) }
                return try work(frame,progress)
            }
            DispatchQueue.main.async {
                let silent = self.quietlyCancelled
                let valid = !progress.isCancelled && self.canvasRevision == frame.revision
                self.pendingExport = nil
                self.exportStatus = nil
                self.quietlyCancelled = false
                guard valid else {
                    if !silent { self.message = progress.isCancelled ? "导出已取消。" : "画布已更新，请导出当前版本。" }
                    completion?(.failure(CocoaError(.userCancelled)))
                    return
                }
                do {
                    let value = try result.get()
                    try publish(value)
                    progress.completedUnitCount = 1
                    completion?(.success(value))
                } catch {
                    self.message = error.localizedDescription
                    completion?(.failure(error))
                }
            }
        }
    }

    func copyForUser(to board: NSPasteboard, onCopy: @escaping () -> Void) {
        let revision = board.changeCount
        output("正在复制标注图片",work:{ frame,_ in try frame.png() }) { data in
            guard board.changeCount == revision else { throw DocumentToolError.message("剪贴板已更新，本次复制已取消。") }
            board.clearContents()
            guard board.setData(data,forType:.png) else { throw CocoaError(.fileWriteUnknown) }
            self.exported = self.scene
            self.onOutput?(data)
            self.message = "已复制标注图片，可按 ⌘V 粘贴。"
            onCopy()
        }
    }

    func setDualFolder(_ folder: CaptureSaveFolder?) {
        dualFolder = folder
        if let folder, let data = try? PropertyListEncoder().encode(folder) {
            preferences?.set(data,forKey:Self.folderKey)
        } else {
            preferences?.removeObject(forKey:Self.folderKey)
        }
    }

    func chooseDualFolder() {
        guard !isExporting else { return }
        commitInput()
        guard let url = CaptureSaveFolder.choose(current:dualFolder?.url,exporting:false) else { return }
        do {
            setDualFolder(try CaptureSaveFolder(url))
            message = "复制并保存到 " + url.path
        } catch { message = "文件夹不可用，请选择其他位置。" }
    }

    func revealDualFolder() {
        guard let dualFolder else { return }
        do {
            try dualFolder.withDirectory { _ in
                guard NSWorkspace.shared.open(dualFolder.url) else { throw CocoaError(.fileNoSuchFile) }
            }
        } catch { message = "文件夹不可用，请更改存储位置。" }
    }

    func copyAndSave(to board: NSPasteboard,
                     choose: (URL?,Bool) -> URL? = CaptureSaveFolder.choose,
                     onCopy: @escaping () -> Void) {
        guard !isExporting, !scanningPrivacy, image != nil else { return }
        commitInput()
        let revision = canvasRevision
        let change = board.changeCount
        if dualFolder == nil {
            guard let url = choose(nil,true), revision == canvasRevision else { return }
            do { setDualFolder(try CaptureSaveFolder(url)) }
            catch { message = "未导出，文件夹不可用。请重选位置。"; return }
        }
        guard let folder = dualFolder else { return }
        let previous = lastSavedPNG?.revision == revision ? lastSavedPNG?.url : nil
        output("正在复制并保存 PNG",work:{ frame,progress in
            DualCaptureExport(png:try frame.png(),in:folder,previous:previous,progress:progress)
        }) { result in
            let saved = try? result.publish()
            let changed = board.changeCount != change
            var copied = false
            if !changed {
                board.clearContents()
                copied = board.setData(result.png,forType:.png)
            }
            if copied || saved != nil {
                self.exported = self.scene
                self.onOutput?(result.png)
                if let saved {
                    self.onDualSave?(saved)
                    self.lastSavedPNG = (revision,saved)
                }
            }
            guard let saved else {
                self.setDualFolder(nil)
                let status = copied ? "已复制，未保存" : (changed ? "剪贴板已更新，未保存" : "复制和保存均失败")
                self.message = status + "。请按 ⇧⌘S 重选文件夹。"
                return
            }
            guard copied else {
                self.message = (changed ? "剪贴板已更新" : "复制失败") + "，已保存。按 ⌘↩ 仅复制。"
                return
            }
            self.message = "已复制并保存到 " + saved.path
            onCopy()
            let name = folder.url.lastPathComponent
            self.onDualReceipt?("已复制并保存到 " + (name.count > 9 ? String(name.prefix(8)) + "…" : name))
        }
    }

    func saveOutput(to url: URL, project: Bool = false) {
        guard !isExporting else { return }
        do {
            let destination = try AnnotationDestination(url,project:project)
            output(project ? "正在保存标注工程" : "正在保存 PNG",work:{ frame,progress in
                try PreparedAnnotationFile(frame:frame,destination:destination,project:project,progress:progress)
            }) { prepared in
                try destination.publish(prepared)
                self.exported = self.scene
                if !project {
                    self.onOutput?(prepared.png)
                    self.onDualSave?(url)
                    self.lastSavedPNG = (self.canvasRevision,url)
                }
                self.message = "已保存到 " + url.path
            }
        } catch { message = "无法保存。" + error.localizedDescription }
    }

    func dragProvider() -> NSItemProvider {
        guard !isExporting, let frame = try? snapshot() else { return NSItemProvider() }
        let provider = NSItemProvider()
        provider.suggestedName = "标注截图.png"
        let promised = AnnotationDragData { [weak self] deliver in
            guard let self else { deliver(.failure(CocoaError(.userCancelled))); return }
            output("正在准备拖出图片",frame:frame,work:{ frame,_ in try frame.png() },
                   completion:deliver,publish:{ data in self.onOutput?(data) })
        }
        provider.registerDataRepresentation(forTypeIdentifier:UTType.png.identifier,visibility:.all,loadHandler:promised.load)
        return provider
    }

    @discardableResult
    func copy(to board: NSPasteboard = .general) -> Bool {
        do {
            let data = try png()
            board.clearContents()
            guard board.setData(data, forType: .png) else { throw CocoaError(.fileWriteUnknown) }
            exported = scene
            onOutput?(data)
            message = "已复制标注图片，可按 ⌘V 粘贴。"
            return true
        } catch { message = "复制失败。" + error.localizedDescription; return false }
    }

    func pinForUser(_ completion: @escaping () -> Void) {
        output("正在钉住截图",work:{ frame,_ in try frame.png() }) { data in
            self.exported = self.scene
            self.onOutput?(data)
            self.onPin?(data)
            completion()
        }
    }

    func save() {
        guard !isExporting, !scanningPrivacy else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "标注截图.png"
        panel.prompt = "保存"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        saveOutput(to:destination)
    }
}

final class MarkCanvas: NSView, NSTextFieldDelegate {
    var model: AnnotationModel!
    var onCopy: () -> Void = {}
    var board: NSPasteboard = .general
    private var draft: ImageMark?
    private var editOrigin: ImageMark?
    private var draftStarted = false
    private var dragStart = CGPoint.zero
    private enum Handle { case move, start, end }
    private var handle = Handle.move
    private var textField: NSTextField?
    private weak var currentImage: AnyObject?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        let cursor: NSCursor = model?.tool == .select ? .arrow : model?.tool == .text ? .iBeam : .crosshair
        addCursorRect(imageRect,cursor:cursor)
    }

    var canvasInset: CGFloat = 12
    private var imageRect: CGRect {
        guard model?.image != nil else { return .zero }
        let size = model.renderedSize
        let box = bounds.insetBy(dx: canvasInset, dy: canvasInset)
        let factor = min(box.width / size.width, box.height / size.height)
        guard factor > 0 else { return .zero }
        let scaled = CGSize(width: size.width * factor, height: size.height * factor)
        return CGRect(x: bounds.midX - scaled.width / 2, y: bounds.midY - scaled.height / 2, width: scaled.width, height: scaled.height)
    }

    func refresh() {
        if let image = model.image, currentImage !== image {
            currentImage = image
            draft = nil
            discardText()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func point(_ location: CGPoint) -> CGPoint {
        let rect = imageRect
        let area = model.renderedSize
        let output = CGPoint(x: max(0, min(1, (location.x - rect.minX) / rect.width)) * area.width,
                             y: max(0, min(1, (location.y - rect.minY) / rect.height)) * area.height)
        return output.applying(model.imageToOutput.inverted())
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let image = model?.image, let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = imageRect
        guard rect.width > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / model.renderedSize.width, y: rect.height / model.renderedSize.height)
        context.concatenate(model.imageToOutput)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let size = CGSize(width: image.width, height: image.height)
        for mark in model.marks {
            if mark.id == editOrigin?.id, let draft { draft.draw(in: context, imageSize: size, source:image) }
            else { mark.draw(in: context, imageSize: size, source:image) }
        }
        if model.tool == .select, let mark = draft ?? model.marks.first(where: { $0.id == model.selected }) {
            let unit = model.renderedSize.width / rect.width
            context.setLineWidth(unit)
            context.setStrokeColor(GlideStyle.controlAccent.cgColor)
            context.stroke(mark.hitBounds(imageSize: size).insetBy(dx: -2*unit, dy: -2*unit))
            if [.arrow,.cover,.mosaic,.box,.highlight].contains(mark.tool) {
                for p in [mark.start, mark.end] {
                    context.setFillColor(NSColor.white.cgColor)
                    let handle = CGRect(x:p.x-3*unit,y:p.y-3*unit,width:6*unit,height:6*unit)
                    context.fill(handle); context.stroke(handle)
                }
            }
        }
        if editOrigin == nil, draft?.tool != .text { draft?.draw(in: context, imageSize: size, source:image) }
    }

    override func mouseDown(with event: NSEvent) {
        finishText()
        window?.makeFirstResponder(self)
        let location = convert(event.locationInWindow, from: nil)
        guard model.image != nil, imageRect.contains(location) else { return }
        model.recentStyleID = nil
        let initial = point(location)
        dragStart = initial
        draftStarted = false
        editOrigin = nil
        let unit = model.renderedSize.width / imageRect.width
        if model.tool == .select {
            let tolerance = 7 * unit
            let selected = model.marks.first(where: { $0.id == model.selected })
            let endpoints = selected.map { [.arrow,.cover,.mosaic,.box,.highlight].contains($0.tool) } ?? false
            let candidate: ImageMark?
            if let mark = selected, endpoints, hypot(initial.x-mark.start.x, initial.y-mark.start.y) <= tolerance {
                handle = .start; candidate = mark
            } else if let mark = selected, endpoints, hypot(initial.x-mark.end.x, initial.y-mark.end.y) <= tolerance {
                handle = .end; candidate = mark
            } else {
                handle = .move
                candidate = model.marks.reversed().first { $0.contains(initial,size:model.fullSize,tolerance:tolerance) }
            }
            model.selectionUnit = unit
            model.selected = candidate?.id
            draft = candidate
            editOrigin = candidate
            guard candidate?.tool == .text, event.clickCount == 2 else { needsDisplay = true; return }
        } else {
            model.selected = nil
            model.selectionUnit = unit
            draft = ImageMark(tool: model.tool, color: model.color, start: initial, end: initial, width: min(100_000,max(1,model.styleWeight.points(model.tool) * unit)))
            if model.tool == .number {
                draft?.text = String((model.marks.filter { $0.tool == .number }.compactMap { Int($0.text) }.max() ?? 0) + 1)
                if let draft { model.finishDrawing(draft) }
                draft = nil; needsDisplay = true; return
            }
        }
        model.beginCanvasEdit()
        draftStarted = true
        if draft?.tool == .text {
            model.commitInput()
            model.finishTextEntry = { [weak self] in self?.finishText() }
            let field = NSTextField(frame: .zero)
            field.placeholderString = "输入文字，回车确认"
            field.stringValue = draft?.text ?? ""
            field.delegate = self
            addSubview(field)
            textField = field
            positionTextField()
            window?.makeFirstResponder(field)
        }
    }
    override func layout() {
        super.layout()
        positionTextField()
    }

    private func positionTextField() {
        guard let field = textField, let mark = draft, model.image != nil else { return }
        let rect = imageRect, area = model.renderedSize
        let anchor = mark.start.applying(model.imageToOutput)
        let x = rect.minX + anchor.x * rect.width / area.width
        let y = rect.minY + anchor.y * rect.height / area.height
        let size = CGSize(width: min(210, rect.width), height: min(25, rect.height))
        field.frame = CGRect(x: min(max(rect.minX, x), rect.maxX - size.width),
                             y: min(max(rect.minY, y - size.height), rect.maxY - size.height),
                             width: size.width, height: size.height)
    }
    override func mouseDragged(with event: NSEvent) {
        guard draft != nil, textField == nil, imageRect.width > 0 else { return }
        let next = point(convert(event.locationInWindow, from: nil))
        if var mark = editOrigin {
            if !draftStarted { model.beginCanvasEdit(); draftStarted = true }
            switch handle {
            case .start: mark.start = next
            case .end: mark.end = next
            case .move:
                let dx = next.x-dragStart.x, dy = next.y-dragStart.y
                func moved(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x+dx, y: p.y+dy) }
                mark.start = moved(mark.start); mark.end = moved(mark.end); mark.points = mark.points.map(moved)
            }
            draft = mark; needsDisplay = true; return
        }
        draft?.end = next
        if draft?.tool == .pen { draft?.points.append(next) }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard var mark = draft, textField == nil, imageRect.width > 0 else { return }
        if editOrigin != nil {
            model.replace(mark); draft = nil; editOrigin = nil; needsDisplay = true; return
        }
        mark.end = point(convert(event.locationInWindow, from: nil))
        if mark.tool == .crop {
            model.crop(to: mark.extent); draft = nil; needsDisplay = true; return
        }
        if hypot(mark.end.x - mark.start.x, mark.end.y - mark.start.y) >= mark.width * 0.5 || !mark.points.isEmpty { model.finishDrawing(mark) }
        draft = nil
        needsDisplay = true
    }
    private func discardText() {
        let field = textField
        textField = nil
        field?.delegate = nil
        field?.removeFromSuperview()
        draft = nil
    }
    private func finishText() {
        guard let field = textField, var mark = draft else { return }
        mark.text = (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        discardText()
        if !mark.text.isEmpty {
            if editOrigin != nil { model.replace(mark) } else { model.finishDrawing(mark) }
        }
        editOrigin = nil
        needsDisplay = true
    }
    func controlTextDidEndEditing(_ notification: Notification) { finishText() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if command == #selector(NSResponder.cancelOperation(_:)) {
            discardText(); window?.makeFirstResponder(self); return true
        }
        if command == #selector(NSResponder.insertNewline(_:)) {
            finishText(); window?.makeFirstResponder(self); return true
        }
        return false
    }

    @objc func copy(_ sender: Any?) { model.copyForUser(to:board,onCopy:onCopy) }
    override func keyDown(with event: NSEvent) {
        if textField == nil && event.modifierFlags.intersection([.control,.command,.option]).isEmpty &&
            ["[","]"].contains(event.charactersIgnoringModifiers ?? "") {
            let increase = event.charactersIgnoringModifiers == "]"
            if model.tool == .select && model.selected != nil { model.resizeSelection(by:increase ? 1.125 : 1/1.125) }
            else { model.stepWeight(increase ? 1 : -1) }
            return
        }
        if textField == nil && event.keyCode == 51 && model.tool == .select { model.removeSelected(); return }
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let key = event.charactersIgnoringModifiers?.uppercased(),
           let tool = AnnotationTool.allCases.first(where: { $0.shortcut == key }) {
            model.chooseTool(tool)
        } else { super.keyDown(with: event) }
    }
}

struct AnnotationCanvas: NSViewRepresentable {
    @ObservedObject var model: AnnotationModel
    let board: NSPasteboard
    let focusRequest: UUID?
    let onCopy: () -> Void
    var inset: CGFloat = 12
    func makeNSView(context: Context) -> MarkCanvas {
        let canvas = MarkCanvas()
        canvas.identifier = NSUserInterfaceItemIdentifier("annotation-canvas")
        canvas.setAccessibilityLabel("截图标注画布")
        return canvas
    }
    final class Coordinator { var focusRequest: UUID? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func updateNSView(_ view: MarkCanvas, context: Context) {
        view.canvasInset = inset
        view.model = model
        view.board = board
        view.onCopy = onCopy
        view.refresh()
        if focusRequest != nil && context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            if view.window?.isKeyWindow == true { view.window?.makeFirstResponder(view) }
        }
    }
}

struct AnnotationPanel: View {
    @ObservedObject var model: AnnotationModel
    let capture: () -> Void
    var onCopy: () -> Void = {}
    var board: NSPasteboard = .general
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if model.image == nil {
            VStack(spacing:16) {
                Image(systemName:"viewfinder").font(.system(size:32,weight:.light)).foregroundStyle(.tint)
                Text("截取画面，在这里标注").font(.headline)
                HStack(spacing:8) {
                    Button("开始截图",action:capture).buttonStyle(GlidePrimaryStyle())
                    Menu("打开…") {
                        Button("图片…") { model.openImage() }
                        Button("标注工程…") { model.openProject() }
                    }.fixedSize()
                }
                if !model.message.isEmpty { Text(model.message).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth:.infinity,minHeight:160,maxHeight:.infinity)
            .background(GlideStyle.surface,in:RoundedRectangle(cornerRadius:7))
            .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(.quaternary))
        } else {
            GeometryReader { geometry in
                editor(width:geometry.size.width)
            }
            .frame(minHeight:200)
            .background(GlideStyle.surface)
            .clipShape(RoundedRectangle(cornerRadius:7))
            .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(.quaternary))
        }
    }

    private func editor(width: CGFloat) -> some View {
            VStack(alignment:.leading,spacing:0) {
                VStack(alignment:.leading,spacing:3) {
                    HStack(spacing:6) {
                        tools
                        if width >= 674 {
                            Divider().frame(height:16)
                            MarkStyleBar(model:model)
                        }
                        Spacer(minLength:2)
                        undoButtons
                    }
                    if width < 674 { MarkStyleBar(model:model) }
                }
                .disabled(model.isExporting)
                .animation(reduceMotion ? nil : .easeOut(duration:0.10),value:model.tool)
                .padding(.horizontal,8).padding(.vertical,5)
                Divider()
                AnnotationCanvas(model:model,board:board,focusRequest:model.focusRequest,onCopy:onCopy)
                    .frame(maxWidth:.infinity,minHeight:82,maxHeight:.infinity)
                    .background(GlideStyle.sidebar)
                Divider()
                VStack(spacing:7) {
                    statusLine
                    HStack(spacing:6) {
                        ViewThatFits(in:.horizontal) {
                            HStack(spacing:6) { documentMenu; outputMenu.disabled(model.scanningPrivacy) }.fixedSize()
                            HStack(spacing:4) { documentMenu; outputMenu.disabled(model.scanningPrivacy) }.labelStyle(.iconOnly).fixedSize()
                        }
                        Spacer(minLength:0)
                        dragHandle.disabled(model.scanningPrivacy)
                        Button { model.save() } label: { Image(systemName:"square.and.arrow.down") }
                            .accessibilityLabel("保存 PNG…").help("保存 PNG…（⌘S）")
                            .disabled(model.isExporting || model.scanningPrivacy).keyboardShortcut("s",modifiers:.command)
                        DualSaveControl(model:model,board:board,onCopy:onCopy)
                        Button(model.hasCover ? "确认遮挡并复制" : "复制并返回") {
                            model.copyForUser(to:board,onCopy:onCopy)
                        }
                        .disabled(model.isExporting || model.scanningPrivacy)
                        .keyboardShortcut(.return,modifiers:.command)
                        .buttonStyle(GlidePrimaryStyle())
                        .help("复制当前画面并返回目标应用（⌘↩）")
                    }
                }.padding(.horizontal,10).padding(.vertical,8)
            }
    }

    private var tools: some View {
        HStack(spacing:2) {
            ForEach(AnnotationTool.allCases,id:\.self) { tool in
                Button { model.chooseTool(tool) } label: {
                    Image(systemName:tool.symbol)
                        .font(.system(size:14,weight:.medium))
                        .frame(width:24,height:27)
                        .foregroundStyle(model.tool == tool ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .background {
                            if model.tool == tool { RoundedRectangle(cornerRadius:6).fill(.tint.opacity(0.15)) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(GlideRowStyle()).help(tool.rawValue+"（"+tool.shortcut+"）")
                .accessibilityLabel(tool.rawValue).accessibilityAddTraits(model.tool == tool ? .isSelected : [])
            }
            Button { model.suggestPrivacyBlocks() } label: {
                Image(systemName:"eye.slash").frame(width:26,height:27)
            }.disabled(model.scanningPrivacy).buttonStyle(GlideRowStyle())
                .help("智能遮挡 · 识别邮箱、手机号与密钥，添加可撤销的实心遮挡").accessibilityLabel("智能遮挡")
        }
    }

    private var undoButtons: some View {
        HStack(spacing:3) {
            Button {
                model.undo(); model.focusRequest = UUID()
            } label: { Image(systemName:"arrow.uturn.backward").frame(width:22,height:25) }
            .buttonStyle(.plain).keyboardShortcut("z",modifiers:.command)
            .help("撤销（⌘Z）").accessibilityLabel("撤销").disabled(!model.canUndo)
            Button {
                model.redo(); model.focusRequest = UUID()
            } label: { Image(systemName:"arrow.uturn.forward").frame(width:22,height:25) }
            .buttonStyle(.plain).keyboardShortcut("z",modifiers:[.command,.shift])
            .help("重做（⇧⌘Z）").accessibilityLabel("重做").disabled(model.redoStack.isEmpty)
        }
    }

    @ViewBuilder private var statusLine: some View {
        if model.scanningPrivacy {
            HStack(spacing:7) {
                ProgressView().controlSize(.small)
                Text(model.message).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("取消识别  Esc") { model.stopPrivacyScan() }.buttonStyle(.borderless).font(.caption).help("取消识别，保留当前画面")
            }
        } else if let status = model.exportStatus {
            HStack(spacing:6) {
                ProgressView().controlSize(.mini)
                Text(status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("取消") { model.cancelExport() }.buttonStyle(.borderless).font(.caption)
            }
        } else { HStack(spacing:5) {
            Image(systemName:model.hasCover ? "checkmark.shield" : model.tool.symbol)
                .font(.system(size:10,weight:.semibold))
            let note = !model.message.isEmpty ? model.message :
                model.hasCover ? "检查遮挡范围。PNG 和识字使用当前画面，工程内含原图。" : model.tool.gestureHint
            Text(note).lineLimit(2).frame(idealWidth:220,maxWidth:.infinity,alignment:.leading).help(note)
            Spacer(minLength:6)
            Text("\(Int(model.renderedSize.width)) × \(Int(model.renderedSize.height)) px")
                .monospacedDigit().fixedSize().help("导出 PNG 的像素尺寸")
        }.font(.caption).foregroundStyle(.secondary) }
    }

    private var documentMenu: some View {
        Menu {
            Button("重新截图",action:capture)
            Button("打开图片…") { model.openImage() }
            Button("打开标注工程…") { model.openProject() }
            Button("保存可编辑工程…") { model.saveProject() }.disabled(model.scanningPrivacy)
            Divider()
            Button("智能遮挡敏感文字") { model.suggestPrivacyBlocks() }.disabled(model.scanningPrivacy)
            Button("顺时针旋转 90°") { model.rotateClockwise() }
            if model.selected != nil {
                Button("放大所选标注　]") { model.resizeSelection(by:1.125) }
                Button("缩小所选标注　[") { model.resizeSelection(by:1/1.125) }
            }
        } label: { Label("图像",systemImage:"photo") }
        .menuStyle(.borderlessButton).fixedSize().help("打开图片、管理工程或调整画面")
    }
    private var outputMenu: some View {
        Menu {
            Button("贴到屏幕") { model.useRendered(model.onPin) }
            Button("识别图中文字") { model.useRendered(model.onOCR,protecting:board) }
            Button("送去图片转换") { model.useRendered(model.onConvert) }
        } label: { Label("发送到",systemImage:"square.and.arrow.up") }
        .menuStyle(.borderlessButton).fixedSize().help("使用当前画布的扁平 PNG")
    }

    private var dragHandle: some View {
        Image(systemName:"rectangle.on.rectangle")
            .foregroundStyle(.secondary)
            .frame(width:26,height:24)
            .contentShape(Rectangle()).help("拖出当前 PNG")
            .accessibilityLabel("拖出标注图片")
            .onDrag { model.dragProvider() }
    }
}
