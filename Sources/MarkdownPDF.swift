import AppKit
import CoreText

enum MarkdownPDF {
    static func write(_ document: MarkdownDocument, to destination: URL) throws -> Int {
        guard destination.isFileURL,
              destination.standardizedFileURL.resolvingSymlinksInPath() != document.url.standardizedFileURL.resolvingSymlinksInPath() else {
            throw DocumentToolError.message("请选择新的 PDF 文件名。")
        }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data) else { throw DocumentToolError.message("无法创建 PDF。") }
        var page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        let name = document.url.deletingPathExtension().lastPathComponent
        let metadata: [CFString: Any] = [kCGPDFContextTitle: name, kCGPDFContextCreator: "Glide"]
        guard let pdf = CGContext(consumer: consumer, mediaBox: &page, metadata as CFDictionary) else {
            throw DocumentToolError.message("无法创建 PDF 页面。")
        }

        let text = NSMutableAttributedString(attributedString: document.preview)
        document.preview.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, range, _ in
            let muted = (attrs[.foregroundColor] as? NSColor) == NSColor.secondaryLabelColor
            let color = attrs[.link] == nil ? NSColor(white: muted ? 0.32 : 0.12, alpha: 1) :
                NSColor(srgbRed: 0.10, green: 0.38, blue: 0.32, alpha: 1)
            text.addAttribute(.foregroundColor, value: color, range: range)
            if let attachment = attrs[.attachment] as? NSTextAttachment, attachment.image != nil,
               let delegate = metrics(for: attachment) {
                text.addAttribute(NSAttributedString.Key(kCTRunDelegateAttributeName as String), value: delegate, range: range)
                text.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
            }
        }

        let margin: CGFloat = 45
        let bottom: CGFloat = 64
        let content = CGRect(x: 0, y: 0, width: page.width - margin * 2, height: page.height - 46 - bottom)
        let path = CGPath(rect: content, transform: nil)
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        var pageCount = 0
        var offset = 0
        repeat {
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.length > 0 || text.length == 0 else {
                pdf.closePDF()
                throw DocumentToolError.message("文档包含无法分页的内容。")
            }
            offset += visible.length
            pageCount += 1
            pdf.beginPDFPage(nil)
            pdf.setFillColor(CGColor(gray: 1, alpha: 1))
            pdf.fill(page)
            pdf.saveGState()
            pdf.translateBy(x: margin, y: bottom)
            let lines = CTFrameGetLines(frame) as! [CTLine]
            var origins = [CGPoint](repeating:.zero,count:lines.count)
            if !lines.isEmpty {
                CTFrameGetLineOrigins(frame,CFRange(location:0,length:0),&origins)
                for heading in document.headings where heading.id >= visible.location && heading.id < offset {
                    if let i = lines.firstIndex(where: { line in
                        let span = CTLineGetStringRange(line)
                        return heading.id >= span.location && heading.id < span.location + span.length
                    }) {
                        pdf.addDestination(heading.anchor as CFString,at:CGPoint(x:margin+origins[i].x,y:bottom+origins[i].y+18))
                    }
                }
            }
            drawDecorations(frame, in: pdf, pageOrigin: CGPoint(x: margin, y: bottom))
            pdf.textMatrix = .identity
            CTFrameDraw(frame, pdf)
            pdf.restoreGState()

            let footerFont = NSFont.systemFont(ofSize: 9)
            let footer: [NSAttributedString.Key: Any] = [.font: footerFont, .foregroundColor: NSColor(white: 0.38, alpha: 1)]
            let titleLine = CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: footer))
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: footer))
            pdf.textMatrix = .identity
            pdf.textPosition = CGPoint(x: margin, y: 25)
            CTLineDraw(CTLineCreateTruncatedLine(titleLine, content.width - 48, .middle, ellipsis) ?? titleLine, pdf)
            let number = CTLineCreateWithAttributedString(NSAttributedString(string: String(pageCount), attributes: footer))
            pdf.textPosition = CGPoint(x: page.width - margin - CTLineGetTypographicBounds(number, nil, nil, nil), y: 25)
            CTLineDraw(number, pdf)
            pdf.endPDFPage()
        } while offset < text.length
        pdf.closePDF()
        try (data as Data).write(to: destination, options: .atomic)
        return pageCount
    }

    // Core Text can preserve the Unicode mapping of searchable CJK text in a PDF.
    // Supply explicit inline-image metrics so pagination reserves room for each attachment.
    private static func metrics(for image: NSTextAttachment) -> CTRunDelegate? {
        var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1, dealloc: { context in
            Unmanaged<NSTextAttachment>.fromOpaque(context).release()
        }, getAscent: { context in
            Unmanaged<NSTextAttachment>.fromOpaque(context).takeUnretainedValue().bounds.height
        }, getDescent: { _ in 0 }, getWidth: { context in
            Unmanaged<NSTextAttachment>.fromOpaque(context).takeUnretainedValue().bounds.width
        })
        let owner = Unmanaged.passRetained(image)
        let delegate = CTRunDelegateCreate(&callbacks, owner.toOpaque())
        if delegate == nil { owner.release() }
        return delegate
    }

    private static func drawDecorations(_ frame: CTFrame, in pdf: CGContext, pageOrigin: CGPoint) {
        let lines = CTFrameGetLines(frame) as! [CTLine]
        guard !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        for (line, origin) in zip(lines, origins) {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attrs = CTRunGetAttributes(run) as NSDictionary
                let image = (attrs[NSAttributedString.Key.attachment] as? NSTextAttachment)?.image
                let link = attrs[NSAttributedString.Key.link] as? URL
                let background = attrs[NSAttributedString.Key.backgroundColor] != nil
                guard image != nil || background || link != nil else { continue }
                var start = CGPoint.zero
                CTRunGetPositions(run, CFRange(location: 0, length: 1), &start)
                let x = origin.x + start.x
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                let width = CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &ascent, &descent, nil)
                let bounds = CGRect(x: x, y: origin.y - descent, width: width, height: ascent + descent)
                if let link, ["https", "http"].contains(link.scheme?.lowercased() ?? "") {
                    pdf.setURL(link as CFURL, for: bounds.offsetBy(dx: pageOrigin.x, dy: pageOrigin.y))
                }
                if let link, link.absoluteString.hasPrefix("#"), let anchor = link.fragment?.removingPercentEncoding {
                    pdf.setDestination(anchor as CFString,for:bounds.offsetBy(dx:pageOrigin.x,dy:pageOrigin.y))
                }
                if let image, let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    pdf.draw(bitmap, in: CGRect(origin: CGPoint(x: x, y: origin.y), size: image.size))
                } else if background {
                    pdf.setFillColor(CGColor(gray: 0.95, alpha: 1))
                    pdf.fill(bounds)
                }
            }
        }
    }
}
