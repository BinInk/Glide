import AppKit
import ImageIO

func checkTargetCompression(in scratch: URL) throws {
    let width = 800
    let height = 560
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32)!
    var state: UInt32 = 17
    let pixels = bitmap.bitmapData!
    for index in 0..<(width * height) {
        state = state &* 1_664_525 &+ 1_013_904_223
        for channel in 0..<3 { pixels[index * 4 + channel] = UInt8(truncatingIfNeeded: state >> (8 * channel)) }
        pixels[index * 4 + 3] = 255
    }
    let png = bitmap.representation(using: .png, properties: [:])!
    let src = scratch.appendingPathComponent("透明底测试.png")
    try png.write(to: src, options: .withoutOverwriting)
    let model = ImageToolsModel()
    model.add([src])
    model.format = .jpeg
    model.limitBytes = true
    model.targetKilobytes = "12"
    model.maxEdgeText = "640"
    func waitUntil(_ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(8)
        while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(done())
    }
    model.previewCompression()
    waitUntil { !model.previewing }
    let sample = model.preview!
    precondition(sample.data.count <= 12_000 && sample.width < 640 && sample.sourceBytes == png.count)
    model.export(into: scratch)
    waitUntil { !model.working }
    let dest = model.items[0].output!
    let result = try Data(contentsOf: dest)
    precondition(result == sample.data && result.starts(with: [0xFF, 0xD8]))
    let outImage = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(dest as CFURL, nil)!, 0, nil)!
    precondition(outImage.width == sample.width && outImage.height == sample.height)
    let original = try Data(contentsOf: src)
    precondition(original == png)
    model.targetKilobytes = "0"
    model.export(into: scratch)
    precondition(!model.working && model.items[0].output == dest && model.message.contains("上限"))
    do {
        _ = try ImageTranscoder.convert(src, into: scratch, format: .jpeg, quality: 0.95, byteLimit: 5)
        preconditionFailure("Impossible target must fail")
    } catch { precondition(error.localizedDescription.contains("超出目标")) }
    let remaining = try FileManager.default.contentsOfDirectory(atPath: scratch.path)
    precondition(!remaining.contains(where: { $0.hasPrefix(".mackit-") }))
}
