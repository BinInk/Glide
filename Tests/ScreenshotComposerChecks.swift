import AppKit

func checkScreenshotComposition(_ folder: URL) throws {
    let textContext = CGContext(data:nil,width:828,height:1280,bitsPerComponent:8,bytesPerRow:828*4,
        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    textContext.setFillColor(CGColor(gray:1,alpha:1)); textContext.fill(CGRect(x:0,y:0,width:828,height:1280))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext:textContext,flipped:false)
    for row in 0..<48 {
        let line = String(format:"%03d | Sample row %d | Marker %05d | local test document",row,row,row*row+17)
        (line as NSString).draw(at:CGPoint(x:8,y:1250-row*26),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:22,weight:.regular),.foregroundColor:NSColor.black])
    }
    NSGraphicsContext.restoreGraphicsState()
    let textImage = textContext.makeImage()!
    let textFirst = textImage.cropping(to:CGRect(x:0,y:0,width:828,height:640))!
    for shift in [160,352] {
        let textNext = textImage.cropping(to:CGRect(x:0,y:shift,width:828,height:640))!
        let seam = ScreenshotSeam.detect(textFirst,textNext)
        precondition(seam != nil && seam!.topOfSecond+seam!.bottomOfFirst == 640-shift,
            "Real text rows must align without duplicated or missing lines")
    }
    let width = 96, firstHeight = 180, secondHeight = 180, offset = 96, header = 12, footer = 8
    func source(start: Int, count: Int, chrome: Bool) -> Data {
        let ctx = CGContext(data:nil,width:width,height:count,bitsPerComponent:8,bytesPerRow:width*4,
                            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        for row in 0..<count {
            var seed = UInt64(start+row) &* 2_654_435_761 &+ 1
            if chrome && row < header { seed = UInt64(row)+8661 }
            if chrome && row >= count-footer { seed = UInt64(row)+15_774 }
            for col in 0..<(width/4) {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1442695040888963407
                ctx.setFillColor(CGColor(red:CGFloat(seed&255)/255,green:CGFloat((seed>>12)&255)/255,blue:CGFloat((seed>>28)&255)/255,alpha:1))
                ctx.fill(CGRect(x:col*4,y:count-row-1,width:4,height:1))
            }
        }
        return NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!
    }
    let a = source(start:0,count:firstHeight,chrome:true), b = source(start:offset,count:secondHeight,chrome:true)
    let firstImage = NSBitmapImageRep(data:a)!.cgImage!
    let nextImage = NSBitmapImageRep(data:b)!.cgImage!
    precondition(ScreenshotSeam.isStationary(firstImage,firstImage))
    precondition(!ScreenshotSeam.isStationary(firstImage,nextImage))
    let caret = CGContext(data:nil,width:width,height:firstHeight,bitsPerComponent:8,bytesPerRow:width*4,
        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    caret.draw(firstImage,in:CGRect(x:0,y:0,width:width,height:firstHeight))
    caret.setFillColor(CGColor(gray:0,alpha:1)); caret.fill(CGRect(x:2,y:20,width:1,height:5))
    precondition(ScreenshotSeam.isStationary(firstImage,caret.makeImage()!),"A blinking caret must not create a duplicate scrolling page")
    let composer = ScreenshotComposer()
    try composer.add(a,label:"第一页")
    try composer.add(b,label:"第二页")
    composer.autoTrim()
    precondition(composer.pieces[0].trimBottom == footer && composer.pieces[1].trimTop == firstHeight-offset-footer)
    precondition(composer.width == width && composer.height == firstHeight+offset)
    let suiteForExport = "MacKit.ComposerExport." + UUID().uuidString
    let exportPreferences = UserDefaults(suiteName:suiteForExport)!
    defer { exportPreferences.removePersistentDomain(forName:suiteForExport) }
    let workbench = Workbench(board:NSPasteboard.withUniqueName(),preferences:exportPreferences,
        recorder:ScreenRecorder(draftFolder:folder.appendingPathComponent("composer-drafts")),
        clipboardStore:folder.appendingPathComponent("composer-history.sqlite3"))
    let composedData = try composer.png()
    precondition(workbench.shots.composer.onExport(composedData))
    precondition(workbench.annotation.image?.height == firstHeight+offset,
        "Generating a stitched result must put the long image on the editable canvas")
    let stitched = try NSBitmapImageRep(data:composer.png())!
    let originalB = NSBitmapImageRep(data:b)!
    for x in stride(from:0,to:width,by:9) {
        for y in 0..<secondHeight where y >= composer.pieces[1].trimTop {
            precondition(stitched.colorAt(x:x,y:y+offset) == originalB.colorAt(x:x,y:y), "拼接丢失或重复了内容")
        }
    }
    composer.style = .card
    precondition(composer.width == width+64 && composer.height == firstHeight+offset+64+24)
    composer.remove()
    precondition(composer.pieces.count == 1)
    composer.reset()
    let white = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:firstHeight,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let single = white.representation(using:.png,properties:[:])!
    try composer.add(single,label:"空白1"); try composer.add(single,label:"空白2")
    composer.autoTrim()
    precondition(composer.message.contains("无法可靠对齐") && composer.pieces.count == 2)
    composer.trim(top:50,bottom:2)
    precondition(composer.pieces[1].height == firstHeight-52)

    let suite = "MacKit.ShotArchiveTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let library = folder.appendingPathComponent("图库")
    let app = ScreenshotSession(preferences:prefs,folder:library)
    app.remember(a)
    precondition(!FileManager.default.fileExists(atPath:library.path))
    app.setPersistence(true)
    app.remember(b)
    app.archive.flush()
    let reloaded = ScreenshotSession(preferences:prefs,folder:library)
    precondition(reloaded.recent.count == 1 && reloaded.selected?.png == b)
    reloaded.removeSelected()
    reloaded.archive.flush()
    let afterDelete = try FileManager.default.contentsOfDirectory(atPath:library.path)
    precondition(afterDelete.isEmpty)
    reloaded.remember(a); reloaded.archive.flush()
    let only = try FileManager.default.contentsOfDirectory(at:library,includingPropertiesForKeys:nil)[0]
    try FileManager.default.setAttributes([.modificationDate:Date().addingTimeInterval(-40*86400)],ofItemAtPath:only.path)
    let expired = ScreenshotSession(preferences:prefs,folder:library)
    precondition(expired.recent.isEmpty && !FileManager.default.fileExists(atPath:only.path))
    expired.remember(b); expired.setPersistence(false); expired.archive.flush()
    let afterDisable = try FileManager.default.contentsOfDirectory(atPath:library.path)
    precondition(afterDisable.isEmpty)
}
