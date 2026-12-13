import AppKit

struct SnippetLabel: Codable, Equatable {
    var name: String
    var group: String
}

enum SnippetTemplate {
    private static let fields = try! NSRegularExpression(pattern: #"\{\{([\p{L}\p{N}_ -]{1,40})\}\}"#)
    static func variables(in text: String) -> [String] {
        let source = text as NSString
        var names: [String] = []
        for match in fields.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let name = source.substring(with: match.range(at: 1))
            if !names.contains(name) { names.append(name) }
        }
        return names
    }
    static func render(_ text: String, values: [String: String], today: Date = Date()) -> String {
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd"
        let result = NSMutableString(string: text)
        for match in fields.matches(in: text, range: NSRange(location: 0, length: result.length)).reversed() {
            let key = result.substring(with: match.range(at: 1))
            if let value = key == "日期" ? date.string(from: today) : values[key] { result.replaceCharacters(in: match.range, with: value) }
        }
        return String(result)
    }
    private static func textArea(_ value: String, editable: Bool) -> (NSScrollView, NSTextView) {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 108))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let field = NSTextView(frame: scroll.contentView.bounds)
        field.isRichText = false
        field.isEditable = editable
        field.isSelectable = true
        field.autoresizingMask = [.width]
        field.isVerticallyResizable = true
        field.string = value
        field.font = .systemFont(ofSize: 14)
        field.textContainerInset = NSSize(width: 6, height: 5)
        scroll.documentView = field
        return (scroll, field)
    }
    static func edit(text: String, label: SnippetLabel?) -> (String, SnippetLabel)? {
        let alert = NSAlert()
        alert.messageText = "编辑常用片段"
        alert.informativeText = "在正文中输入 {{姓名}} 等待填写的字段，{{日期}} 使用当天日期。"
        let name = NSTextField(string: label?.name ?? String(text.prefix(20)))
        let group = NSTextField(string: label?.group ?? "常用")
        let (scroll, body) = textArea(text, editable: true)
        let stack = NSStackView(views: [NSTextField(labelWithString: "名称"), name,
                                         NSTextField(labelWithString: "分组"), group,
                                         NSTextField(labelWithString: "正文"), scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame.size = CGSize(width: 360, height: 238)
        for view in [name, group, scroll] as [NSView] { view.widthAnchor.constraint(equalToConstant: 360).isActive = true }
        scroll.heightAnchor.constraint(equalToConstant: 108).isActive = true
        alert.accessoryView = stack
        alert.addButton(withTitle: "保存片段")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return (body.string, SnippetLabel(name: name.stringValue, group: group.stringValue))
    }
    static func prompt(_ text: String, name: String) -> String? {
        let names = variables(in: text)
        guard !names.isEmpty else { return text }
        let custom = names.filter { $0 != "日期" }
        var values: [String: String] = [:]
        if !custom.isEmpty {
            let alert = NSAlert()
            alert.messageText = name
            alert.informativeText = "填写片段字段后预览。"
            let fields = custom.map { variable -> NSTextField in
                let field = NSTextField(string: "")
                field.placeholderString = variable
                field.setAccessibilityLabel(variable)
                return field
            }
            let stack = NSStackView(views: fields)
            stack.orientation = .vertical
            stack.alignment = .width
            stack.spacing = 6
            stack.frame.size = CGSize(width: 360, height: fields.count * 32)
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 370, height: min(250, fields.count * 32)))
            scroll.hasVerticalScroller = true
            scroll.documentView = stack
            alert.accessoryView = scroll
            alert.window.initialFirstResponder = fields.first
            alert.addButton(withTitle: "查看预览")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            values = Dictionary(uniqueKeysWithValues: zip(custom, fields.map(\.stringValue)))
        }
        let rendered = render(text, values: values)
        let confirmation = NSAlert()
        confirmation.messageText = "取回「" + name + "」"
        confirmation.accessoryView = textArea(rendered, editable: false).0
        confirmation.addButton(withTitle: "使用这段文字")
        confirmation.addButton(withTitle: "取消")
        return confirmation.runModal() == .alertFirstButtonReturn ? rendered : nil
    }
}
