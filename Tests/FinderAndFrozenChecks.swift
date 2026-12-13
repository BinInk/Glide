import AppKit

func checkFinderAndFrozenCapture() throws {
    var actions = FinderActionMap()
    func request(_ directory:String) -> URL {
        var url = URLComponents()
        url.scheme = "mackit-local"; url.host = "create"
        url.queryItems = [.init(name:"type",value:"md"),.init(name:"directory",value:directory)]
        return url.url!
    }
    let first = request("/tmp/第一个 & 文件夹"), second = request("/tmp/second")
    let item = NSMenuItem(title:"Markdown",action:nil,keyEquivalent:"")
    item.tag = actions.register(first)
    _ = actions.register(second)
    // Emulate Finder's supported-property copy: the arbitrary represented object is gone.
    let received = NSMenuItem(title:item.title,action:item.action,keyEquivalent:"")
    received.tag = item.tag
    precondition(received.representedObject == nil && actions.url(for:received.tag) == first,
        "A copied Finder menu item must still route to its original folder")
    precondition(actions.url(for:0) == nil)

    let context = CGContext(data:nil,width:400,height:240,bitsPerComponent:8,bytesPerRow:1600,
        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray:1,alpha:1)); context.fill(CGRect(x:0,y:0,width:400,height:240))
    // A visible menu in a 2× screen snapshot, before focus changes dismiss it.
    context.setFillColor(CGColor(red:1,green:0,blue:0,alpha:1))
    context.fill(CGRect(x:40,y:60,width:100,height:80))
    let snapshot = FrozenDisplay(displayID:7,size:CGSize(width:200,height:120),image:context.makeImage()!)
    // The live screen changes; the selection/export must still use the frozen image.
    context.setFillColor(CGColor(gray:0,alpha:1)); context.fill(CGRect(x:0,y:0,width:400,height:240))
    let region = ScreenRegion(displayID:7,localRect:CGRect(x:20,y:30,width:50,height:40))
    let png = snapshot.png(in:region)!
    let crop = NSBitmapImageRep(data:png)!
    let expected = NSBitmapImageRep(cgImage:snapshot.image).colorAt(x:90,y:140)!.usingColorSpace(.sRGB)!
    precondition(crop.pixelsWide == 100 && crop.pixelsHigh == 80)
    for point in [(0,0),(99,0),(0,79),(99,79),(50,40)] {
        let color = crop.colorAt(x:point.0,y:point.1)!.usingColorSpace(.sRGB)!
        precondition(color == expected && color.redComponent > 0.9,
            "Frozen menu pixels must survive focus changes and Retina coordinate conversion")
    }
    precondition(snapshot.png(in:ScreenRegion(displayID:8,localRect:region.localRect)) == nil)
    precondition(snapshot.png(in:ScreenRegion(displayID:7,localRect:CGRect(x:190,y:0,width:20,height:40))) == nil)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
    let original = NSBitmapImageRep(cgImage:snapshot.image).representation(using:.png,properties:[:])!
    try original.write(to:file,options:.withoutOverwriting)
    let frozen = FrozenCapture.readImage(file)!
    try FileManager.default.removeItem(at:file)
    let afterDelete = FrozenDisplay(displayID:7,size:snapshot.size,image:frozen)
    let recovered = NSBitmapImageRep(data:afterDelete.png(in:region)!)!
    precondition(recovered.pixelsWide == 100 && recovered.pixelsHigh == 80)
    precondition(recovered.colorAt(x:50,y:40)!.usingColorSpace(.sRGB)!.redComponent > 0.9)
    print("PASS: decoded capture remains usable after removal of temporary file")
    print("PASS: Finder menu property-copy routing, original folder snapshot and frozen Retina menu pixels")
}
