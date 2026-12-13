import AppKit
import ScreenCaptureKit

/// Quartz window bounds are global, top-left based. The picker uses local
/// AppKit points and the frozen image may have a different pixel scale.
struct CaptureWindow: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let bounds: CGRect

    static func candidates(_ rows: [[String:Any]], excluding ownPID: pid_t) -> [Self] {
        // Preserve WindowServer's front-to-back order. Never collect titles.
        rows.compactMap { row in
            guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value, id != 0,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid > 0, pid != ownPID,
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0.05,
                  (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue != false,
                  !["Dock","Window Server","WindowManager","Control Center","SystemUIServer"].contains(row[kCGWindowOwnerName as String] as? String ?? ""),
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation:raw as CFDictionary),
                  rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite,
                  rect.width >= 36, rect.height >= 28 else { return nil }
            return Self(id:id,pid:pid,bounds:rect)
        }
    }

    static func snapshot() -> [Self] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]]
        return candidates(rows ?? [],excluding:ProcessInfo.processInfo.processIdentifier)
    }

    func localRect(display: CGRect, size: CGSize) -> CGRect? {
        let part = bounds.intersection(display)
        guard !part.isNull, !display.isEmpty, size.width > 0, size.height > 0 else { return nil }
        let sx = size.width/display.width, sy = size.height/display.height
        let rect = CGRect(x:(part.minX-display.minX)*sx,y:(display.maxY-part.maxY)*sy,
                          width:part.width*sx,height:part.height*sy)
            .intersection(CGRect(origin:.zero,size:size))
        return rect.width >= 2 && rect.height >= 2 ? rect : nil
    }

    /// Capture only the clicked window. A rectangle cut from the desktop could
    /// leak another window lying on top of it. Never substitute a screen crop.
    func png(visibleOn display: CGRect) async throws -> Data {
        let changed = DocumentToolError.message("窗口已移动或关闭，请重新截取。")
        let content = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
        guard let window = content.windows.first(where:{ $0.windowID == id && $0.owningApplication?.processID == pid }),
              window.isOnScreen, matches(window.frame) else { throw changed }
        let filter = SCContentFilter(desktopIndependentWindow:window)
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let scale = CGFloat(filter.pointPixelScale)
        let w = (bounds.width*scale).rounded(), h = (bounds.height*scale).rounded()
        guard w >= 1, h >= 1, w*h <= 100_000_000 else { throw DocumentToolError.message("窗口过大，请拖动框选需要的部分。") }
        config.width = Int(w)
        config.height = Int(h)
        let pixels = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        guard Self.snapshot().contains(where:{ $0.id == id && $0.pid == pid && matches($0.bounds) }) else { throw changed }
        // A straddling window is clipped exactly where the preview was clipped.
        let piece = bounds.intersection(display)
        let local = CGRect(x:piece.minX-bounds.minX,y:bounds.maxY-piece.maxY,width:piece.width,height:piece.height)
        let image = FrozenDisplay(displayID:0,size:bounds.size,image:pixels)
        guard let png = image.png(in:ScreenRegion(displayID:0,localRect:local)) else { throw changed }
        return png
    }

    func matches(_ other: CGRect) -> Bool {
        abs(other.minX-bounds.minX) < 1 && abs(other.minY-bounds.minY) < 1 &&
        abs(other.maxX-bounds.maxX) < 1 && abs(other.maxY-bounds.maxY) < 1
    }
}

struct CaptureTarget: Equatable {
    let rect: CGRect
    let window: CaptureWindow?
    static func targets(_ windows: [CaptureWindow], display: CGRect, size: CGSize) -> [Self] {
        windows.compactMap { window in
            window.localRect(display:display,size:size).map { CaptureTarget(rect:$0,window:window) }
        }
    }

    static func at(_ point: CGPoint, in bounds: CGRect, targets: [Self]) -> Self? {
        guard bounds.contains(point) else { return nil }
        return targets.first { $0.rect.contains(point) } ?? Self(rect:bounds,window:nil)
    }
}
