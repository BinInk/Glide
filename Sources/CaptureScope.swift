import SwiftUI
import AppKit
import Carbon

enum CaptureScope: String, CaseIterable {
    case interactive = "自由框选", precise = "精确选区", repeatRegion = "上次精确选区", window = "窗口", display = "当前屏幕"
}

struct ScreenRegion {
    let displayID: CGDirectDisplayID
    let localRect: CGRect
    var window: CaptureWindow? = nil

    static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    func captureRect() -> CGRect? {
        guard let screen = NSScreen.screens.first(where: { Self.displayID($0) == displayID }) else { return nil }
        let localBounds = CGRect(origin: .zero, size: screen.frame.size)
        guard localBounds.contains(localRect) else { return nil }
        let display = CGDisplayBounds(displayID)
        return Self.quartzRect(localRect, localSize: screen.frame.size, display: display)
    }

    static func quartzRect(_ rect: CGRect, localSize: CGSize, display: CGRect) -> CGRect {
        let sx = display.width/localSize.width, sy = display.height/localSize.height
        return CGRect(x: display.minX + rect.minX*sx, y: display.minY + (localSize.height-rect.maxY)*sy,
                      width: rect.width*sx, height: rect.height*sy).integral
    }

    var argument: String? {
        captureRect().map { r in "-R\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))" }
    }
}

private final class RegionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class RegionCanvas: NSView {
    var ended: (CGRect?,CaptureWindow?) -> Void = { _,_ in }
    var region: CGRect?
    private(set) var anchor: CGPoint?
    var scale: CGFloat = 1
    var quick = false
    var background: CGImage?
    private(set) var mode = QuickCaptureMode.screenshot
    private var modeBar: NSHostingView<CaptureModeHeader>?
    var onChange: (QuickCaptureMode) -> Void = { _ in }
    var targets: [CaptureTarget] = []
    private(set) var hover: CaptureTarget?
    private var pressed: CaptureTarget?
    private var dragging = false
    private var tracker: NSTrackingArea?
    private var autoSelect: Bool { quick && mode == .screenshot }
    private var hasPointer = false

    func installModes() {
        let bar = NSHostingView(rootView:header)
        let width = min(506,bounds.width)
        bar.frame = CGRect(x:bounds.midX-width/2,y:bounds.maxY-112,width:width,height:64)
        addSubview(bar)
        modeBar = bar
    }
    private var header: CaptureModeHeader {
        CaptureModeHeader(mode:mode) { [weak self] in self?.changeMode($0) }
    }
    func updateMode(_ next: QuickCaptureMode) {
        guard anchor == nil else { return }
        mode = next
        modeBar?.rootView = header
        if let window {
            track(convert(window.mouseLocationOutsideOfEventStream,from:nil))
        } else if !autoSelect { setHover(nil) }
    }
    private func changeMode(_ next: QuickCaptureMode) {
        onChange(next)
        window?.makeFirstResponder(self)
    }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker { removeTrackingArea(tracker); self.tracker = nil }
        guard quick else { return }
        let area = NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area)
        tracker = area
    }
    override func mouseEntered(with event: NSEvent) {
        guard quick, anchor == nil else { return }
        if !hasPointer { window?.makeKey(); window?.makeFirstResponder(self) }
        track(convert(event.locationInWindow,from:nil))
    }
    override func mouseMoved(with event: NSEvent) {
        track(convert(event.locationInWindow,from:nil))
    }
    override func mouseExited(with event: NSEvent) {
        guard anchor == nil else { return }
        hasPointer = false
        setHover(nil)
    }
    func track(_ point: CGPoint) {
        guard quick, anchor == nil else { return }
        hasPointer = bounds.contains(point)
        guard autoSelect, hasPointer else { setHover(nil); return }
        // Don't change the highlighted window on the way to the mode controls.
        guard hover == nil || modeBar?.frame.contains(point) != true else { return }
        setHover(CaptureTarget.at(point,in:bounds,targets:targets))
    }
    private func setHover(_ next: CaptureTarget?) {
        guard hover != next else { return }
        hover = next
        needsDisplay = true
        let label = next.map { target in
            (target.window == nil ? "当前屏幕" : "窗口") + " · " + dimensions(target.rect)
        }
        setAccessibilityLabel(label ?? "拖动框选")
    }
    private func dimensions(_ rect: CGRect) -> String {
        "\(Int((rect.width * scale).rounded())) × \(Int((rect.height * scale).rounded())) px"
    }

    override func draw(_ dirtyRect: CGRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.clear(bounds)
        if let background { cg.draw(background,in:bounds) }
        let preview = dragging ? nil : hover
        let focus = region ?? preview?.rect
        cg.setFillColor(NSColor.black.withAlphaComponent(preview == nil ? 0.24 : 0.34).cgColor)
        cg.addRect(bounds)
        if let focus { cg.addRect(focus) }
        cg.drawPath(using:.eoFill)
        if let focus, !focus.isEmpty {
            let inset = focus.insetBy(dx:1,dy:1)
            cg.setStrokeColor(NSColor.black.withAlphaComponent(0.58).cgColor)
            cg.stroke(inset,width:2)
            cg.setStrokeColor(NSColor.white.cgColor)
            cg.stroke(inset,width:1)
        }
        if let preview {
            // Mark the selection itself. Keep the dimensions clear of the mode strip.
            let caption = (preview.window == nil ? "全屏" : "窗口") + "   " + dimensions(preview.rect)
            drawBadge(caption,at:preview.rect)
            return
        }
        if quick && region == nil { return }
        let caption = region.map { dimensions($0)+"　·　" } ?? ""
        let hint = caption + (quick ? mode.rawValue : "拖动框选　方向键移动　⇧方向键调大小　回车截图　Esc 取消")
        drawBadge(hint,at:nil)
    }
    static func badgeFrame(size:CGSize, selection:CGRect, bounds:CGRect, bar:CGRect?) -> CGRect {
        let left = min(bounds.maxX-size.width-18,max(bounds.minX+18,selection.minX+12))
        let right = min(bounds.maxX-size.width-18,max(bounds.minX+18,selection.maxX-12-size.width))
        let positions = [
            CGPoint(x:left, y:selection.maxY+12),
            CGPoint(x:right,y:selection.maxY+12),
            CGPoint(x:left, y:selection.minY-12-size.height),
            CGPoint(x:right,y:selection.minY-12-size.height),
            CGPoint(x:right,y:selection.maxY-size.height-14),
            CGPoint(x:left, y:selection.maxY-size.height-14),
            CGPoint(x:left, y:selection.minY+14)
        ]
        for point in positions {
            let text = CGRect(origin:point,size:size)
            let area = text.insetBy(dx:-10,dy:-6)
            if bounds.contains(area), bar?.intersects(area) != true { return text }
        }
        return CGRect(origin:CGPoint(x:bounds.minX+18,y:bounds.minY+14),size:size)
    }
    private func drawBadge(_ caption:String, at selection:CGRect?) {
        let font = NSFont.monospacedDigitSystemFont(ofSize:selection == nil ? 13 : 11.5,weight:.medium)
        let text = NSAttributedString(string:caption,attributes:[.font:font,.foregroundColor:NSColor.white])
        let size = text.size()
        var rect = CGRect(x:bounds.midX-size.width/2,y:bounds.maxY-84,width:size.width,height:size.height)
        if let selection {
            rect = Self.badgeFrame(size:size,selection:selection,bounds:bounds,bar:modeBar?.frame)
        }
        NSColor.black.withAlphaComponent(0.82).setFill()
        NSBezierPath(roundedRect:rect.insetBy(dx:-9,dy:-5),xRadius:6,yRadius:6).fill()
        text.draw(in:rect)
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow,from:nil)
        guard !quick || modeBar?.frame.contains(p) != true else { return }
        pressed = autoSelect ? CaptureTarget.at(p,in:bounds,targets:targets) : nil
        setHover(pressed)
        anchor = p
        dragging = false
        region = nil
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let p = convert(event.locationInWindow,from:nil)
        // Small trackpad movement during a click should not create a tiny crop.
        // Once a drag starts it can never become an accidental full-screen shot.
        guard !autoSelect || dragging || hypot(p.x-anchor.x,p.y-anchor.y) >= 4 else { return }
        dragging = true
        modeBar?.isHidden = true
        pressed = nil
        setHover(nil)
        region = CGRect(x:min(anchor.x,p.x),y:min(anchor.y,p.y),width:abs(anchor.x-p.x),height:abs(anchor.y-p.y)).integral.intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard anchor != nil else { return }
        mouseDragged(with:event)
        anchor = nil
        let click = pressed
        pressed = nil
        dragging = false
        guard quick else { return }
        if let click { ended(click.rect,click.window) }
        else if let region, region.width >= 2, region.height >= 2 { ended(region,nil) }
        else {
            region = nil
            modeBar?.isHidden = false
            track(convert(event.locationInWindow,from:nil))
            needsDisplay = true
        }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) ||
           (event.modifierFlags.intersection([.command,.control,.option,.shift]) == .command && event.keyCode == UInt16(kVK_ANSI_W)) {
            ended(nil,nil); return
        }
        if quick, anchor == nil, event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty,
           let next = QuickCaptureMode.keyMode(event.charactersIgnoringModifiers) { changeMode(next); return }
        if autoSelect, anchor == nil, let hover,
           [kVK_Return,kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) {
            ended(hover.rect,hover.window)
            return
        }
        guard var r = region, r.width >= 1, r.height >= 1 else { return }
        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: ended(r,nil); return
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            let step: CGFloat = event.modifierFlags.contains(.option) ? 10 : 1
            let dx: CGFloat = Int(event.keyCode) == kVK_LeftArrow ? -step : Int(event.keyCode) == kVK_RightArrow ? step : 0
            let dy: CGFloat = Int(event.keyCode) == kVK_DownArrow ? -step : Int(event.keyCode) == kVK_UpArrow ? step : 0
            if event.modifierFlags.contains(.shift) {
                r.size.width = min(bounds.maxX-r.minX, max(1, r.width+dx))
                r.size.height = min(bounds.maxY-r.minY, max(1, r.height+dy))
            } else {
                r.origin.x = min(bounds.maxX-r.width, max(bounds.minX,r.minX+dx))
                r.origin.y = min(bounds.maxY-r.height, max(bounds.minY,r.minY+dy))
            }
            region = r
            needsDisplay = true
        default: super.keyDown(with: event)
        }
    }
}

final class RegionPicker {
    private var windows = [NSPanel]()
    private var observer: NSObjectProtocol?
    private var completion: ((ScreenRegion?) -> Void)?

    private var quickCompletion: ((ScreenRegion?, QuickCaptureMode) -> Void)?
    private var selectedMode = QuickCaptureMode.screenshot
    func presentQuick(backgrounds: [CGDirectDisplayID:FrozenDisplay] = [:], _ finish: @escaping (ScreenRegion?, QuickCaptureMode) -> Void) {
        guard windows.isEmpty else { return }
        quickCompletion = finish
        present(backgrounds:backgrounds) { [weak self] region in
            guard let self else { return }
            let callback = self.quickCompletion
            self.quickCompletion = nil
            callback?(region,self.selectedMode)
        }
    }
    func present(backgrounds: [CGDirectDisplayID:FrozenDisplay] = [:], _ finish: @escaping (ScreenRegion?) -> Void) {
        guard windows.isEmpty else { return }
        completion = finish
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.close(nil) }
        NSApp.unhide(nil)
        NSApp.activate()
        for screen in NSScreen.screens {
            guard let id = ScreenRegion.displayID(screen) else { continue }
            if !backgrounds.isEmpty, backgrounds[id]?.size != screen.frame.size { continue }
            let panel = RegionPanel(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            panel.setFrame(screen.frame, display: false)
            panel.level = .screenSaver
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let canvas = RegionCanvas(frame: CGRect(origin: .zero, size: screen.frame.size))
            canvas.scale = screen.backingScaleFactor
            canvas.background = backgrounds[id]?.image
            canvas.quick = quickCompletion != nil
            if canvas.quick {
                panel.acceptsMouseMovedEvents = true
                canvas.targets = backgrounds[id]?.targets ?? []
                canvas.onChange = { [weak self] next in
                    self?.windows.forEach { ($0.contentView as? RegionCanvas)?.updateMode(next) }
                }
                canvas.installModes()
            }
            canvas.ended = { [weak self,weak canvas] rect,window in
                self?.selectedMode = canvas?.mode ?? .screenshot
                self?.close(rect.map { ScreenRegion(displayID:id,localRect:$0,window:window) })
            }
            panel.contentView = canvas
            panel.orderFrontRegardless()
            panel.makeFirstResponder(canvas)
            let pointer = NSEvent.mouseLocation
            if screen.frame.contains(pointer) {
                panel.makeKey()
                canvas.track(panel.convertPoint(fromScreen:pointer))
            }
            windows.append(panel)
        }
        if windows.isEmpty { close(nil) }
    }
    func close(_ region: ScreenRegion?) {
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        let finish = completion
        completion = nil
        finish?(region)
    }
}
