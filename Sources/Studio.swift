import SwiftUI
import AppKit

enum GlideStyle {
    private static func inkColor(_ name: String, light: (CGFloat,CGFloat,CGFloat), dark: (CGFloat,CGFloat,CGFloat)) -> NSColor {
        NSColor(name:NSColor.Name(name)) { appearance in
            let c = appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed:c.0,green:c.1,blue:c.2,alpha:1)
        }
    }
    static let controlAccent = inkColor("Glide Ink", light:(0.14,0.14,0.13), dark:(0.89,0.89,0.87))
    static let accent = Color(nsColor:controlAccent)
    static let surface = Color(nsColor:inkColor("Glide Paper", light:(0.985,0.982,0.974), dark:(0.128,0.128,0.123)))
    static let sidebar = Color(nsColor:inkColor("Glide Sidebar", light:(0.952,0.948,0.938), dark:(0.101,0.102,0.098)))
    static let field = Color(nsColor:inkColor("Glide Field", light:(1,0.998,0.99), dark:(0.158,0.158,0.152)))
    static let onInk = Color(nsColor:inkColor("Glide On Ink", light:(1,1,0.99), dark:(0.09,0.09,0.08)))
}

struct ToolGlyph: View {
    let page: Page
    var side: CGFloat = 32
    var body: some View {
        Image(systemName:page.icon)
            .font(.system(size:side * 0.47, weight:.regular))
            .foregroundStyle(.secondary)
            .frame(width:side,height:side)
    }
}

struct BrandMark: View {
    private static let mark = GlideSymbol.image(size:32,tile:true)
    var body: some View {
        Image(nsImage:Self.mark).resizable().interpolation(.high)
            .frame(width:25,height:25).accessibilityHidden(true)
    }
}

struct GlideRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        GlideRowBody(configuration:configuration)
    }
    private struct GlideRowBody: View {
        let configuration: ButtonStyle.Configuration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @StateObject private var hover = HoverState()
        final class HoverState: ObservableObject { @Published var inside = false }
        var body: some View {
            configuration.label
                .background((configuration.isPressed ? GlideStyle.accent.opacity(0.15) : Color.primary.opacity(hover.inside && enabled ? 0.045 : 0)), in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
                .onHover { hover.inside = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration:0.09), value:hover.inside)
        }
    }
}

struct GlidePrimaryStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:12,weight:.medium))
            .padding(.horizontal,11).padding(.vertical,6)
            .foregroundStyle(GlideStyle.onInk)
            .background(GlideStyle.accent.opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.38),in:RoundedRectangle(cornerRadius:5))
    }
}
