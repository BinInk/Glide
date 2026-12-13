import AppKit
import SwiftUI
import Carbon
import UniformTypeIdentifiers

struct ScreenshotResult: Identifiable {
    let id: UUID
    var date: Date
    let png: Data
    var thumbnail: NSImage?
    var savedFile: ShelfEntry?
    var pixels: CGSize = .zero
    var dimensions: String {
        pixels.width > 0 ? "\(Int(pixels.width)) × \(Int(pixels.height))" : "PNG"
    }
    init(_ png: Data, id: UUID = UUID(), date: Date = Date()) {
        self.id = id
        self.date = date
        self.png = png
        thumbnail = nil
    }
    static func makeThumbnail(_ png: Data) -> (CGImage, CGSize)? {
        guard let src = CGImageSourceCreateWithData(png as CFData,nil) else { return nil }
        let opts: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                    kCGImageSourceShouldCacheImmediately:true,kCGImageSourceThumbnailMaxPixelSize:160]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (image, CGSize(width:width,height:height))
    }
    func dragProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = "截图.png"
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            completion(png, nil)
            return nil
        }
        return provider
    }
}

final class ScreenshotPin: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private let picture = NSImageView()
    private var imageSize = CGSize.zero
    private var scale: CGFloat = 1
    private var chord: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var observer: NSObjectProtocol?
    var receipt: (String) -> Void = { _ in }
    var isVisible: Bool { panel?.isVisible == true }
    var isPassingClicks: Bool { panel?.ignoresMouseEvents == true }

    func show(_ png: Data) {
        guard let image = NSImage(data: png) else { return }
        if panel == nil {
            let p = NSPanel(contentRect: CGRect(x: 0,y: 0,width: 350,height: 260), styleMask: [.titled,.closable,.resizable,.utilityWindow], backing: .buffered, defer: false)
            p.title = "贴图"
            p.level = .floating
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
            p.isReleasedWhenClosed = false
            p.delegate = self
            picture.imageScaling = .scaleProportionallyUpOrDown
            picture.setAccessibilityLabel("置顶截图")
            p.contentView = picture
            let control = NSPopUpButton(frame: CGRect(x:0,y:0,width:85,height:24), pullsDown:true)
            control.addItems(withTitles: ["贴图操作","50% 大小","100% 大小","150% 大小","50% 透明度","75% 透明度","完全不透明","鼠标穿透（⌃⌥⇧P 恢复）","关闭贴图"])
            control.target = self
            control.action = #selector(changed(_:))
            let accessory = NSTitlebarAccessoryViewController()
            accessory.layoutAttribute = .right
            accessory.view = control
            p.addTitlebarAccessoryViewController(accessory)
            panel = p
            observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object:nil, queue:.main) { [weak self] _ in self?.rescue() }
        }
        stopPassing()
        imageSize = image.size
        picture.image = image
        scale = 1
        resize()
        panel?.center()
        NSApp.unhide(nil)
        panel?.orderFrontRegardless()
    }

    @objc private func changed(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 1...3: scale = [0.5,1,1.5][sender.indexOfSelectedItem-1]; resize()
        case 4...6: panel?.alphaValue = [0.5,0.75,1][sender.indexOfSelectedItem-4]
        case 7: startPassing()
        case 8: panel?.close()
        default: break
        }
    }

    private func resize() {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        let frame = screen.visibleFrame.insetBy(dx:10,dy:20)
        let factor = min(scale, frame.width/max(1,imageSize.width), max(1,frame.height-35)/max(1,imageSize.height))
        panel.setContentSize(CGSize(width:max(110,imageSize.width*factor),height:max(40,imageSize.height*factor)))
        rescue()
    }

    private func rescue() {
        guard let panel, let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(panel.frame) }) ?? NSScreen.main else { return }
        var f = panel.frame
        let area = screen.visibleFrame
        f.size.width = min(f.width,area.width); f.size.height = min(f.height,area.height)
        f.origin.x = min(max(f.minX,area.minX),area.maxX-f.width)
        f.origin.y = min(max(f.minY,area.minY),area.maxY-f.height)
        panel.setFrame(f, display:true)
    }

    private func startPassing() {
        guard chord == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, info in
            guard let event, let info else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == 0x50494E53, id.id == 1 else { return OSStatus(eventNotHandledErr) }
            Unmanaged<ScreenshotPin>.fromOpaque(info).takeUnretainedValue().restoreInteraction()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr, RegisterEventHotKey(UInt32(kVK_ANSI_P),UInt32(controlKey|optionKey|shiftKey), EventHotKeyID(signature:0x50494E53,id:1), GetApplicationEventTarget(),UInt32(kEventHotKeyExclusive),&chord) == noErr else {
            stopPassing(); receipt("恢复快捷键已被占用，本次贴图保持可点击。"); return
        }
        panel?.ignoresMouseEvents = true
        receipt("贴图已穿透，按 ⌃⌥⇧P 恢复。")
    }

    private func stopPassing() {
        panel?.ignoresMouseEvents = false
        if let chord { UnregisterEventHotKey(chord); self.chord = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
    func restoreInteraction() { stopPassing(); rescue(); panel?.orderFrontRegardless() }
    func close() { panel?.close() }
    func windowWillClose(_ notification: Notification) { stopPassing() }
    deinit {
        stopPassing()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}

final class ScreenshotSession: ObservableObject {
    @Published var scope = CaptureScope.interactive
    @Published var delay = 0
    @Published var lastRegion: ScreenRegion?
    @Published private(set) var recent: [ScreenshotResult] = []
    @Published var chosen: UUID?
    @Published var reviewingExports = false
    fileprivate var reviewedCanvasRevision: UUID?
    private(set) var generation = UUID()
    let picker = RegionPicker()
    let composer = ScreenshotComposer()
    let scroller = ScrollingCapture()
    let pin = ScreenshotPin()
    private var directory: URL?
    let archive: ScreenshotArchive
    private let preferences: UserDefaults
    @Published private(set) var persist: Bool
    @Published private(set) var days: Int
    @Published private(set) var archiveMessage = ""
    private var cleanupTimer: Timer?

    init(preferences: UserDefaults = .standard, folder: URL? = nil) {
        self.preferences = preferences
        archive = ScreenshotArchive(folder:folder ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("MacKit/Screenshots"))
        persist = preferences.bool(forKey:"saveRecentScreenshots")
        days = max(1,min(30,preferences.object(forKey:"recentScreenshotDays") as? Int ?? 7))
        archive.failure = { [weak self] message in self?.archiveMessage = "本地图库：" + message }
        if persist {
            do {
                recent = try archive.read(days:days).map { ScreenshotResult($0.1,id:$0.0.id,date:$0.0.date) }
                chosen = recent.first?.id
                recent.forEach(scheduleThumbnail)
            } catch { archiveMessage = "本地图库读取失败。" + error.localizedDescription }
            scheduleCleanup()
        }
    }

    private func scheduleCleanup() {
        cleanupTimer?.invalidate()
        cleanupTimer = nil
        guard persist else { return }
        let t = Timer(timeInterval:60,repeats:true) { [weak self] _ in self?.expire() }
        RunLoop.main.add(t,forMode:.common)
        cleanupTimer = t
    }

    private func expire() {
        let cutoff = Date().addingTimeInterval(-Double(days)*86400)
        recent.removeAll { $0.date < cutoff }
        if !recent.contains(where: { $0.id == chosen }) { chosen = recent.first?.id }
        archive.pruneLater(days:days)
    }
    func setPersistence(_ enabled: Bool) {
        persist = enabled
        preferences.set(enabled,forKey:"saveRecentScreenshots")
        if !enabled { archive.clear() }
        archiveMessage = enabled ? "从下一张起保留导出的画面。最多 8 张、共 48 MB。" : "已关闭本地图库并移除已保存的截图。"
        scheduleCleanup()
    }
    func setRetention(_ value: Int) {
        days = max(1,min(30,value))
        preferences.set(days,forKey:"recentScreenshotDays")
        if persist { expire() }
    }
    func removeSelected() {
        guard let id = selected?.id else { return }
        invalidateOCR()
        recent.removeAll { $0.id == id }
        if persist { archive.remove(id) }
        chosen = recent.first?.id
    }

    var selected: ScreenshotResult? { recent.first(where: { $0.id == chosen }) ?? recent.first }
    func invalidateOCR() { generation = UUID() }

    private static let thumbnails = DispatchQueue(label:"Glide.screenshot.thumbnails",qos:.utility)
    private func scheduleThumbnail(_ entry: ScreenshotResult) {
        Self.thumbnails.async { [weak self] in
            guard let (image, pixels) = ScreenshotResult.makeThumbnail(entry.png) else { return }
            DispatchQueue.main.async {
                guard let self, let i = self.recent.firstIndex(where:{ $0.id == entry.id }) else { return }
                var updated = self.recent[i]
                updated.thumbnail = NSImage(cgImage:image,size:.zero)
                updated.pixels = pixels
                self.recent[i] = updated
            }
        }
    }
    func prepareConversionFile(_ data: Data, completion: @escaping (Result<URL,Error>) -> Void) {
        Self.thumbnails.async {
            let result = Result { try self.temporaryFile(for:data) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func linkFile(_ file: ShelfEntry) {
        guard let i = recent.firstIndex(where: { $0.id == chosen }) else { return }
        recent[i].savedFile = file
    }

    func remember(_ data: Data) {
        invalidateOCR()
        if let i = recent.firstIndex(where: { $0.png == data }) {
            var item = recent.remove(at: i)
            item.date = Date()
            recent.insert(item, at: 0)
        } else {
            let fresh = ScreenshotResult(data)
            recent.insert(fresh,at:0)
            scheduleThumbnail(fresh)
        }
        while recent.count > 1 && (recent.count > 8 || recent.reduce(0, { $0 + $1.png.count }) > 48*1024*1024) { recent.removeLast() }
        chosen = recent.first?.id
        if persist, let item = recent.first { archive.write(id:item.id,png:item.png,days:days) }
    }
    func clear() {
        invalidateOCR(); recent = []; chosen = nil
        if persist { archive.clear() }
    }

    private func temporaryFile(for data: Data) throws -> URL {
        if directory == nil {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MacKitShot-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions:0o700])
            directory = dir
        }
        let file = directory!.appendingPathComponent("截图-" + UUID().uuidString + ".png")
        try data.write(to:file,options:.withoutOverwriting)
        return file
    }
    deinit { cleanupTimer?.invalidate(); if let directory { try? FileManager.default.removeItem(at: directory) } }
}

extension Workbench {
    func openScreenshotResult(_ id: UUID) {
        guard shots.recent.contains(where:{ $0.id == id }) else { return }
        show(.shots)
        shots.chosen = id
        shots.reviewedCanvasRevision = annotation.canvasRevision
        shots.reviewingExports = true
    }
}

struct CaptureOptions: View {
    @ObservedObject var shots: ScreenshotSession
    let bench: Workbench
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:13) {
                Menu {
                    Picker("截图范围",selection:$shots.scope) {
                        ForEach(CaptureScope.allCases,id:\.self) { scope in
                            Text(scope.rawValue).tag(scope).disabled(scope == .repeatRegion && shots.lastRegion?.argument == nil)
                        }
                    }.pickerStyle(.inline)
                } label: { Label(shots.scope.rawValue,systemImage:"viewfinder") }
                .menuStyle(.borderlessButton).fixedSize().help("选择截图范围")
                Divider().frame(height:13)
                Menu {
                    Picker("截图延迟",selection:$shots.delay) {
                        ForEach([0,3,5,10],id:\.self) { seconds in
                            Text(seconds == 0 ? "立即" : "\(seconds) 秒").tag(seconds)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Label(shots.delay == 0 ? "无延迟" : "\(shots.delay) 秒",systemImage:"timer")
                }.menuStyle(.borderlessButton).fixedSize().help("设置截图前的等待时间")
                Spacer(minLength:4)
                Button { bench.annotateClipboardImage() } label: {
                    Label("粘贴图片",systemImage:"clipboard")
                }.buttonStyle(.plain).help("标注剪贴板图片，无需 Glide 录屏权限。可先用 ⌃⇧⌘4 截图。")
                Button { bench.capture(.annotate) } label: {
                    Label("开始截图",systemImage:"camera.viewfinder")
                }
                .buttonStyle(GlidePrimaryStyle())
                .help("按当前范围截取新画面并标注")
                Menu {
                    Button("截图直接复制") { bench.capture(.copy) }
                    Button("截图存为 PNG…") { bench.capture(.save) }
                    Button("屏幕取词　"+bench.shortcuts.title(.ocr)) { bench.capture(.recognize) }
                    Divider()
                    Button("滚动截图…") { shots.scroller.begin(bench) }
                    Button("拼接图片…") { shots.composer.present() }
                    Divider()
                    Menu("本地图库") {
                        Button(shots.persist ? "关闭并清除本地图库" : "从下一张起保留历史截图") { shots.setPersistence(!shots.persist) }
                        if shots.persist {
                            ForEach([1,7,30],id:\.self) { days in
                                Button { shots.setRetention(days) } label: {
                                    Label("保留 \(days) 天",systemImage:days == shots.days ? "checkmark" : "clock")
                                }
                            }
                        }
                    }
                } label: { Label("截取选项",systemImage:"ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
            }.font(.callout)
            if let progress = bench.screenshotSave {
                HStack(spacing:6) {
                    ProgressView().controlSize(.mini)
                    Text("正在保存截图").font(.caption).foregroundStyle(.secondary)
                    Button("取消") { progress.cancel() }.buttonStyle(.borderless)
                }
            } else if !shots.archiveMessage.isEmpty { Text(shots.archiveMessage).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct ScreenshotResultRow: View {
    @ObservedObject var shots: ScreenshotSession
    @ObservedObject var annotation: AnnotationModel
    let bench: Workbench
    var body: some View {
        if let result = shots.selected {
            if annotation.image != nil {
                DisclosureGroup(isExpanded:Binding(get:{ shots.reviewingExports },set:{ expanded in
                    shots.reviewedCanvasRevision = expanded ? annotation.canvasRevision : nil
                    shots.reviewingExports = expanded
                })) {
                    exportedRow(result)
                } label: {
                    Label("已导出 · \(shots.recent.count) 张",systemImage:"photo.stack")
                        .font(.callout)
                    if annotation.hasUnexportedChanges { Text("当前画布待导出").font(.caption).foregroundStyle(.secondary) }
                }.onChange(of:annotation.canvasRevision) { _,revision in
                    if shots.reviewedCanvasRevision != revision { shots.reviewingExports = false }
                }
            } else { exportedRow(result) }
        }
    }

    private func exportedRow(_ result: ScreenshotResult) -> some View {
            HStack(spacing:9) {
                Group {
                    if let thumb = result.thumbnail { Image(nsImage:thumb).resizable().scaledToFit() }
                    else { Image(systemName:"photo") }
                }
                .frame(width:52,height:32).clipShape(RoundedRectangle(cornerRadius:4)).onDrag { result.dragProvider() }
                .help("拖到支持图片的应用")
                Picker("最近截图",selection:$shots.chosen) {
                    ForEach(Array(shots.recent.enumerated()),id:\.element.id) { index,item in
                        Text((index == 0 ? "最新 · " : "") + item.date.formatted(date:.omitted,time:.standard)).tag(Optional(item.id))
                    }
                }.labelsHidden().fixedSize().accessibilityLabel("最近截图")
                Button("复制此图") {
                    bench.copyScreenshot(id: result.id)
                }
                Button("贴图") { shots.pin.show(result.png) }
                Menu("更多") {
                    ForEach(ScreenshotFlow.allCases,id: \.self) { action in
                        Button(action.rawValue + "…") { bench.workflow.prepare(result.png, as:action) }
                    }
                    Divider()
                    Button("在导出图上标注") { bench.editScreenshot(result.id) }
                    Button("保存 PNG…") { bench.saveScreenshot(result.png) }
                    Button("识别图中文字") { bench.recognizeScreenshot(result.png) }
                    Button("送去图片转换") { bench.convertScreenshot(result.png) }
                    Button("加入拼接器") {
                        do { try shots.composer.add(result.png,label:"截图 " + String(shots.composer.pieces.count + 1)); shots.composer.present() }
                        catch { bench.status = error.localizedDescription }
                    }
                    Button("找回贴图") { shots.pin.restoreInteraction() }.disabled(!shots.pin.isVisible)
                    Divider()
                    Button("移除这一张") { shots.removeSelected() }
                    Button("清空全部截图结果") { shots.clear() }
                }.fixedSize()
                Spacer()
            }.padding(.vertical,5)
    }
}
