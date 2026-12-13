import AppKit
import ImageIO
import UniformTypeIdentifiers

func checkQuickCapture(in scratch: URL) throws {
    // All corners, a tiny selection and a selection covering the full display.
    for bounds in [CGRect(x:0,y:0,width:1440,height:900),CGRect(x:-1280,y:140,width:1280,height:720),CGRect(x:0,y:0,width:480,height:320)] {
        let selections = [CGRect(x:bounds.minX,y:bounds.minY,width:3,height:3),
                          CGRect(x:bounds.maxX-5,y:bounds.maxY-5,width:5,height:5),bounds]
        for selection in selections {
            let toolbar = CaptureToolbarLayout.frame(selection:selection,bounds:bounds,size:CGSize(width:610,height:110))
            precondition(bounds.contains(toolbar),"Capture controls must stay on the selected display")
        }
    }

    let space = CGColorSpace(name:CGColorSpace.sRGB)!
    let source = CGContext(data:nil,width:96,height:80,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Asymmetric, high frequency content detects reversed Y coordinates and genuine pixelation.
    for y in 0..<80 {
        for x in 0..<96 {
            source.setFillColor(CGColor(red:CGFloat((x+y)%2),green:CGFloat(y)/80,blue:CGFloat(x)/96,alpha:1))
            source.fill(CGRect(x:x,y:y,width:1,height:1))
        }
    }
    let original = source.makeImage()!
    let data = NSMutableData()
    let writer = CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil)!
    CGImageDestinationAddImage(writer,original,nil)
    precondition(CGImageDestinationFinalize(writer))
    let model = AnnotationModel()
    precondition(model.load(data as Data))
    let shortcutWindow = QuickCaptureWindow(contentRect:CGRect(x:0,y:0,width:120,height:90),styleMask:.borderless,backing:.buffered,defer:false)
    shortcutWindow.captureModel = model
    func key(_ text:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:shortcutWindow.windowNumber,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)!
    }
    shortcutWindow.keyDown(with:key("m",46))
    precondition(model.tool == .mosaic,"The first tool key must work before the canvas takes focus")
    var saves = 0, copies = 0
    shortcutWindow.saveCapture = { saves += 1 }
    shortcutWindow.copyCapture = { copies += 1 }
    precondition(shortcutWindow.performKeyEquivalent(with:key("s",1,.command)) && saves == 1)
    precondition(shortcutWindow.performKeyEquivalent(with:key("\r",36,.command)) && copies == 1)
    let textInput = NSTextView(frame:CGRect(x:0,y:0,width:100,height:50))
    shortcutWindow.contentView = textInput
    shortcutWindow.makeFirstResponder(textInput)
    shortcutWindow.keyDown(with:key("a",0))
    precondition(model.tool == .mosaic,"Typing a letter must not switch tools")
    precondition(shortcutWindow.performKeyEquivalent(with:key("s",1,.command)) && saves == 2,
        "Saving must remain available while entering a text annotation")
    let mark = ImageMark(tool:.mosaic,color:.ink,start:CGPoint(x:8,y:9),end:CGPoint(x:48,y:33),width:4)
    model.add(mark)
    let output = try model.png()
    let decoded = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(output as CFData,nil)!,0,nil)!
    func rgba(_ image: CGImage) -> Data {
        let c = CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        return Data(bytes:c.data!,count:image.width*image.height*4)
    }
    let before = rgba(model.image!), after = rgba(decoded)
    precondition(before != after,"Mosaic must actually change exported pixels")
    // CGImage crop coordinates start at the top of the bitmap.
    let outside = CGRect(x:55,y:0,width:40,height:80)
    precondition(rgba(model.image!.cropping(to:outside)!) == rgba(decoded.cropping(to:outside)!),"Mosaic must not change pixels outside its rectangle")
    let target = CGRect(x:8,y:80-33,width:40,height:24)
    precondition(rgba(model.image!.cropping(to:target)!) != rgba(decoded.cropping(to:target)!),"Mosaic must affect the selected rectangle, not its vertical mirror")
    model.undo()
    let undone = try model.png()
    precondition(rgba(CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(undone as CFData,nil)!,0,nil)!) == before)
    model.redo()
    let project = scratch.appendingPathComponent("mosaic.mackitshot")
    try model.writeProject(to:project)
    let restored = AnnotationModel()
    try restored.readProject(at:project)
    let restoredPNG = try restored.png()
    precondition(restored.marks == model.marks && restoredPNG == output)
    try output.write(to:scratch.appendingPathComponent("mosaic-output.png"))

    if let screen = NSScreen.main, let displayID = ScreenRegion.displayID(screen) {
        let recorder = ScreenRecorder(draftFolder:scratch.appendingPathComponent("quick-recording"))
        let region = ScreenRegion(displayID:displayID,localRect:CGRect(x:10,y:20,width:120,height:90))
        precondition(recorder.useRegion(region))
        precondition(recorder.selection.scope == .region && recorder.selection.displayID == displayID)
        precondition(recorder.selection.region == CGRect(x:10,y:screen.frame.height-110,width:120,height:90))
        precondition(!recorder.useRegion(ScreenRegion(displayID:displayID,localRect:CGRect(x:-10,y:0,width:30,height:30))))
    }
    print("PASS: capture toolbar edge placement, pixelated PNG, undo/project restoration and shared recording region")
}
