import AppKit

/// A single offline HTML file. Foundation parses Markdown. Only the element types below are emitted.
enum MarkdownHTML {
    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
            .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
    }

    static func write(_ document: MarkdownDocument, to destination: URL) throws {
        guard destination.isFileURL,
              destination.standardizedFileURL.resolvingSymlinksInPath() != document.url.standardizedFileURL.resolvingSymlinksInPath() else {
            throw DocumentToolError.message("请选择新的 HTML 文件名。")
        }
        try page(document).write(to:destination,atomically:true,encoding:.utf8)
    }

    static func page(_ document: MarkdownDocument) throws -> String {
        struct Element { let identity: Int; let start: String; let end: String }
        let rich = try AttributedString(markdown:document.source,options:.init(interpretedSyntax:.full,failurePolicy:.returnPartiallyParsedIfPossible))
        var body = "", stack = [Element]()
        var headingIDs: [Int:String] = [:]
        var taskItems = Set<Int>()
        var imageCache: [URL:NSImage] = [:]
        var embedded: [URL:String] = [:]
        for run in rich.runs {
            let pieces = run.presentationIntent?.components ?? []
            let headerRow = pieces.contains { if case .tableHeaderRow = $0.kind { return true }; return false }
            let elements = pieces.reversed().map { component -> Element in
                let tag: String
                var attributes = ""
                switch component.kind {
                case .header(let n):
                    tag = "h" + String(min(6,max(n,1)))
                    if headingIDs[component.identity] == nil, headingIDs.count < document.headings.count {
                        headingIDs[component.identity] = document.headings[headingIDs.count].anchor
                    }
                    attributes = " id=\"" + escape(headingIDs[component.identity] ?? "") + "\""
                case .paragraph: tag = "p"
                case .orderedList: tag = "ol"
                case .unorderedList: tag = "ul"
                case .listItem: tag = "li"
                case .blockQuote: tag = "blockquote"
                case .codeBlock(let language):
                    tag = "pre"
                    if let language { attributes = " data-language=\"" + escape(language.lowercased()) + "\"" }

                case .table: tag = "table"
                case .tableRow, .tableHeaderRow: tag = "tr"
                case .tableCell: tag = headerRow ? "th" : "td"
                case .thematicBreak: return Element(identity:component.identity,start:"<hr>",end:"")
                default: tag = "div"
                }
                return Element(identity:component.identity,start:"<" + tag + attributes + ">",end:"</" + tag + ">")
            }
            var common = 0
            while common < min(elements.count,stack.count) && elements[common].identity == stack[common].identity { common += 1 }
            stack[common...].reversed().forEach { body += $0.end }
            elements[common...].forEach { body += $0.start }
            stack = elements
            var raw = String(rich[run.range].characters)
            if let item = pieces.first(where: { if case .listItem = $0.kind { return true }; return false }), taskItems.insert(item.identity).inserted {
                if raw.lowercased().hasPrefix("[x] ") { raw = "☑ " + raw.dropFirst(4) }
                else if raw.hasPrefix("[ ] ") { raw = "☐ " + raw.dropFirst(4) }
            }
            var output = escape(raw)
            if let ref = run.imageURL {
                if embedded[ref] == nil, let image = MarkdownDocument.localImage(ref,nextTo:document.url,cache:&imageCache),
                   let cg = image.cgImage(forProposedRect:nil,context:nil,hints:nil),
                   let png = NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) {
                    embedded[ref] = png.base64EncodedString()
                }
                if let data = embedded[ref] { output = "<img alt=\"" + output + "\" src=\"data:image/png;base64," + data + "\">" }
                else { output = "[配图未载入：" + escape(ref.relativeString) + "]" }
            }
            let inline = run.inlinePresentationIntent ?? []
            if inline.contains(.lineBreak) { output = "<br>" }
            if inline.contains(.code) { output = "<code>"+output+"</code>" }
            if inline.contains(.stronglyEmphasized) { output = "<strong>"+output+"</strong>" }
            if inline.contains(.emphasized) { output = "<em>"+output+"</em>" }
            if inline.contains(.strikethrough) { output = "<del>"+output+"</del>" }
            if let link = run.link, ["http","https"].contains(link.scheme?.lowercased() ?? "") || link.absoluteString.hasPrefix("#") {
                output = "<a href=\"" + escape(link.absoluteString) + "\">" + output + "</a>"
            }
            body += output
        }
        stack.reversed().forEach { body += $0.end }
        let html = """
        <!doctype html><html lang="zh"><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
        <title>\(escape(document.url.lastPathComponent))</title><style>
        body{max-width:52rem;margin:3rem auto;padding:0 1.5rem;line-height:1.65;font-family:system-ui,sans-serif;color:#202722}
        table{border-collapse:collapse;max-width:100%}th,td{border:1px solid #cbd2ca;padding:.4rem .75rem;text-align:start}
        pre,code{background:#f2f4f0;border-radius:4px}pre{padding:1rem;overflow:auto}blockquote{border-left:3px solid #6f927d;padding-left:1rem}
        img{max-width:100%;height:auto}a{color:#28644d}li p{margin:0}
        </style><main>\(body)</main></html>
        """
        return html
    }
}
