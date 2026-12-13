import AppKit
import Carbon
import CoreImage
import CoreMedia
import CoreText

enum RecordingShortcutCue {
    // Look only at a finite set of physical ANSI command keys and navigation keys.
    // No character data, input-method composition, event strings or typed text is read.
    static func label(key: UInt16, flags: NSEvent.ModifierFlags, secure: Bool) -> String? {
        guard !secure else { return nil }
        let nav: [UInt16: String] = [123: "←", 124: "→", 125: "↓", 126: "↑", 53: "Esc",
                                     116: "Page Up", 121: "Page Down", 115: "Home", 119: "End"]
        let commands: [UInt16: String] = [0: "A", 8: "C", 9: "V", 7: "X", 6: "Z", 1: "S", 3: "F",
                                          17: "T", 13: "W", 31: "O", 45: "N", 15: "R", 35: "P",
                                          12: "Q", 4: "H", 37: "L", 40: "K", 48: "Tab"]
        let modifiers = flags.intersection([.shift, .control, .option, .command])
        let name: String
        if let navigation = nav[key] { name = navigation }
        else if modifiers.contains(.command) || modifiers.contains(.control), let command = commands[key] { name = command }
        else { return nil }
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.compactMap { modifiers.contains($0.0) ? $0.1 : nil }.joined() + name
    }
    static func badge(_ label: String, width: Int, height: Int) -> CGImage? {
        let size = max(11, min(36, CGFloat(min(width, height)) * 0.055))
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, size, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: attrs))
        var ascent = CGFloat.zero, descent = CGFloat.zero
        let textWidth = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let badgeWidth = max(1, min(width, Int(ceil(textWidth + 1.5 * size))))
        let badgeHeight = max(1, min(height, Int(ceil(ascent + descent + 0.8 * size))))
        guard let cg = CGContext(data: nil, width: badgeWidth, height: badgeHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let r = CGRect(x: 0, y: 0, width: badgeWidth, height: badgeHeight)
        cg.setFillColor(gray: 0.08, alpha: 0.90)
        cg.addPath(CGPath(roundedRect: r, cornerWidth: size * 0.35, cornerHeight: size * 0.35, transform: nil))
        cg.fillPath()
        cg.textPosition = CGPoint(x: (CGFloat(badgeWidth) - textWidth) / 2, y: size * 0.4 + descent)
        CTLineDraw(line, cg)
        return cg.makeImage()
    }
}

final class RecordingCueRenderer {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var current: String?
    private var rendered: CIImage?
    func frame(_ input: CMSampleBuffer, label: String) throws -> CMSampleBuffer {
        guard let source = input.imageBuffer else { throw RecordingError("无法读取快捷键提示的录屏画面。") }
        let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
        if current != label || rendered == nil {
            guard let badge = RecordingShortcutCue.badge(label, width: width, height: height) else { throw RecordingError("无法绘制快捷键提示。") }
            let x = floor((CGFloat(width) - CGFloat(badge.width)) / 2)
            rendered = CIImage(cgImage: badge).transformed(by: CGAffineTransform(translationX: x, y: max(5, CGFloat(height) * 0.055)))
            current = label
        }
        var buffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs, &buffer) == noErr,
              let buffer, let rendered else { throw RecordingError("无法生成快捷键提示帧。") }
        let composed = rendered.composited(over: CIImage(cvPixelBuffer: source))
        context.render(composed, to: buffer, bounds: composed.extent, colorSpace: CVImageBufferGetColorSpace(source)?.takeUnretainedValue() ?? CGColorSpace(name: CGColorSpace.sRGB)!)
        CVBufferPropagateAttachments(source, buffer)
        var desc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &desc) == noErr, let desc else {
            throw RecordingError("无法描述快捷键提示帧。")
        }
        var timing = CMSampleTimingInfo(duration: input.duration, presentationTimeStamp: input.presentationTimeStamp, decodeTimeStamp: .invalid)
        var result: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: desc, sampleTiming: &timing, sampleBufferOut: &result) == noErr, let result else {
            throw RecordingError("无法编码快捷键提示帧。")
        }
        return result
    }
}

final class RecordingKeyMonitor {
    private var global: Any?
    private var local: Any?
    func start(_ receive: @escaping (String) -> Void) -> Bool {
        stop()
        func handle(_ event: NSEvent) {
            guard !IsSecureEventInputEnabled() else { return }
            if let label = RecordingShortcutCue.label(key: event.keyCode, flags: event.modifierFlags, secure: false) { receive(label) }
        }
        global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handle)
        local = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in handle(event); return event }
        if global == nil || local == nil { stop(); return false }
        return true
    }
    func stop() {
        if let global { NSEvent.removeMonitor(global); self.global = nil }
        if let local { NSEvent.removeMonitor(local); self.local = nil }
    }
    deinit { stop() }
}
