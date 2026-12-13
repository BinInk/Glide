import CoreGraphics
import CoreText
import Foundation

enum CropRatio: String, CaseIterable {
    case original = "原比例", square = "1:1", photo = "4:3", wide = "16:9"
    var ratio: CGFloat? {
        switch self { case .original: return nil; case .square: return 1; case .photo: return 4 / 3; case .wide: return 16 / 9 }
    }
}

struct ImageEdits: Equatable {
    var turns = 0
    var crop: CropRatio = .original
    var watermark = ""
    func apply(to source: CGImage) throws -> CGImage {
        guard self != ImageEdits() else { return source }
        let rotated = turns % 2 == 1
        let width = rotated ? source.height : source.width
        let height = rotated ? source.width : source.height
        let space = source.colorSpace?.model == .rgb ? source.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw DocumentToolError.message("此色彩空间无法应用变换。") }
        canvas.saveGState()
        canvas.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        canvas.rotate(by: -.pi / 2 * CGFloat(turns))
        canvas.draw(source, in: CGRect(x: -CGFloat(source.width) / 2, y: -CGFloat(source.height) / 2,
                                       width: CGFloat(source.width), height: CGFloat(source.height)))
        canvas.restoreGState()
        var cropWidth = width
        var cropHeight = height
        if let ratio = crop.ratio {
            cropWidth = min(width, max(1, Int(CGFloat(height) * ratio)))
            cropHeight = min(height, max(1, Int(CGFloat(width) / ratio)))
        }
        let x = (width - cropWidth) / 2
        let y = (height - cropHeight) / 2
        if !watermark.isEmpty {
            let size = max(8, min(72, CGFloat(min(cropWidth, cropHeight)) * 0.055))
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Medium" as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
            ]
            let text = CTLineCreateWithAttributedString(NSAttributedString(string: watermark, attributes: attrs))
            let textWidth = CGFloat(CTLineGetTypographicBounds(text, nil, nil, nil))
            let margin = min(size * 0.6, CGFloat(cropWidth) / 10)
            let scale = min(1, CGFloat(cropWidth) / max(1, textWidth + 2 * margin))
            canvas.saveGState()
            canvas.translateBy(x: CGFloat(x + cropWidth) - (textWidth + margin) * scale, y: CGFloat(y) + size * 0.65)
            canvas.scaleBy(x: scale, y: scale)
            canvas.setShadow(offset: CGSize(width: 1, height: -1), blur: 2, color: CGColor(gray: 0, alpha: 0.9))
            canvas.textPosition = .zero
            CTLineDraw(text, canvas)
            canvas.restoreGState()
        }
        guard let result = canvas.makeImage()?.cropping(to: CGRect(x: x, y: (height - cropHeight + 1) / 2,
                                                                   width: cropWidth, height: cropHeight)) else {
            throw DocumentToolError.message("裁剪失败。")
        }
        return result
    }
}

final class BatchCancellation {
    private let lock = NSLock()
    private var stopped = false
    func cancel() { lock.lock(); stopped = true; lock.unlock() }
    func check() throws {
        lock.lock()
        let cancelled = stopped
        lock.unlock()
        if cancelled { throw DocumentToolError.message("已取消，可重试此项。") }
    }
}
