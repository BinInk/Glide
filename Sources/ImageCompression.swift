import Foundation
import ImageIO
import UniformTypeIdentifiers

struct CompressionSample {
    let data: Data
    let width: Int
    let height: Int
    let sourceBytes: Int
    let quality: Double
    var dimensions: String { "\(width) × \(height)" }
}

enum TargetJPEG {
    static func canvas(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw DocumentToolError.message("无法创建 JPEG 画布。") }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        canvas.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        canvas.fill(rect)
        canvas.interpolationQuality = .high
        canvas.draw(image, in: rect)
        guard let flattened = canvas.makeImage() else { throw DocumentToolError.message("无法生成 JPEG。") }
        return flattened
    }

    private static func encode(_ image: CGImage, quality: Double) throws -> Data {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw DocumentToolError.message("无法创建 JPEG 编码器。")
        }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw DocumentToolError.message("JPEG 编码失败。") }
        return data as Data
    }

    static func measure(_ input: URL, byteLimit: Int, maxEdge: Int?, quality: Double, edits: ImageEdits = ImageEdits(), cancellation: BatchCancellation? = nil) throws -> CompressionSample {
        guard byteLimit > 0 else { throw DocumentToolError.message("请填写大于 0 的目标体积。") }
        let image = try edits.apply(to: ImageTranscoder.decode(input, maxEdge: maxEdge))
        let sourceBytes = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let bestQuality = min(1, max(0.1, quality))
        let minimumQuality = min(bestQuality, 0.5)
        var width = image.width
        var height = image.height
        while true {
            try cancellation?.check()
            let attempt: (CompressionSample?, Int) = try autoreleasepool {
                let pixels = try canvas(image, width: width, height: height)
                func sample(_ quality: Double) throws -> CompressionSample {
                    let data = try encode(pixels, quality: quality)
                    return CompressionSample(data: data, width: width, height: height, sourceBytes: sourceBytes, quality: quality)
                }
                let best = try sample(bestQuality)
                if best.data.count <= byteLimit { return (best, best.data.count) }
                var fit = try sample(minimumQuality)
                guard fit.data.count <= byteLimit else { return (nil, fit.data.count) }
                var upper = bestQuality
                for _ in 0..<6 {
                    let midpoint = (fit.quality + upper) / 2
                    let candidate = try sample(midpoint)
                    if candidate.data.count <= byteLimit { fit = candidate } else { upper = midpoint }
                }
                return (fit, fit.data.count)
            }
            if let result = attempt.0 { return result }
            guard max(width, height) > 1 else { throw DocumentToolError.message("即使缩到 1 像素仍超出目标，请提高体积上限。") }
            let ratio = min(0.85, max(0.15, sqrt(Double(byteLimit) / Double(attempt.1)) * 0.95))
            let nextEdge = max(1, Int(Double(max(width, height)) * ratio))
            let scale = Double(nextEdge) / Double(max(image.width, image.height))
            width = max(1, Int((Double(image.width) * scale).rounded()))
            height = max(1, Int((Double(image.height) * scale).rounded()))
        }
    }
}
