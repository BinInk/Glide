// Generate .iconset source images with xcrun swift Bundle/CreateIcon.swift <output.iconset>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

func paper(offset: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 32, y: 51 + offset))
    p.addLine(to: CGPoint(x: 61, y: 33 + offset))
    p.addQuadCurve(to: CGPoint(x: 67, y: 33 + offset), control: CGPoint(x: 64, y: 31 + offset))
    p.addLine(to: CGPoint(x: 96, y: 50 + offset))
    p.addQuadCurve(to: CGPoint(x: 96, y: 55 + offset), control: CGPoint(x: 100, y: 52.5 + offset))
    p.addLine(to: CGPoint(x: 67, y: 73 + offset))
    p.addQuadCurve(to: CGPoint(x: 61, y: 73 + offset), control: CGPoint(x: 64, y: 75 + offset))
    p.addLine(to: CGPoint(x: 32, y: 56 + offset))
    p.addQuadCurve(to: CGPoint(x: 32, y: 51 + offset), control: CGPoint(x: 28, y: 53.5 + offset))
    p.closeSubpath()
    return p
}

func render(size: Int, to file: URL) {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 128
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: scale, y: -scale)
    let body = CGPath(roundedRect: CGRect(x: 10, y: 10, width: 108, height: 108), cornerWidth: 24, cornerHeight: 24, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -scale * 1.6), blur: scale * 2, color: color(0.07, 0.18, 0.14, 0.26))
    ctx.addPath(body)
    ctx.setFillColor(color(0.08, 0.29, 0.24))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(body)
    ctx.clip()
    let ink = CGGradient(colorsSpace: space, colors: [color(0.26, 0.50, 0.43), color(0.075, 0.285, 0.235)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(ink, start: CGPoint(x: 24, y: 10), end: CGPoint(x: 91, y: 117),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    for (dy, fill) in [(CGFloat(19), color(0.63, 0.73, 0.63)),
                       (CGFloat(10), color(0.84, 0.86, 0.73)),
                       (CGFloat(0), color(0.99, 0.96, 0.86))] {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1.4 * scale), blur: 1.3 * scale, color: color(0.05, 0.20, 0.15, 0.23))
        ctx.addPath(paper(offset: dy))
        ctx.setFillColor(fill)
        ctx.fillPath()
        ctx.restoreGState()
    }
    if size >= 32 {
        ctx.setStrokeColor(color(0.32, 0.48, 0.39))
        ctx.setLineWidth(2.4)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 48, y: 51))
        ctx.addLine(to: CGPoint(x: 61, y: 43))
        ctx.move(to: CGPoint(x: 54, y: 54.5))
        ctx.addLine(to: CGPoint(x: 62.5, y: 49.3))
        ctx.strokePath()
    }
    let writer = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(writer, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(writer), "写入 PNG 失败")
}

for base in [16, 32, 128, 256, 512] {
    render(size: base, to: destination.appendingPathComponent("icon_\(base)x\(base).png"))
    render(size: base * 2, to: destination.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
