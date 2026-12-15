import AppKit
import SwiftUI

enum MarkWeight: Int, CaseIterable {
    case fine, regular, bold, heavy
    var label: String { ["细","中","粗","特粗"][rawValue] }
    var sample: CGFloat { [1.5, 3, 5, 8][rawValue] }

    func points(_ tool: AnnotationTool) -> CGFloat {
        switch tool {
        case .text, .number: return [2.6, 3.5, 4.6, 6.4][rawValue]
        case .mosaic: return [3, 5, 8, 12][rawValue]
        default: return [1.5, 3.5, 6, 10][rawValue]
        }
    }
}

extension AnnotationTool {
    var usesColor: Bool {
        switch self {
        case .cover, .mosaic, .crop: return false
        default: return true
        }
    }
    var weightKey: String? {
        switch self {
        case .arrow, .pen, .box, .select: return "annotationStroke"
        case .number, .text: return "annotationLabelSize"
        case .mosaic: return "annotationMosaicSize"
        default: return nil
        }
    }
}

extension AnnotationModel {
    var selectedStyleMark: ImageMark? {
        if tool == .select, let selected { return marks.first { $0.id == selected } }
        guard let recentStyleID, let last = marks.last, last.id == recentStyleID, last.tool == tool else { return nil }
        return last
    }
    var styleTool: AnnotationTool { selectedStyleMark?.tool ?? tool }
    var styleColor: MarkColor { selectedStyleMark?.color ?? color }
    var styleWeight: MarkWeight {
        if let mark = selectedStyleMark {
            let points = mark.width / max(0.001, selectionUnit)
            return MarkWeight.allCases.min { abs($0.points(mark.tool)-points) < abs($1.points(mark.tool)-points) } ?? .regular
        }
        return styleTool.weightKey.flatMap { weights[$0] } ?? .regular
    }

    func chooseTool(_ next: AnnotationTool) {
        commitInput()
        if next != .select { selected = nil }
        tool = next
        message = ""
        focusRequest = UUID()
    }

    func chooseColor(_ ink: MarkColor) {
        guard styleTool.usesColor, !isExporting else { return }
        commitInput()
        if var mark = selectedStyleMark {
            mark.color = ink
            replace(mark)
        }
        if tool != .select || selected == nil { color = ink }
        focusRequest = UUID()
    }

    func chooseWeight(_ next: MarkWeight) {
        guard let key = styleTool.weightKey, !isExporting else { return }
        commitInput()
        if var mark = selectedStyleMark {
            mark.width = min(100_000,max(1, next.points(mark.tool) * selectionUnit))
            replace(mark)
        }
        if tool != .select || selected == nil {
            weights[key] = next
            preferences?.set(next.rawValue,forKey:key)
        }
        focusRequest = UUID()
    }

    func stepWeight(_ direction: Int) {
        guard styleTool.weightKey != nil else { return }
        let i = min(MarkWeight.allCases.count-1,max(0,styleWeight.rawValue+direction))
        chooseWeight(MarkWeight.allCases[i])
    }
}

struct MarkStyleBar: View {
    @ObservedObject var model: AnnotationModel
    var compact = false
    @Environment(\.colorScheme) private var scheme
    private var widthTitle: String {
        switch model.styleTool {
        case .text: return "字号"
        case .number: return "编号大小"
        case .mosaic: return "颗粒"
        default: return "线宽"
        }
    }
    var body: some View {
        HStack(spacing:compact ? 5 : 9) {
            HStack(spacing:0) {
                ForEach(MarkColor.allCases,id:\.self) { ink in
                    let active = model.styleColor == ink && model.styleTool.usesColor
                    Button { model.chooseColor(ink) } label: {
                        Circle().fill(Color(nsColor:ink.color))
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.20),lineWidth:0.8))
                            .frame(width:compact ? 13:15,height:compact ? 13:15)
                            .padding(3.5)
                            .overlay(Circle().strokeBorder(Color.primary,lineWidth:active ? 1.5 : 0))
                            .frame(width:compact ? 21:24,height:27).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(model.recentStyleID == nil ? ink.rawValue : ink.rawValue + " · 应用到刚画的标注和下一笔").accessibilityLabel(ink.rawValue)
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
            }.disabled(!model.styleTool.usesColor)
            Divider().frame(height:15)
            if !compact { Text(widthTitle).font(.system(size:11)).foregroundStyle(.secondary).fixedSize() }
            HStack(spacing:1) {
                ForEach(MarkWeight.allCases,id:\.self) { weight in
                    let active = model.styleWeight == weight && model.styleTool.weightKey != nil
                    Button { model.chooseWeight(weight) } label: {
                        Group {
                            if [.number,.text].contains(model.styleTool) {
                                Text("A").font(.system(size:10+CGFloat(weight.rawValue)*2,weight:.medium))
                            } else if model.styleTool == .mosaic {
                                let side = 5+CGFloat(weight.rawValue)*2.5
                                Rectangle().frame(width:side,height:side)
                            } else {
                                Capsule().frame(width:compact ? 14:17,height:weight.sample)
                            }
                        }
                        .frame(width:compact ? 23:28,height:24)
                        .background(active ? Color.primary.opacity(scheme == .dark ? 0.19 : 0.11) : .clear,in:RoundedRectangle(cornerRadius:5))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(widthTitle+" · "+weight.label)
                        .accessibilityLabel(widthTitle+" · "+weight.label)
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
            }.disabled(model.styleTool.weightKey == nil)
        }.fixedSize().disabled(model.isExporting)
    }
}
