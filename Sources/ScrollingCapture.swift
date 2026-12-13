import AppKit
import Carbon
import ScreenCaptureKit

/// A pause to read the page should not immediately interrupt capture.
struct ScrollSampling {
    var lastChange: TimeInterval
    func expired(now: TimeInterval) -> Bool { now-lastChange >= 90 }
}

struct ScrollFocus {
    let target: pid_t
    let manual: Bool
    private var allowedFront: pid_t?
    init(target: pid_t, front: pid_t?, trusted: Bool) {
        self.target = target
        manual = !trusted || front != target
        allowedFront = front
    }
    // macOS lets the user scroll a visible background window. Until it gains
    // focus we allow only the initial foreground app, and never post events.
    mutating func permits(_ front: pid_t?) -> Bool {
        if front == target { allowedFront = target; return true }
        return manual && front == allowedFront
    }
}

/// The operation binds to the visible target under the selected rectangle. It never scrolls a newly focused app.
final class ScrollingCapture {
    private var token = UUID()
    private var chord: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var terminate: (() -> Void)?
    private var captureTask: Task<Void,Never>?
    private var stream: SCStream?
    private var feed: LiveScrollFeed?
    private var monitor: Timer?
    private var review: ScreenshotComposer?
    private(set) var running = false
    private(set) var picking = false

    func cancel() {
        terminate?()
    }

    func begin(_ bench: Workbench, region selectedRegion: ScreenRegion? = nil) {
        guard !running, !picking, !bench.busy else { return }
        guard bench.screenAccessCheck() else {
            bench.waitForScrollPermission()
            return
        }
        bench.cancelPendingCapture()
        bench.busy = true
        if let region = selectedRegion, let rectangle = region.captureRect(), rectangle.width >= 50, rectangle.height >= 80 {
            bench.dismiss()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.16) { self.run(bench,region:region,rect:rectangle) }
            return
        }
        if selectedRegion != nil { bench.busy = false; bench.report("滚动截图区域太小，请重新框选。"); return }
        picking = true
        bench.dismiss()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { [self] in
            bench.shots.picker.present { [self] region in
                picking = false
                guard let region, let rectangle = region.captureRect(), rectangle.width >= 50, rectangle.height >= 80 else {
                    bench.busy = false; bench.show(.shots); bench.status = "已取消，或选区太小。"; return
                }
                bench.dismiss()
                DispatchQueue.main.asyncAfter(deadline:.now()+0.16) { self.run(bench,region:region,rect:rectangle) }
            }
        }
    }

    private static func visibleTarget(in area: CGRect) -> (pid_t, CGWindowID)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { return nil }
        for row in list {
            guard (row[kCGWindowLayer as String] as? Int) == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let dict = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation:dict as CFDictionary), rect.intersects(area),
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            guard rect.contains(area) else { return nil }
            return (pid,id)
        }
        return nil
    }

    private func run(_ bench: Workbench, region: ScreenRegion, rect: CGRect) {
        let center = CGPoint(x:rect.midX,y:rect.midY)
        guard let target = Self.visibleTarget(in:rect), target.0 != ProcessInfo.processInfo.processIdentifier else {
            bench.busy = false; bench.show(.shots); bench.status = "请在同一个窗口内框选完整可见的正文，避开遮挡。"; return
        }
        func front() -> pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        // Manual first, even if AX happens to be available. Only the explicit
        // Automatic button enables injected scrolls, with per-event revalidation.
        var focus = ScrollFocus(target:target.0,front:front(),trusted:false)
        let preview = ScrollPreview()
        let state = preview.state
        var last = ScrollAssembly()
        var idle = ScrollSampling(lastChange:ProcessInfo.processInfo.systemUptime)
        var nextAuto = 0.0
        var previousHeight = 0
        running = true
        token = UUID()
        let session = token
        enum End { case done, discard, adjust(String) }
        func showReview(_ note:String) {
            let composer = ScreenshotComposer()
            composer.onExport = bench.shots.composer.onExport
            composer.loadSession(last.pieces,note:note)
            self.review = composer
            bench.show(.shots)
            bench.status = note
            composer.present()
        }
        func finish(_ end:End) {
            guard self.token == session else { return }
            self.token = UUID()
            self.stopKey()
            self.monitor?.invalidate(); self.monitor = nil
            self.captureTask?.cancel(); self.captureTask = nil
            if let stream = self.stream {
                stream.stopCapture { _ in }
                self.stream = nil
            }
            self.feed = nil
            self.running = false
            self.terminate = nil
            if case .done = end, !last.pieces.isEmpty {
                state.finishing = true
                let frames = last.pieces
                Task { @MainActor in
                    let result = await Task.detached(priority:.userInitiated) {
                        Result { try ScreenshotComposer.png(frames,style:.plain) }
                    }.value
                    preview.close()
                    bench.busy = false
                    switch result {
                    case .success(let png):
                        if bench.shots.composer.onExport(png) {
                            bench.status = "长图已生成，可以继续标注。"
                        } else { showReview("已保留长图，可继续调整或重新生成。") }
                    case .failure(let error): showReview(error.localizedDescription)
                    }
                }
                return
            }
            preview.close()
            bench.busy = false
            if case .adjust(let message) = end {
                if last.pieces.isEmpty {
                    bench.show(.shots); bench.status = message
                } else { showReview(message) }
            } else { bench.status = "已取消滚动截图。" }
        }
        func sameTarget() -> Bool {
            guard self.token == session, region.captureRect() == rect,
                  let current = Self.visibleTarget(in:rect), current.0 == target.0, current.1 == target.1,
                  focus.permits(front()) else { return false }
            return true
        }
        func changed() {
            finish(.adjust(last.pieces.isEmpty ? "窗口已变化，请重新框选。" : "窗口已变化，已保留预览中的长图。"))
        }
        state.done = { finish(.done) }
        state.cancel = { finish(.discard) }
        state.adjust = { finish(.adjust("调整上下裁切后即可生成长图。")) }
        state.toggleAuto = {
            guard sameTarget() else { changed(); return }
            state.automatic = !state.automatic && front() == target.0 && AXIsProcessTrusted()
            previousHeight = 0
            nextAuto = 0
        }
        terminate = { finish(.done) }
        if !bindStopKey() { stopKey() } // The preview still offers Finish and Cancel.
        guard preview.present(region) else { changed(); return }

        let output = LiveScrollFeed { change in
            guard self.token == session else { return }
            guard sameTarget() else { changed(); return }
            switch change {
            case .advanced(let assembly,let image):
                last = assembly
                idle.lastChange = ProcessInfo.processInfo.systemUptime
                state.show(assembly,image:image)
            case .overlap(let aligned):
                state.needsOverlap = !aligned
                if !aligned { state.automatic = false }
            case .stopped(let message): finish(.adjust(message))
            }
        }
        feed = output
        monitor = Timer.scheduledTimer(withTimeInterval:0.20,repeats:true) { _ in
            guard self.token == session else { return }
            guard sameTarget() else { changed(); return }
            let now = ProcessInfo.processInfo.systemUptime
            if last.pieces.isEmpty, now-idle.lastChange > 5 {
                finish(.adjust("没有收到画面，请重新框选可见正文。")); return
            }
            if idle.expired(now:now) {
                finish(.adjust("已暂停 90 秒，长图已保留。")); return
            }
            let allowed = front() == target.0 && AXIsProcessTrusted()
            if state.canAuto != allowed { state.canAuto = allowed }
            guard state.automatic, !last.pieces.isEmpty, now >= nextAuto else { return }
            guard allowed, previousHeight != last.height, !state.needsOverlap,
                  let wheel = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,
                                      wheel1:-Int32(rect.height*0.46),wheel2:0,wheel3:0) else {
                state.automatic = false; return
            }
            previousHeight = last.height
            nextAuto = now+0.65
            wheel.location = center
            wheel.post(tap:.cghidEventTap)
        }
        captureTask = Task { @MainActor [self] in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
                guard let display = content.displays.first(where:{ $0.displayID == region.displayID }),
                      let window = content.windows.first(where:{ $0.windowID == target.1 && $0.owningApplication?.processID == target.0 }),
                      sameTarget() else { changed(); return }
                // Window-only allowlist excludes the guide and live preview,
                // even on narrow screens where the HUD overlaps the selection.
                let filter = SCContentFilter(display:display,including:[window])
                let config = SCStreamConfiguration()
                config.sourceRect = rect.offsetBy(dx:-display.frame.minX,dy:-display.frame.minY)
                let scale = CGFloat(filter.pointPixelScale)
                config.width = max(1,Int((rect.width*scale).rounded()))
                config.height = max(1,Int((rect.height*scale).rounded()))
                config.minimumFrameInterval = CMTime(value:1,timescale:20)
                config.queueDepth = 4
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.colorSpaceName = CGColorSpace.sRGB
                config.capturesAudio = false
                config.showsCursor = false
                let stream = SCStream(filter:filter,configuration:config,delegate:output)
                try stream.addStreamOutput(output,type:.screen,sampleHandlerQueue:output.queue)
                self.stream = stream
                try await stream.startCapture()
                if self.token != session { try? await stream.stopCapture() }
            } catch {
                if !Task.isCancelled { finish(.adjust("滚动截图已停止。"+error.localizedDescription)) }
            }
        }
    }

    private func bindStopKey() -> Bool {
        var type = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, info in
            guard let event, let info else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&id) == noErr,
                  id.signature == 0x5343524C else { return OSStatus(eventNotHandledErr) }
            Unmanaged<ScrollingCapture>.fromOpaque(info).takeUnretainedValue().cancel()
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)
        guard result == noErr else { return false }
        return RegisterEventHotKey(UInt32(kVK_ANSI_X),UInt32(controlKey|optionKey|shiftKey),EventHotKeyID(signature:0x5343524C,id:1),
                                   GetApplicationEventTarget(),UInt32(kEventHotKeyExclusive),&chord) == noErr
    }
    private func stopKey() {
        if let chord { UnregisterEventHotKey(chord); self.chord = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
    deinit { stopKey() }
}
