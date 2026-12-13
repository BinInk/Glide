import AppKit
import ScreenCaptureKit

/// Only committed rows appear in the preview. A failed match never changes
/// the reference frame, so the user can simply scroll back into overlap.
struct ScrollAssembly {
    enum Result: Equatable { case updated, stationary, recover, full }
    private(set) var pieces = [StitchPiece]()
    var height: Int { pieces.reduce(0) { $0 + $1.height } }
    var width: Int { pieces.first?.image.width ?? 0 }

    mutating func accept(_ image: CGImage) -> Result {
        let size = image.width * image.height
        guard size > 0, size <= 70_000_000 else { return .full }
        guard let last = pieces.last else {
            pieces = [StitchPiece(image:image,label:"滚动片段 1")]
            return .updated
        }
        guard image.width == width, image.height == last.image.height else { return .recover }
        if ScreenshotSeam.isStationary(last.image,image) { return .stationary }
        guard let seam = ScreenshotSeam.detect(last.image,image,live:true) else { return .recover }
        let delta = image.height - seam.bottomOfFirst - seam.topOfSecond
        guard delta > 0 else { return .stationary }
        let count = pieces.count
        // Coalesce small scroll steps. Until the tail has moved most of a
        // viewport, a newer frame includes every one of its contributed rows.
        if count >= 2, last.trimTop - delta >= max(image.height/5, 24) {
            pieces[count-1] = StitchPiece(image:image,label:last.label,trimTop:last.trimTop-delta)
        } else {
            guard count < 24, size*(count+1) <= 70_000_000 else { return .full }
            guard last.height > seam.bottomOfFirst else { return .recover }
            pieces[count-1].trimBottom = seam.bottomOfFirst
            pieces.append(StitchPiece(image:image,label:"滚动片段 \(count+1)",trimTop:seam.topOfSecond))
        }
        return .updated
    }

    func thumbnail() throws -> CGImage {
        try ScreenshotComposer.render(pieces,style:.plain,scale:min(1,388/CGFloat(max(1,width)),920/CGFloat(max(1,height))))
    }
}

/// The stream output queue owns the accumulator. Never hold an IOSurface
/// after a sample callback, or WindowServer will run out of writable surfaces.
final class LiveScrollFeed: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label:"local.mackit.scroll.frames",qos:.userInitiated)
    private var assembly = ScrollAssembly()
    private var unresolved = false
    private var ended = false
    enum Change {
        case advanced(ScrollAssembly,CGImage)
        case overlap(Bool)
        case stopped(String)
    }
    let update: (Change) -> Void
    init(_ update: @escaping (Change) -> Void) { self.update = update }
    private func send(_ change: Change) {
        DispatchQueue.main.async { [update] in update(change) }
    }
    static func copyImage(_ buffer: CVPixelBuffer) -> CGImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer,.readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer), width > 0, height > 0,
              width*height <= 70_000_000, stride >= width*4,
              let bytes = CFDataCreate(nil,base.assumingMemoryBound(to:UInt8.self),height*stride),
              let provider = CGDataProvider(data:bytes) else { return nil }
        let info = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue))
        return CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:stride,
                       space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:info,provider:provider,
                       decode:nil,shouldInterpolate:false,intent:.defaultIntent)
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !ended, type == .screen, sample.isValid,
              let meta = (CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]])?.first,
              let status = meta[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let pixelBuffer = sample.imageBuffer, let image = Self.copyImage(pixelBuffer) else { return }
        switch assembly.accept(image) {
        case .stationary:
            if unresolved { unresolved = false; send(.overlap(true)) }
        case .recover:
            if !unresolved { unresolved = true; send(.overlap(false)) }
        case .updated:
            unresolved = false
            do { send(.advanced(assembly,try assembly.thumbnail())) }
            catch { ended = true; send(.stopped("预览生成失败，已保留上一次的长图。")) }
        case .full:
            ended = true
            send(.stopped("已达到长图大小上限，请先导出这一段。"))
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        send(.stopped("滚动截图已停止。"+error.localizedDescription))
    }
}
