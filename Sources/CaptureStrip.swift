import SwiftUI

extension QuickCaptureMode {
    var caption: String { self == .scrolling ? "滚动" : rawValue }
    var key: String { self == .screenshot ? "1" : self == .scrolling ? "2" : "3" }
    static func keyMode(_ key: String?) -> Self? { allCases.first { $0.key == key } }
    var instruction: String {
        switch self {
        case .screenshot: return "单击窗口或全屏，拖动框选"
        case .scrolling: return "框选正文，下滑预览长图"
        case .recording: return "框选录制区域，确认后开始"
        }
    }
}

struct CaptureModeStrip: View {
    var selected: QuickCaptureMode
    var beforeSelection = false
    let choose: (QuickCaptureMode) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        HStack(spacing:1) {
            ForEach(QuickCaptureMode.allCases,id:\.self) { mode in
                let active = mode == selected
                Button {
                    if !active { choose(mode) }
                } label: {
                    HStack(spacing:5) {
                        Image(systemName:mode.symbol).font(.system(size:12,weight:.medium))
                        Text(mode.caption).font(.system(size:12,weight:active ? .medium : .regular))
                    }
                    .frame(width:beforeSelection ? 68 : 59,height:beforeSelection ? 28 : 24)
                    .foregroundStyle(active ? GlideStyle.onInk : GlideStyle.accent)
                    .background(active ? GlideStyle.accent : .clear,in:RoundedRectangle(cornerRadius:5))
                    .contentShape(Rectangle())
                }.buttonStyle(GlideRowStyle())
                    .accessibilityLabel(mode.rawValue).accessibilityAddTraits(active ? .isSelected : [])
                    .help(beforeSelection ? mode.rawValue+"（"+mode.key+"）" : active ? "当前选区标注" : "使用当前选区"+mode.rawValue)
            }
        }
        .padding(2).background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:7))
        .animation(reduced ? nil : .easeOut(duration:0.10),value:selected)
        .fixedSize()
    }
}

struct CaptureModeHeader: View {
    let mode: QuickCaptureMode
    let choose: (QuickCaptureMode) -> Void
    var cancel: () -> Void = {}
    var body: some View {
        HStack(spacing:12) {
            CaptureModeStrip(selected:mode,beforeSelection:true,choose:choose)
            Divider().frame(height:15)
            Text(mode.instruction).font(.system(size:11.5)).lineLimit(1)
            Button("Esc 取消",action:cancel).font(.system(size:11)).foregroundStyle(.secondary).buttonStyle(.plain).help("取消截图（Esc）")
        }.padding(.leading,6).padding(.trailing,14).padding(.vertical,6)
            .background(GlideStyle.surface,in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.primary.opacity(0.10)))
            .shadow(color:.black.opacity(0.16),radius:6,y:2)
    }
}
