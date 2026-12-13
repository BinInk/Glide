import AppKit
import SwiftUI

struct CommandSearch: View {
    @ObservedObject var model: Workbench
    @ObservedObject private var library: LibrarySearch
    init(model:Workbench) { self.model = model; self.library = model.finderSearch }
    private var results: [ToolCommand] { model.searchResults }
    private var options: [AIModelLink] { model.matchingModels }

    var body: some View {
        let options = self.options, results = self.results
        let count = results.count + options.count + library.matches.count
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                CommandField(text: $model.commandQuery, move: move, submit: submit) { model.commandOpen = false }
                    .frame(height: 30)
                Button("Esc") { model.commandOpen = false }.buttonStyle(.borderless).foregroundStyle(.secondary)
            }.padding(14)
            Divider()
            if let value = QuickCalculation.parse(model.commandQuery) {
                Button { model.copyCalculation() } label: {
                    HStack(spacing:11) {
                        Image(systemName:"equal").font(.system(size:15))
                        Text(value.title).font(.system(size:18,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                        Spacer()
                        Text(value.unit.isEmpty ? "复制  ↩" : "复制数值  ↩").font(.callout).foregroundStyle(.secondary)
                    }.padding(13)
                }.buttonStyle(GlideRowStyle()).padding(6)
            } else if count == 0 {
                Text(library.scanning ? "正在本机查找…" : "没有匹配的工具或内容").foregroundStyle(.secondary).padding(30)
            } else {
                ScrollViewReader { proxy in
                ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(options.enumerated()),id:\.element.id) { i, link in
                        HStack(spacing:4) {
                            Button { model.chooseFromSearch(link) } label: {
                                HStack(spacing:9) {
                                    ToolGlyph(page:.channels,side:28)
                                    Text("切换至 " + link.title).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength:3)
                                    Text(link.option.wire.shortName).font(.caption).foregroundStyle(.secondary)
                                    if model.channels.activeOptionID == link.id { Image(systemName:"checkmark") }
                                }.padding(.horizontal,10).frame(height:37)
                                .background(model.commandIndex == i ? GlideStyle.accent.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:7))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }.id(i)
                    }
                    ForEach(Array(results.enumerated()), id: \.element) { index, command in
                        HStack(spacing: 2) {
                        Button { command.run(in: model) } label: {
                            HStack(spacing: 10) {
                                ToolGlyph(page: command.page, side: 28)
                                if command == .compress, let limit = ToolCommand.targetKB(model.commandQuery) {
                                    Text("压缩图片到 " + String(limit) + " kB 以内")
                                } else { Text(command.title) }
                                Spacer()
                                Text(command.keys(model.shortcuts) ?? (model.commandIndex == options.count + index ? "↩" : "")).foregroundStyle(.secondary)
                            }.padding(.horizontal, 10).frame(height: 37)
                            .background(model.commandIndex == options.count + index ? GlideStyle.accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Button { model.toggleCommand(command) } label: {
                            Image(systemName: model.pinnedCommands.contains(command.rawValue) ? "pin.fill" : "pin")
                        }.buttonStyle(.borderless).help("置顶或取消置顶").accessibilityLabel("置顶或取消置顶" + command.title)
                        }.id(options.count + index)
                    }
                    ForEach(Array(library.matches.enumerated()),id:\.element.id) { i, match in
                        let n = results.count + options.count + i
                        Button { library.choose(match,model) } label: {
                            HStack(spacing:9) {
                                ToolGlyph(page:match.page,side:28)
                                Text(verbatim:match.title).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength:4)
                                Text(match.label).lineLimit(1).font(.caption).foregroundStyle(.secondary).frame(maxWidth:96,alignment:.trailing)
                            }.padding(.horizontal,10).frame(height:37)
                                .background(model.commandIndex == n ? GlideStyle.accent.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:7))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).id(n)
                    }
                }.padding(8)
                }.frame(height: min(CGFloat(count * 39 + 16), 345))
                .onChange(of: model.commandIndex) { _, value in proxy.scrollTo(value) }
                }
            }
        }
        .frame(width: 450)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.14), radius: 16, y: 5)
        .onChange(of: model.commandQuery) { _, _ in model.commandIndex = 0 }
    }
    private func move(_ delta: Int) {
        let count = results.count + options.count + library.matches.count
        guard count > 0, QuickCalculation.parse(model.commandQuery) == nil else { return }
        model.commandIndex = min(max(model.commandIndex + delta, 0), count - 1)
    }
    private func submit() {
        if QuickCalculation.parse(model.commandQuery) != nil { model.copyCalculation(); return }
        let links = options
        if links.indices.contains(model.commandIndex) { model.chooseFromSearch(links[model.commandIndex]); return }
        let index = model.commandIndex - links.count
        if results.indices.contains(index) { results[index].run(in:model); return }
        let position = index - results.count
        if library.matches.indices.contains(position) { library.choose(library.matches[position],model) }
    }
}

struct CommandField: NSViewRepresentable {
    var modelPicker = false
    @Binding var text: String
    let move: (Int) -> Void
    let submit: () -> Void
    let close: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.placeholderString = modelPicker ? "搜索模型 ID" : "搜工具和历史，或输入 2.5 GB 转 MB"
        field.font = .systemFont(ofSize:modelPicker ? 13 : 17)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        DispatchQueue.main.async { [weak field] in
            guard let field, let window = field.window else { return }
            if modelPicker && window.isVisible && !window.isKeyWindow { window.makeKey() }
            window.makeFirstResponder(field)
        }
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true, field.stringValue != text { field.stringValue = text }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandField
        init(_ parent: CommandField) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.cancelOperation(_:)): parent.close()
            default: return false
            }
            return true
        }
    }
}
