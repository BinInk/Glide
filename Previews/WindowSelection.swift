import AppKit

// The same AppKit view used by the picker, over local sample material only.
func renderWindowSelection(_ window:NSWindow, png:Data, theme:String) throws {
    let bounds = CGRect(x:0,y:0,width:840,height:582)
    let selection = CGRect(x:95,y:47,width:648,height:394)
    let bitmap = CGContext(data:nil,width:Int(bounds.width)*2,height:Int(bounds.height)*2,bitsPerComponent:8,
                           bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                           bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    bitmap.scaleBy(x:2,y:2)
    bitmap.setFillColor(CGColor(gray:theme == "浅色" ? 0.82:0.27,alpha:1))
    bitmap.fill(bounds)
    bitmap.saveGState()
    bitmap.setShadow(offset:CGSize(width:0,height:-5),blur:18,color:CGColor(gray:0,alpha:0.22))
    bitmap.setFillColor(CGColor(gray:0.96,alpha:1))
    bitmap.addPath(CGPath(roundedRect:selection,cornerWidth:10,cornerHeight:10,transform:nil))
    bitmap.fillPath()
    bitmap.restoreGState()
    bitmap.addPath(CGPath(roundedRect:selection,cornerWidth:10,cornerHeight:10,transform:nil))
    bitmap.clip()
    let document = try AnnotationModel.decode(png)
    bitmap.draw(document,in:CGRect(origin:selection.origin,size:CGSize(width:selection.width,height:360)))
    bitmap.setFillColor(CGColor(gray:0.61,alpha:1))
    for i in 0..<3 {
        bitmap.fillEllipse(in:CGRect(x:selection.minX+14+CGFloat(i)*17,y:selection.maxY-22,width:10,height:10))
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext:bitmap,flipped:false)
    ("骑行手记.pdf" as NSString).draw(at:CGPoint(x:selection.minX+76,y:selection.maxY-25),
        withAttributes:[.font:NSFont.systemFont(ofSize:12,weight:.medium),.foregroundColor:NSColor.darkGray])
    NSGraphicsContext.restoreGraphicsState()
    let canvas = RegionCanvas(frame:bounds)
    canvas.quick = true
    canvas.scale = 2
    canvas.background = bitmap.makeImage()
    let item = CaptureWindow(id:1,pid:41,bounds:ScreenRegion.quartzRect(selection,localSize:bounds.size,display:bounds))
    canvas.targets = CaptureTarget.targets([item],display:bounds,size:bounds.size)
    canvas.installModes()
    window.contentView = canvas
    window.setContentSize(bounds.size)
    window.orderFront(nil)
    for (label,pointer) in [("悬停窗口",CGPoint(x:230,y:210)),("悬停桌面",CGPoint(x:51,y:130))] {
        canvas.track(pointer)
        precondition(canvas.hover?.rect == (label == "悬停窗口" ? selection : bounds))
        _ = try render(window,label:label,theme:theme)
    }
    window.orderOut(nil)
}

import SwiftUI

func scrollDemo(_ png:Data) throws -> some View {
    let bitmap = CGContext(data:nil,width:980,height:2120,bitsPerComponent:8,bytesPerRow:0,
                           space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    bitmap.setFillColor(CGColor(gray:0.98,alpha:1)); bitmap.fill(CGRect(x:0,y:0,width:980,height:2120))
    bitmap.draw(try AnnotationModel.decode(png),in:CGRect(x:0,y:1576,width:980,height:544))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext:bitmap,flipped:false)
    let places = ["东岸码头","旧桥","林间步道","石滩","河堤","咖啡小店","老车站","北岸公园","红叶路","终点"]
    for (i,name) in places.enumerated() {
        let y = 1505 - i*154
        let dark = NSColor(srgbRed:0.21,green:0.20,blue:0.18,alpha:1)
        let title = String(format:"%02d   ",i+1)+name
        (title as NSString).draw(at:CGPoint(x:50,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:30,weight:.semibold),.foregroundColor:dark])
        ("沿江骑行   /   累计 \(4*i+6) 公里    ·    海拔 \(i*3+25) 米" as NSString)
            .draw(at:CGPoint(x:50,y:y-48),withAttributes:[.font:NSFont.systemFont(ofSize:25),.foregroundColor:NSColor.darkGray])
        bitmap.setFillColor(CGColor(gray:0.83,alpha:1))
        bitmap.fill(CGRect(x:50,y:y-87,width:880,height:2))
    }
    NSGraphicsContext.restoreGraphicsState()
    let full = bitmap.makeImage()!
    var assembly = ScrollAssembly()
    var view:CGImage!
    for offset in [0,440,860,1280] {
        view = full.cropping(to:CGRect(x:0,y:offset,width:980,height:840))!
        precondition(assembly.accept(view) == .updated)
    }
    precondition(assembly.height == 2120)
    let state = ScrollPreviewState()
    state.show(assembly,image:try assembly.thumbnail())
    return HStack(alignment:.top,spacing:14) {
        Image(decorative:view,scale:2,orientation:.up)
            .overlay(Rectangle().strokeBorder(Color.black.opacity(0.65),lineWidth:1))
        ScrollPreviewView(state:state).frame(width:202,height:420)
            .shadow(color:.black.opacity(0.14),radius:6,y:2)
    }.frame(width:762,height:476).background(GlideStyle.sidebar)
}
