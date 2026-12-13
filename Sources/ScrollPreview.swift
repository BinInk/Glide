import SwiftUI
import AppKit

final class ScrollPreviewState: ObservableObject {
    @Published var thumbnail: CGImage?
    @Published var size = CGSize.zero
    @Published var canAuto = false
    @Published var automatic = false
    @Published var needsOverlap = false
    @Published var finishing = false
    var hint: String {
        if finishing { return "正在生成长图…" }
        if thumbnail == nil { return "正在准备…" }
        if needsOverlap { return "请往回滚一点，找回接缝" }
        return automatic ? "正在自动下滑" : "向下滚动，拼好后点完成"
    }
    var done = {}
    var cancel = {}
    var adjust = {}
    var toggleAuto = {}
    func show(_ assembly: ScrollAssembly, image: CGImage) {
        needsOverlap = false
        size = CGSize(width:assembly.width,height:assembly.height)
        thumbnail = image
    }
}

struct ScrollPreviewView: View {
    @ObservedObject var state: ScrollPreviewState
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:4) {
                Text("长图预览").font(.system(size:12,weight:.medium))
                Spacer(minLength:2)
                if state.canAuto || state.automatic {
                    Button(state.automatic ? "暂停" : "自动") { state.toggleAuto() }
                        .font(.system(size:11)).buttonStyle(.plain)
                        .disabled(state.thumbnail == nil || state.needsOverlap)
                        .help("仅向选定的前台窗口滚动")
                }
                Button(action:state.cancel) {
                    Image(systemName:"xmark").font(.system(size:11,weight:.medium)).frame(width:20,height:20)
                }.buttonStyle(GlideRowStyle()).foregroundStyle(.secondary)
                    .accessibilityLabel("取消滚动截图").help("取消本次滚动截图")
            }
            ZStack {
                Rectangle().fill(Color.primary.opacity(0.045))
                if let image = state.thumbnail {
                    Image(decorative:image,scale:1,orientation:.up).resizable().interpolation(.high)
                        .scaledToFit().shadow(color:.black.opacity(0.10),radius:2,y:1)
                        .padding(4)
                } else { ProgressView().controlSize(.small) }
            }.clipShape(RoundedRectangle(cornerRadius:4))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .accessibilityElement(children:.ignore).accessibilityLabel("已拼接长图")
            if state.size.height > 0 {
                Text("\(Int(state.size.width)) × \(Int(state.size.height)) px")
                    .monospacedDigit().font(.system(size:11,weight:.medium))
                    .lineLimit(1).minimumScaleFactor(0.82)
            }
            Text(state.hint).font(.system(size:11)).foregroundStyle(state.needsOverlap ? .primary : .secondary)
                .lineLimit(1).minimumScaleFactor(0.82)
            HStack(spacing:6) {
                Button("调整") { state.adjust() }.buttonStyle(.plain).font(.system(size:12))
                    .help("在拼接面板中调整裁切")
                Spacer()
                Button("完成") { state.done() }.buttonStyle(GlidePrimaryStyle())
                    .help(state.needsOverlap ? "仅生成预览中已经对齐的部分" : "把预览中的长图送到标注")
            }.disabled(state.thumbnail == nil)
        }
        .padding(11).disabled(state.finishing)
        .background(GlideStyle.surface,in:RoundedRectangle(cornerRadius:10))
        .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.primary.opacity(0.14)))
        .tint(GlideStyle.accent)
    }
}

private final class ScrollPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class ScrollPreview {
    let state = ScrollPreviewState()
    private var panel: NSPanel?
    private var outline: NSPanel?

    static func placement(selection r:CGRect, screen:CGRect) -> CGRect {
        let safe = screen.insetBy(dx:8,dy:8)
        let right = safe.maxX-r.maxX-12, left = r.minX-safe.minX-12
        let width = min(safe.width,min(202,max(158,max(left,right))))
        let height = min(safe.height,min(546,max(332,r.height)))
        let y = min(safe.maxY-height,max(safe.minY,r.maxY-height))
        let pos: CGPoint
        if right >= width { pos = CGPoint(x:r.maxX+12,y:y) }
        else if left >= width { pos = CGPoint(x:r.minX-12-width,y:y) }
        else if r.minY-safe.minY >= 275 {
            let h = min(height,r.minY-safe.minY-12)
            return CGRect(x:safe.maxX-width,y:r.minY-12-h,width:width,height:h)
        } else if safe.maxY-r.maxY >= 275 {
            return CGRect(x:safe.maxX-width,y:r.maxY+12,width:width,height:min(height,safe.maxY-r.maxY-12))
        } else {
            // Full-width page: keep the center clear, and allow dragging
            // the preview by its background. The stream includes only the target.
            pos = CGPoint(x:right >= left ? safe.maxX-width : safe.minX,y:y)
        }
        return CGRect(origin:pos,size:CGSize(width:width,height:height))
    }

    func present(_ region: ScreenRegion) -> Bool {
        guard let screen = NSScreen.screens.first(where:{ ScreenRegion.displayID($0) == region.displayID }) else { return false }
        let rect = region.localRect.offsetBy(dx:screen.frame.minX,dy:screen.frame.minY)
        func make(_ frame: CGRect) -> ScrollPanel {
            let p = ScrollPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            p.isReleasedWhenClosed = false
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hidesOnDeactivate = false
            p.isFloatingPanel = true
            p.becomesKeyOnlyIfNeeded = true
            p.setFrame(frame,display:false)
            return p
        }
        let frame = Self.placement(selection:rect,screen:screen.visibleFrame)
        let hud = make(frame)
        hud.title = "滚动截图 · 长图预览"
        hud.isMovableByWindowBackground = true
        hud.hasShadow = true
        hud.contentView = NSHostingView(rootView:ScrollPreviewView(state:state).frame(width:frame.width,height:frame.height))
        let edge = make(rect.insetBy(dx:-2,dy:-2))
        edge.ignoresMouseEvents = true
        edge.hasShadow = false
        edge.contentView = NSHostingView(rootView:Rectangle().strokeBorder(Color.black.opacity(0.72),lineWidth:2)
            .overlay(Rectangle().inset(by:1).stroke(Color.white.opacity(0.95),lineWidth:1)))
        edge.setAccessibilityElement(false)
        edge.contentView?.setAccessibilityElement(false)
        panel = hud
        outline = edge
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        hud.orderFrontRegardless()
        edge.order(.below,relativeTo:hud.windowNumber)
        return true
    }

    func close() {
        panel?.orderOut(nil); panel = nil
        outline?.orderOut(nil); outline = nil
        state.cancel = {}; state.done = {}; state.adjust = {}; state.toggleAuto = {}
    }
}
