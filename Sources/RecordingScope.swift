import AppKit
import ScreenCaptureKit

enum RecordingScope: String, CaseIterable {
    case display = "显示器", window = "窗口", region = "区域"
}

struct RecordingSelection: Equatable {
    private static let desktopBackground = CGColor(gray: 0.16, alpha: 1)
    var scope: RecordingScope
    var displayID: CGDirectDisplayID
    var windowID: CGWindowID?
    var region: CGRect?
    var regionDisplayID: CGDirectDisplayID?
    var hideDesktop = false

    func resolve(in content: SCShareableContent) throws -> (SCContentFilter, SCStreamConfiguration) {
        let filter: SCContentFilter
        let config = SCStreamConfiguration()
        if scope == .window {
            guard let window = content.windows.first(where: { $0.windowID == windowID &&
                $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier }) else {
                throw RecordingError("窗口已关闭或不可用，请重新选取。")
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
        } else {
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw RecordingError("显示器已断开，请重新选择。")
            }
            let pid = ProcessInfo.processInfo.processIdentifier
            if hideDesktop {
                let visible = content.applications.filter { $0.processID != pid && $0.bundleIdentifier != "com.apple.dock" }
                // Including application windows leaves the display desktop and Dock out of the stream.
                filter = SCContentFilter(display: display, including: visible, exceptingWindows: [])
                config.backgroundColor = Self.desktopBackground
            } else {
                let own = content.applications.filter { $0.processID == pid }
                filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            }
        }
        var points = filter.contentRect.size
        if scope == .region {
            guard regionDisplayID == displayID, let region, region.width >= 2, region.height >= 2,
                  CGRect(origin: .zero, size: points).contains(region) else {
                throw RecordingError("请在当前显示器重新框选区域。")
            }
            config.sourceRect = region
            points = region.size
        }
        let pixels = Self.pixelSize(points: points, scale: CGFloat(filter.pointPixelScale))
        config.width = Int(pixels.width)
        config.height = Int(pixels.height)
        config.scalesToFit = true
        config.preservesAspectRatio = true
        return (filter, config)
    }
    static func pixelSize(points: CGSize, scale: CGFloat) -> CGSize {
        let width = max(2, points.width * scale)
        let height = max(2, points.height * scale)
        let fit = min(1, 1920 / max(width, height))
        return CGSize(width: max(2, Int(width * fit) / 2 * 2), height: max(2, Int(height * fit) / 2 * 2))
    }
}

private final class RecordingSelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class RecorderRegionView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var selected: (CGRect?) -> Void = { _ in }
    private var origin: CGPoint?
    private var rectangle: CGRect?
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseDown(with event: NSEvent) {
        origin = convert(event.locationInWindow, from: nil)
        rectangle = nil
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let point = convert(event.locationInWindow, from: nil)
        rectangle = CGRect(x: min(origin.x, point.x), y: min(origin.y, point.y),
                           width: abs(point.x - origin.x), height: abs(point.y - origin.y)).integral.intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        if let rectangle, rectangle.width >= 2, rectangle.height >= 2 { selected(rectangle) }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { selected(nil) } else { super.keyDown(with: event) }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.4).setFill()
        let mask = NSBezierPath(rect: bounds)
        if let rectangle { mask.appendRect(rectangle); mask.windingRule = .evenOdd }
        mask.fill()
        if let rectangle {
            NSColor.white.setStroke()
            let border = NSBezierPath(rect: rectangle)
            border.lineWidth = 2
            border.stroke()
        }
        let caption = "拖动框选录制范围  ·  Esc 取消"
        caption.draw(at: CGPoint(x: 20, y: 20), withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.boldSystemFont(ofSize: 16)])
    }
}

func chooseRecordingRegion(on screen: NSScreen) -> CGRect? {
    let panel = RecordingSelectionPanel(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    panel.setFrame(screen.frame, display: true)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.level = .screenSaver
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    let view = RecorderRegionView(frame: CGRect(origin: .zero, size: screen.frame.size))
    var selection: CGRect?
    view.selected = { region in selection = region; NSApp.stopModal() }
    panel.contentView = view
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(view)
    NSApp.runModal(for: panel)
    panel.orderOut(nil)
    return selection
}
