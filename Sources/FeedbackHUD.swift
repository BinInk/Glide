import AppKit

final class FeedbackHUD {
    private var toast: NSPanel?

    func show(_ message: String, avoiding region: ScreenRegion? = nil) {
        toast?.orderOut(nil)
        let screen = region.flatMap { selection in
            NSScreen.screens.first { ScreenRegion.displayID($0) == selection.displayID }
        } ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let label = NSTextField(wrappingLabelWithString: message)
        label.alignment = .center
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.maximumNumberOfLines = 3
        label.lineBreakMode = .byTruncatingTail
        let maxWidth = min(420, max(120, (screen?.visibleFrame.width ?? 500) - 60))
        let width = min(maxWidth, max(136, ceil(label.intrinsicContentSize.width) + 36))
        label.preferredMaxLayoutWidth = width - 32
        let height = max(38, ceil(label.fittingSize.height) + 18)
        let tip = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        tip.isOpaque = false
        tip.backgroundColor = .clear
        tip.level = .floating
        tip.ignoresMouseEvents = true
        tip.hidesOnDeactivate = false
        tip.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 11
        background.layer?.masksToBounds = true
        tip.contentView = background
        background.addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([label.widthAnchor.constraint(equalToConstant:width - 32), label.centerXAnchor.constraint(equalTo: background.centerXAnchor), label.centerYAnchor.constraint(equalTo: background.centerYAnchor)])
        if let screen {
            let f = screen.visibleFrame
            if let region {
                let area = region.localRect.offsetBy(dx:screen.frame.minX,dy:screen.frame.minY)
                let candidate = CaptureToolbarLayout.frame(selection:area,bounds:f,size:tip.frame.size)
                guard !candidate.intersects(area), candidate.size == tip.frame.size else { return }
                tip.setFrameOrigin(candidate.origin)
            } else { tip.setFrameOrigin(NSPoint(x:f.midX-width/2,y:f.minY+62)) }
        }
        self.toast = tip
        tip.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + (message.count > 22 ? 3.0 : 1.8)) { [weak self] in
            tip.orderOut(nil)
            if self?.toast === tip { self?.toast = nil }
        }
    }
}
