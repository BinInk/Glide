import AppKit
import ImageIO

func checkClipImageBatch(in scratch:URL) throws {
    let fm = FileManager.default, root = scratch.appendingPathComponent("batch-" + UUID().uuidString)
    try fm.createDirectory(at:root,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:root) }
    func png(_ w:Int,_ h:Int,_ r:CGFloat) -> Data {
        let c = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(red:r,green:0,blue:1-r,alpha:1)
        c.fill(CGRect(x:0,y:0,width:w,height:h))
        return NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.png,properties:[:])!
    }
    let blue = root.appendingPathComponent("blue.png"), other = root.appendingPathComponent("another.png")
    try png(48,21,0).write(to:blue)
    try png(62,20,0).write(to:other)
    let records = [
        ClipRecord(kind:.image,plain:nil,formats:[NSPasteboard.PasteboardType.png.rawValue:png(600,18,1)],title:"图片"),
        ClipRecord(kind:.files,plain:nil,files:[ShelfEntry(blue)!,ShelfEntry(other)!],title:"多图")
    ]
    let token = BatchCancellation()
    var rows = try ClipBatchRow.load(records,token:token)
    precondition(rows.count == 3 && rows[0].thumb.width <= 480)
    rows.swapAt(0,1)
    func prepare(_ kind:ClipBatchKind,_ name:String) throws -> ClipBatchExport {
        try ClipBatchExport(rows:rows,kind:kind,destination:root.appendingPathComponent(name),limit:4,token:token)
    }
    let strip = try prepare(.strip,"stack.png").publish { true }
    let image = try ImageTranscoder.decode(strip,maxEdge:nil)
    precondition(image.width == 600 && image.height == 59)
    let pixels = NSBitmapImageRep(cgImage:image)
    precondition(pixels.colorAt(x:300,y:5)!.blueComponent > 0.9 && pixels.colorAt(x:300,y:29)!.redComponent > 0.9)
    precondition(pixels.colorAt(x:5,y:5)!.alphaComponent == 0)
    let pdf = try prepare(.pdf,"stack.pdf").publish { true }
    let doc = CGPDFDocument(pdf as CFURL)!
    precondition(doc.numberOfPages == 3 && doc.page(at:1)!.getBoxRect(.mediaBox).width == 48 && doc.page(at:2)!.getBoxRect(.mediaBox).height == 18)
    let jpg = try prepare(.jpeg,"压缩").publish { true }
    for name in ["001.jpg","002.jpg","003.jpg"] {
        let file = jpg.appendingPathComponent(name)
        let data = try Data(contentsOf:file)
        precondition(data.count <= 4000 && data.starts(with:[0xff,0xd8]))
    }
    let collision = try prepare(.strip,"stack.png"), stale = try prepare(.pdf,"stale.pdf")
    precondition((try? collision.publish { true }) == nil)
    precondition((try? stale.publish { false }) == nil && !fm.fileExists(atPath:root.appendingPathComponent("stale.pdf").path))
    let replacement = try prepare(.strip,"replaced.png")
    try fm.moveItem(at:blue,to:root.appendingPathComponent("moved.png"))
    try png(48,21,1).write(to:blue)
    precondition((try? replacement.publish { true }) == nil)
    precondition((try? ClipBatchRow.load(records,token:token)) == nil)
    print("PASS: multi-image strip pixel order, PDF dimensions, target JPEG sizes, stale input, cancellation and no overwrite")
    token.cancel()
    precondition((try? stale.publish { true }) == nil)
}
