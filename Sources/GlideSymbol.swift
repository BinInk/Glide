import AppKit

enum GlideSymbol {
    /// Two folded strokes, in an optical square with an upward-pointing y axis.
    static func draw(in context: CGContext, rect: CGRect, color: CGColor, folded: CGColor) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x:rect.minX, y:rect.minY)
        context.scaleBy(x:rect.width / 100,y:rect.height / 100)
        let wing = CGMutablePath()
        wing.move(to:CGPoint(x:7,y:46))
        wing.addQuadCurve(to:CGPoint(x:13,y:52),control:CGPoint(x:6,y:49))
        wing.addLine(to:CGPoint(x:86,y:85))
        wing.addQuadCurve(to:CGPoint(x:92,y:80),control:CGPoint(x:94,y:89))
        wing.addLine(to:CGPoint(x:61,y:25))
        wing.addQuadCurve(to:CGPoint(x:55,y:21),control:CGPoint(x:59,y:21))
        wing.addLine(to:CGPoint(x:46,y:24))
        wing.addLine(to:CGPoint(x:69,y:66))
        wing.addLine(to:CGPoint(x:28,y:38))
        wing.closeSubpath()
        context.setFillColor(color); context.addPath(wing); context.fillPath()
        let fold = CGMutablePath()
        fold.move(to:CGPoint(x:30,y:34))
        fold.addLine(to:CGPoint(x:64,y:58))
        fold.addLine(to:CGPoint(x:43,y:21))
        fold.addLine(to:CGPoint(x:28,y:14))
        fold.addQuadCurve(to:CGPoint(x:24,y:18),control:CGPoint(x:24,y:12))
        fold.closeSubpath()
        context.setFillColor(folded); context.addPath(fold); context.fillPath()
    }
    static func image(size: CGFloat, template: Bool = false, tile: Bool = false) -> NSImage {
        let image = NSImage(size:NSSize(width:size,height:size),flipped:false) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            if tile {
                let path = CGPath(roundedRect:rect,cornerWidth:size*0.25,cornerHeight:size*0.25,transform:nil)
                cg.addPath(path); cg.setFillColor(NSColor(srgbRed:0.17,green:0.17,blue:0.16,alpha:1).cgColor); cg.fillPath()
            }
            let ink = template ? NSColor.black : .white
            draw(in:cg,rect:tile ? rect.insetBy(dx:size*0.10,dy:size*0.10) : rect,color:ink.cgColor,folded:ink.withAlphaComponent(template ? 1 : 0.73).cgColor)
            return true
        }
        image.isTemplate = template
        return image
    }
}
