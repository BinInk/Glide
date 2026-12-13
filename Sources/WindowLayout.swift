import AppKit
import ApplicationServices
import SwiftUI

enum WindowPlacement: String, CaseIterable {
    case left = "左半屏", right = "右半屏", maximize = "填满", next = "下一显示器", restore = "恢复原位"
    func frame(initial: CGRect, screens: [CGRect]) throws -> CGRect {
        guard !screens.isEmpty else { throw DocumentToolError.message("没有可用显示器。") }
        let intersections = screens.map { screen -> CGFloat in
            let rect = initial.intersection(screen)
            return rect.isNull ? 0 : rect.width * rect.height
        }
        let index = intersections.indices.max { intersections[$0] < intersections[$1] } ?? 0
        let screen = self == .next ? screens[(index + 1) % screens.count] : screens[index]
        switch self {
        case .left, .right:
            let half = floor(screen.width / 2)
            return CGRect(x:self == .left ? screen.minX : screen.minX + half, y:screen.minY,
                          width:self == .left ? half : screen.width - half, height:screen.height)
        case .maximize: return screen
        case .restore, .next:
            let size = CGSize(width:min(initial.width,screen.width),height:min(initial.height,screen.height))
            let proposed = self == .next ? CGPoint(x:screen.midX - size.width/2, y:screen.midY - size.height/2) : initial.origin
            return CGRect(origin:CGPoint(x:min(max(proposed.x,screen.minX),screen.maxX-size.width),
                                         y:min(max(proposed.y,screen.minY),screen.maxY-size.height)), size:size)
        }
    }
}
final class WindowLayoutModel: ObservableObject {
    @Published var app: NSRunningApplication?
    @Published var message = ""
    private var originals: [(AXUIElement,CGRect)] = []
    private func attribute(_ element: AXUIElement, _ name: CFString) -> CFTypeRef? {
        var attribute: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,name,&attribute) == .success else { return nil }
        return attribute
    }
    func apply(_ placement: WindowPlacement) {
        guard let app, !app.isTerminated else { message = "请选择仍在运行的应用。"; return }
        guard AXIsProcessTrusted() else {
            message = "调整窗口需要辅助功能权限。授权后再点击所需布局。"; return
        }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target,0.3)
        guard let ref = attribute(target,kAXFocusedWindowAttribute as CFString), CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            message = "这个应用没有可调整的前台窗口。"; return
        }
        let window = ref as! AXUIElement
        var point = CGPoint.zero, size = CGSize.zero
        guard let p = attribute(window,kAXPositionAttribute as CFString), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = attribute(window,kAXSizeAttribute as CFString), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue,.cgPoint,&point), AXValueGetValue(s as! AXValue,.cgSize,&size) else {
            message = "无法读取窗口的位置和尺寸。"; return
        }
        let frame = CGRect(origin:point,size:size)
        let original = originals.first { CFEqual($0.0,window) }
        guard placement != .restore || original != nil else { message = "此窗口还没有保存的位置。"; return }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let bounds = NSScreen.screens.map { screen in
            let f = screen.visibleFrame
            return CGRect(x:f.minX,y:top-f.maxY,width:f.width,height:f.height)
        }
        do {
            let rect = try placement.frame(initial:placement == .restore ? original!.1 : frame,screens:bounds)
            var origin = rect.origin, dimensions = rect.size
            guard let newPoint = AXValueCreate(.cgPoint,&origin), let newSize = AXValueCreate(.cgSize,&dimensions) else { return }
            if original == nil { originals.append((window,frame)); if originals.count > 60 { originals.removeFirst() } }
            let moved = AXUIElementSetAttributeValue(window,kAXPositionAttribute as CFString,newPoint)
            let sized = AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,newSize)
            if sized == .success && moved == .success {
                if placement == .restore { originals.removeAll { CFEqual($0.0,window) } }
                message = "已调整 " + (app.localizedName ?? "所选应用") + " 的窗口。"
            } else { message = "该窗口限制了移动或缩放。可尝试恢复原位。" }
        } catch { message = error.localizedDescription }
    }
}
struct WindowLayoutControls: View {
    @ObservedObject var model: WindowLayoutModel
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            Text("排列窗口").font(.headline)
            Menu(model.app?.localizedName ?? "选择目标应用…") {
                ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated },id:\.processIdentifier) { app in
                    Button(app.localizedName ?? "应用") { model.app = app }
                }
            }.fixedSize()
            HStack { ForEach(WindowPlacement.allCases,id:\.self) { kind in Button(kind.rawValue) { model.apply(kind) } } }.disabled(model.app == nil)
            if !model.message.isEmpty {
                HStack {
                    Text(model.message).font(.caption).foregroundStyle(.secondary)
                    if !AXIsProcessTrusted() { Button("打开辅助功能设置") { CaptureAccess.openPane("Accessibility") } }
                }
            }
        }
    }
}
