import AppKit
import CoreServices
// Finder only reads icon layouts from the mounted volume. Nothing in the app bundle is edited.
let folder = URL(fileURLWithPath: CommandLine.arguments[1],isDirectory:true)
let lake = NSImage(contentsOfFile: CommandLine.arguments[2])!
let version = CommandLine.arguments[3]
let dest = folder.appendingPathComponent(".background",isDirectory:true)
try FileManager.default.createDirectory(at:dest,withIntermediateDirectories:true)
let imageURL=dest.appendingPathComponent("Glide.tiff")
let width=680, height=448
func render(_ s:Int)->NSBitmapImageRep {
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width*s,pixelsHigh:height*s,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    rep.size=NSSize(width:width,height:height)
    NSGraphicsContext.saveGraphicsState()
    let context=NSGraphicsContext(bitmapImageRep:rep)!
    NSGraphicsContext.current=context
    NSColor(srgbRed:249/255,green:249/255,blue:246/255,alpha:1).setFill()
    NSBezierPath.fill(NSRect(x:0,y:0,width:width,height:height))
    lake.draw(in:NSRect(x:0,y:-27,width:680,height:255))
    let ink=NSColor(srgbRed:0.13,green:0.13,blue:0.12,alpha:1)
    func label(_ str:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight,_ opacity:CGFloat){
        let attr:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:ink.withAlphaComponent(opacity)]
        let dims=(str as NSString).size(withAttributes:attr)
        (str as NSString).draw(at:NSPoint(x:x-dims.width/2,y:CGFloat(height)-y-dims.height/2),withAttributes:attr)
    }
    label("安装 Glide",340,54,28,.semibold,1)
    label("把 Glide 拖到右侧的 Applications 文件夹",340,94,15,.regular,0.76)
    label("v"+version,620,35,12,.medium,0.57)
    let arrow=NSBezierPath()
    arrow.move(to:NSPoint(x:286,y:260));arrow.line(to:NSPoint(x:394,y:260))
    arrow.move(to:NSPoint(x:383,y:271));arrow.line(to:NSPoint(x:394,y:260));arrow.line(to:NSPoint(x:383,y:249))
    arrow.lineWidth=1.75;arrow.lineJoinStyle = .round; arrow.lineCapStyle = .round
    ink.withAlphaComponent(0.8).setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}
let one=render(1),two=render(2)
let tiff=NSBitmapImageRep.representationOfImageReps(in:[one,two],using:.tiff,properties:[.compressionMethod:NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
try tiff.write(to:imageURL)
if CommandLine.arguments.count>4{
    try two.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[4]))
}
// Carbon alias records are the on-disk format used by Finder's backgroundImageAlias.
guard let ptr = GlideImageAlias(imageURL.path) else {throw CocoaError(.fileReadUnknown)}
let alias = ptr as Data
let view:[String:Any]=["viewOptionsVersion":1,"showItemInfo":false,"showIconPreview":true,"arrangeBy":"none","gridOffsetX":0.0,"gridOffsetY":0.0,"gridSpacing":100.0,"labelOnBottom":true,"scrollPositionX":0.0,"scrollPositionY":0.0,"backgroundType":2,"backgroundImageAlias":alias,"backgroundColorRed":0.98,"backgroundColorGreen":0.98,"backgroundColorBlue":0.97,"textSize":13.0,"iconSize":104.0]
let window:[String:Any]=["ShowToolbar":false,"ShowPathbar":false,"ShowPreviewPane":false,"ShowStatusBar":false,"ShowSidebar":false,"ContainerShowSidebar":false,"SidebarWidth":0,"WindowBounds":"{{160, 130}, {680, 448}}"]
// Single-leaf Bud1 store. Addresses are relative to byte 4. Three allocated blocks
// hold the allocation table, the DSDB header and a single six-record Finder view.
extension Data {
    mutating func int(_ n:Int) {var v=UInt32(n).bigEndian;Swift.withUnsafeBytes(of:&v){append(contentsOf:$0)}}
    mutating func ascii(_ s:String){append(contentsOf:s.utf8)}
    mutating func pad(_ offset:Int){precondition(count<=offset);append(Data(count:offset-count))}
    mutating func record(_ file:String,_ key:String,_ kind:String,_ body:Data) {
        int(file.utf16.count);append(file.data(using:.utf16BigEndian)!);ascii(key);ascii(kind)
        if kind=="blob"{int(body.count)}
        append(body)
    }
    mutating func plist(_ key:String,_ value:[String:Any]) throws {
        record(".",key,"blob",try PropertyListSerialization.data(fromPropertyList:value,format:.binary,options:0))
    }
    mutating func icon(_ name:String,_ x:Int,_ y:Int){
        var loc=Data();for val in [x,y,0xffffffff,0xffff0000]{loc.int(val)}
        record(name,"Iloc","blob",loc)
    }
}
var bytes=Data()
bytes.int(1);bytes.ascii("Bud1")
for n in [2048,2048,2048,0x100c,0x87,0x200b,0]{bytes.int(n)}
for n in [2,0,6,1,4096]{bytes.int(n)}
bytes.pad(2052)
for n in [3,0,0x80b,0x25,0x200d]{bytes.int(n)}
bytes.pad(2052+8+256*4)
bytes.int(1);bytes.append(4);bytes.ascii("DSDB");bytes.int(1)
for exp in 0..<32{
    if (6...10).contains(exp) || exp==12 || (14...30).contains(exp) {bytes.int(1);bytes.int(1<<exp)}
    else {bytes.int(0)}
}
bytes.pad(8196);bytes.int(0);bytes.int(6)
try bytes.plist("bwsp",window)
try bytes.plist("icvp",view)
bytes.record(".","vSrn","long",Data([0,0,0,1]))
bytes.record(".","vstl","type",Data("icnv".utf8))
bytes.icon("Applications",494,188)
bytes.icon("Glide.app",186,188)
precondition(bytes.count<12292);bytes.pad(16388)
try bytes.write(to:folder.appendingPathComponent(".DS_Store"),options:.atomic)
