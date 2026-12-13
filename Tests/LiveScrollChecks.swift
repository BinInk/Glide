import AppKit
import CoreVideo

func checkLiveScrolling() throws {
    let w = 572, h = 420, total = 2800
    let bitmap = CGContext(data:nil,width:w,height:total,bitsPerComponent:8,bytesPerRow:w*4,
                           space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    bitmap.setFillColor(CGColor(gray:1,alpha:1))
    bitmap.fill(CGRect(x:0,y:0,width:w,height:total))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext:bitmap,flipped:false)
    for row in 0..<92 {
        let line = String(format:"%02d   骑行记录 · 途经第 %d 站   %d 米      %d",row,row,row*17+11,row*row)
        (line as NSString).draw(at:CGPoint(x:8,y:total-row*30-27),
                                withAttributes:[.font:NSFont.systemFont(ofSize:20),.foregroundColor:NSColor.black])
    }
    NSGraphicsContext.restoreGraphicsState()
    let page = bitmap.makeImage()!
    func frame(_ y:Int) -> CGImage { page.cropping(to:CGRect(x:0,y:y,width:w,height:h))! }
    var assembly = ScrollAssembly()
    let steps = [0,5,21,62,101,200,312,318,349,371,413,483,552,682,790,812,864,934,992,1144,1252,1395,1503]
    for y in steps {
        let decision = assembly.accept(frame(y))
        precondition(decision == .updated && assembly.height == h+y,"Scroll mismatch at \(y), \(decision), \(assembly.height)")
        precondition(assembly.accept(frame(y)) == .stationary)
    }
    let count = assembly.pieces.count
    precondition(count < 9 && assembly.accept(frame(2200)) == .recover && assembly.height == 1923)
    precondition(assembly.accept(frame(1654)) == .updated && assembly.height == 2074)
    let preview = try assembly.thumbnail()
    precondition(preview.height <= 920 && preview.width <= 388)
    let encoded = try ScreenshotComposer.png(assembly.pieces,style:.plain)
    let result = NSBitmapImageRep(data:encoded)!
    let full = NSBitmapImageRep(cgImage:page)
    precondition(result.pixelsWide == w && result.pixelsHigh == assembly.height)
    for y in stride(from:0,to:assembly.height,by:3) {
        for x in stride(from:0,to:w,by:13) {
            precondition(result.colorAt(x:x,y:y) == full.colorAt(x:x,y:y),"Missing/duplicate rows at \(x),\(y)")
        }
    }
    let composer = ScreenshotComposer()
    composer.style = .card
    composer.loadSession(assembly.pieces,note:"保留")
    precondition(composer.height == assembly.height && composer.style == .plain && composer.preview != nil)
    while !composer.pieces.isEmpty { composer.remove() }
    precondition(composer.message.isEmpty && composer.preview == nil)
    print("PASS: live scroll 24 accepted positions, stationary duplicates ignored, gap recovery, \(count) retained pieces before recovery, 572x2074 row-checked PNG and clean review")

    // Real reproduction: a narrow crop of TextEdit line numbers and times,
    // then a sudden return to the start. Previously row 20 was followed by 05.
    let narrow = CGContext(data:nil,width:218,height:2200,bitsPerComponent:8,bytesPerRow:0,
                           space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    narrow.setFillColor(CGColor(gray:1,alpha:1))
    narrow.fill(CGRect(x:0,y:0,width:218,height:2200))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext:narrow,flipped:false)
    for line in 1...37 {
        let label = String(format:"%02d      %02d:%02d",line,8+line/6,10*(line%6))
        (label as NSString).draw(at:CGPoint(x:10,y:2200-45-(line-1)*58),
            withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:22,weight:.regular),.foregroundColor:NSColor.black])
    }
    NSGraphicsContext.restoreGraphicsState()
    let ticks = narrow.makeImage()!
    var times = ScrollAssembly()
    func column(_ start:Int) -> CGImage { ticks.cropping(to:CGRect(x:0,y:start,width:218,height:722))! }
    for y in [0,124,248,360,496,646,774] {
        let result = times.accept(column(y))
        precondition(result == .updated && times.height == 722+y,"Incorrect time-column match: \(y), \(result)")
    }
    for y in [516,246,0,430] {
        precondition(times.accept(column(y)) == .recover && times.height == 1496,"Scrolling up must not duplicate the time column")
    }
    precondition(times.accept(column(774)) == .stationary && times.accept(column(997)) == .updated && times.height == 1719)
    print("PASS: 218x722 sparse times, multiple reverse scrolls and jump to top refused, recovery without repeating rows")

    var buffer: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil,235,117,kCVPixelFormatType_32BGRA,nil,&buffer) == kCVReturnSuccess)
    let storage = buffer!
    func fill(_ byte: UInt8) {
        CVPixelBufferLockBaseAddress(storage,[])
        memset(CVPixelBufferGetBaseAddress(storage)!,Int32(byte),CVPixelBufferGetBytesPerRow(storage)*117)
        CVPixelBufferUnlockBaseAddress(storage,[])
    }
    fill(255)
    let image = LiveScrollFeed.copyImage(storage)!
    fill(0)
    precondition(image.width == 235 && image.height == 117 && NSBitmapImageRep(cgImage:image).colorAt(x:2,y:13)!.alphaComponent == 1)
    let bounds = CGRect(x:-1680,y:-90,width:1680,height:1020)
    for r in [CGRect(x:-1610,y:55,width:800,height:700),CGRect(x:-1280,y:30,width:1260,height:700),
              CGRect(x:-1630,y:417,width:1590,height:350),bounds] {
        let panel = ScrollPreview.placement(selection:r,screen:bounds)
        precondition(bounds.contains(panel))
        if r != bounds { precondition(!panel.intersects(r)) }
    }
    print("PASS: retained stream pixels survive buffer reuse, right/left/below/full-width panel placement on negative display")
}
