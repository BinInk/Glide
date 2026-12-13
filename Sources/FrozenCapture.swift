import AppKit
import ImageIO

struct FrozenDisplay {
    let displayID: CGDirectDisplayID
    let size: CGSize
    let image: CGImage
    var targets: [CaptureTarget] = []

    func png(in region: ScreenRegion) -> Data? {
        guard region.displayID == displayID, size.width > 0, size.height > 0,
              region.localRect.width >= 1, region.localRect.height >= 1,
              CGRect(origin:.zero,size:size).contains(region.localRect) else { return nil }
        let rect = region.localRect
        let pixels = CGRect(x:rect.minX*CGFloat(image.width)/size.width,
                            y:(size.height-rect.maxY)*CGFloat(image.height)/size.height,
                            width:rect.width*CGFloat(image.width)/size.width,
                            height:rect.height*CGFloat(image.height)/size.height).integral
        guard let crop = image.cropping(to:pixels) else { return nil }
        // Render the crop into an independent, tightly owned bitmap. Subimages can
        // retain the display's full stride, color encoding or deferred decoder.
        let rgb = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name:CGColorSpace.sRGB)!
        guard let bitmap = CGContext(data:nil,width:crop.width,height:crop.height,bitsPerComponent:8,bytesPerRow:0,
                                     space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.interpolationQuality = .none
        bitmap.setBlendMode(.copy)
        bitmap.draw(crop,in:CGRect(x:0,y:0,width:crop.width,height:crop.height))
        let data = NSMutableData()
        guard let flattened = bitmap.makeImage(),
              let dest = CGImageDestinationCreateWithData(data,"public.png" as CFString,1,nil) else { return nil }
        CGImageDestinationAddImage(dest,flattened,nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

enum FrozenCapture {
    /// Own the compressed bytes and finish decoding before unlinking the temporary PNG.
    static func readImage(_ file:URL) -> CGImage? {
        guard let data = try? Data(contentsOf:file),
              let source = CGImageSourceCreateWithData(data as CFData,nil),
              let image = CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source,0) == .statusComplete else { return nil }
        return image
    }
    /// Capture before presenting any key window, so menus and popovers survive.
    static func capture(detectWindows: Bool = false, completion: @escaping (Result<[CGDirectDisplayID:FrozenDisplay],Error>) -> Void) {
        let screens = NSScreen.screens.compactMap { screen -> (CGDirectDisplayID,CGSize,String)? in
            guard let id = ScreenRegion.displayID(screen),
                  let argument = ScreenRegion(displayID:id,localRect:CGRect(origin:.zero,size:screen.frame.size)).argument else { return nil }
            return (id,screen.frame.size,argument)
        }
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { () throws -> [CGDirectDisplayID:FrozenDisplay] in
                let windows = detectWindows ? CaptureWindow.snapshot() : []
                var frames = [CGDirectDisplayID:FrozenDisplay]()
                for (id,size,argument) in screens {
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
                    defer { try? FileManager.default.removeItem(at:file) }
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
                    process.arguments = [argument,"-x","-t","png",file.path]
                    try process.run()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0,
                          let image = readImage(file) else {
                        throw DocumentToolError.message("无法冻结屏幕，请检查录屏权限后重试。")
                    }
                    let targets = CaptureTarget.targets(windows,display:CGDisplayBounds(id),size:size)
                    frames[id] = FrozenDisplay(displayID:id,size:size,image:image,targets:targets)
                }
                guard !frames.isEmpty else { throw DocumentToolError.message("当前没有可截图的显示器。") }
                return frames
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
