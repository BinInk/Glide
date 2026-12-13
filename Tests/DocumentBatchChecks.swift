import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

func checkDocumentBatchEdits(in folder: URL) throws {
    let fm = FileManager.default
    let webp = folder.appendingPathComponent("静图.webp")
    let animated = folder.appendingPathComponent("动画.webp")
    try Data(base64Encoded: "UklGRiIAAABXRUJQVlA4TBUAAAAvA0AAEA8Q8x8DGAwCSVu87Y/of3AA")!.write(to: webp)
    try Data(base64Encoded: "UklGRoYAAABXRUJQVlA4WAoAAAASAAAAAwAAAQAAQU5JTQYAAAAAAAAAAABBTk1GKgAAAAEAAAAAAAAAAAEAACwBAAJWUDhMEQAAAC8AQAAQDxDzHwMYjAmI6H8IAEFOTUYoAAAAAAAAAAAAAwAAAQAALAEAAFZQOEwPAAAALwNAAAAHUMCI/gciov8BAA==")!.write(to: animated)
    let png = try ImageTranscoder.convert(webp, into: folder, format: .png, quality: 1)
    let image = NSBitmapImageRep(data: try Data(contentsOf: png))!
    precondition(image.pixelsWide == 4 && image.pixelsHigh == 2 && image.hasAlpha)
    precondition(image.colorAt(x: 0, y: 0)!.alphaComponent < 0.01)
    if ImageOutput.heic.writable {
        let heic = try ImageTranscoder.convert(webp, into: folder, format: .heic, quality: 1)
        let decoded = NSBitmapImageRep(data: try Data(contentsOf: heic))!
        precondition(decoded.hasAlpha && decoded.colorAt(x: 0, y: 0)!.alphaComponent < 0.02)
    }
    do { _ = try ImageTranscoder.convert(animated, into: folder, format: .png, quality: 1); preconditionFailure("Silently flattened animation") }
    catch { precondition(error.localizedDescription.contains("多帧")) }
    let fixture = folder.appendingPathComponent("原始定位.jpg")
    let canvas = CGContext(data: nil, width: 240, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    canvas.setFillColor(red: 0.1, green: 0.5, blue: 0.7, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: 240, height: 120))
    let writer = CGImageDestinationCreateWithURL(fixture as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(writer, canvas.makeImage()!, [kCGImagePropertyOrientation: 6,
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 31.2, kCGImagePropertyGPSLatitudeRef: "N",
                                        kCGImagePropertyGPSLongitude: 121.5, kCGImagePropertyGPSLongitudeRef: "E"]] as CFDictionary)
    precondition(CGImageDestinationFinalize(writer))
    let rotated = try ImageTranscoder.decode(fixture, maxEdge: nil)
    precondition(rotated.width == 120 && rotated.height == 240)
    for format in [ImageOutput.png, .heic] where format.writable {
        let output = try ImageTranscoder.convert(fixture, into: folder, format: format, quality: 0.8,
                                                 edits: ImageEdits(turns: 1, crop: .square, watermark: "发布稿"))
        let source = CGImageSourceCreateWithURL(output as CFURL, nil)!
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        precondition(props[kCGImagePropertyGPSDictionary] == nil && props[kCGImagePropertyPixelWidth] as? Int == 120
                     && props[kCGImagePropertyPixelHeight] as? Int == 120)
        precondition(props[kCGImagePropertyProfileName] != nil)
    }
    let token = BatchCancellation(); token.cancel()
    let existing = try fm.contentsOfDirectory(atPath: folder.path).count
    do { _ = try ImageTranscoder.convert(png, into: folder, format: .jpeg, quality: 1, cancellation: token); preconditionFailure() } catch {}
    let after = try fm.contentsOfDirectory(atPath: folder.path).count
    precondition(existing == after)

    let pdf = folder.appendingPathComponent("手册与链接.pdf")
    let doc = PDFDocument()
    for size in [CGSize(width: 280, height: 160), CGSize(width: 120, height: 220)] {
        let image = NSImage(cgImage: rotated, size: size)
        let page = PDFPage(image: image)!
        page.setBounds(CGRect(origin: .zero, size: size), for: .mediaBox)
        let link = PDFAnnotation(bounds: CGRect(x: 12, y: 20, width: 40, height: 15), forType: .link, withProperties: nil)
        link.url = URL(string: "https://example.org/test")
        page.addAnnotation(link)
        doc.insert(page, at: doc.pageCount)
    }
    let jump = PDFAnnotation(bounds: CGRect(x: 16, y: 48, width: 60, height: 18), forType: .link, withProperties: nil)
    jump.action = PDFActionGoTo(destination: PDFDestination(page: doc.page(at: 1)!, at: CGPoint(x: 10, y: 80)))
    doc.page(at: 0)!.addAnnotation(jump)
    precondition(doc.write(to: pdf, withOptions: [.saveImagesAsJPEGOption: true]))
    let pages = try PDFWork.entries(for: pdf)
    let token2 = BatchCancellation()
    for task in [PDFTask.merge, .compress] {
        let output = try PDFWork.export(pages.reversed(), task: task, directory: folder, cancellation: token2)
        let result = PDFDocument(url: output)!
        precondition(result.pageCount == 2 && result.page(at: 0)!.bounds(for: .mediaBox).height == 220)
        precondition(result.page(at: 0)!.annotations.contains { $0.url?.absoluteString == "https://example.org/test" })
        let destination = result.page(at: 1)!.annotations.compactMap { ($0.action as? PDFActionGoTo)?.destination.page ?? $0.destination?.page }.first
        precondition(destination != nil && result.index(for: destination!) == 0, "Page jump lost after reordering")
    }
    let split = try PDFWork.export(pages, task: .split, directory: folder, cancellation: token2)
    let parts = try fm.contentsOfDirectory(at: split, includingPropertiesForKeys: nil)
    precondition(parts.count == 2 && parts.allSatisfy { PDFDocument(url: $0)?.pageCount == 1 })
    let files = try PDFWork.export(pages, task: .extract, directory: folder, cancellation: token2)
    let extracted = try fm.contentsOfDirectory(at: files, includingPropertiesForKeys: nil)
    precondition(!extracted.isEmpty && extracted.allSatisfy { NSImage(contentsOf: $0) != nil })
    let locked = folder.appendingPathComponent("加密.pdf")
    precondition(doc.write(to: locked, withOptions: [.userPasswordOption: "fixture-user", .ownerPasswordOption: "fixture-owner"]))
    do { _ = try PDFWork.entries(for: locked); preconditionFailure("Accepted protected PDF") } catch {}
}
