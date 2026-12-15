// Saturday at Eight • 48 seconds. Vector UI studies staged with fictional data.
// The camera follows one surface. Local coordinates are always top left.
import AppKit
import ImageIO
let dir=URL(fileURLWithPath:CommandLine.arguments[1])
let samples=CommandLine.arguments.count>2 ? CommandLine.arguments[2] : nil
let portrait=ProcessInfo.processInfo.environment["GLIDE_PORTRAIT"]=="1"
let W=portrait ? 1080 : 1920,H=portrait ? 1920 : 1080
let mem = UnsafeMutableRawPointer.allocate(byteCount:W*H*4,alignment:64)
let cg = CGContext(data:mem,width:W,height:H,bitsPerComponent:8,bytesPerRow:W*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue|CGImageAlphaInfo.premultipliedFirst.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext:cg,flipped:false)
cg.interpolationQuality = .high
let lake=CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(dir.appendingPathComponent("lake.jpg") as CFURL,nil)!,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary)!
typealias C=NSColor
func color(_ hex:Int,_ alpha:Double=1)->C {
    C(srgbRed:Double(hex>>16)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255,alpha:alpha)
}
let paper=color(0xf9f9f6),black=color(0x1d1d1b),graphite=color(0x66655f),white=color(0xffffff)
func pt(_ x:Double,_ y:Double)->CGPoint{CGPoint(x:x,y:1080-y)}
func box(_ x:Double,_ y:Double,_ w:Double,_ h:Double)->CGRect {CGRect(x:x,y:1080-y-h,width:w,height:h)}
func rounded(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ r:Double)->CGPath {
    CGPath(roundedRect:box(x,y,w,h),cornerWidth:r,cornerHeight:r,transform:nil)
}
func shape(_ path:CGPath,_ c:C){cg.addPath(path);cg.setFillColor(c.cgColor);cg.fillPath()}
func rect(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ c:C,_ r:Double=0){
    if w>0 && h>0 {shape(rounded(x,y,w,h,r),c)}
}
func line(_ a:CGPoint,_ b:CGPoint,_ c:C,_ width:Double=1){
    cg.setLineWidth(width);cg.setStrokeColor(c.cgColor);cg.move(to:a);cg.addLine(to:b);cg.strokePath()
}
func dot(_ x:Double,_ y:Double,_ radius:Double,_ c:C){
    cg.setFillColor(c.cgColor);cg.fillEllipse(in:box(x-radius,y-radius,radius*2,radius*2))
}
func layer(_ alpha:Double=1,_ content:()->Void){
    guard alpha>0 else{return}
    cg.saveGState()
    if alpha<1{
        cg.setAlpha(alpha)
        cg.beginTransparencyLayer(auxiliaryInfo:nil)
    }
    content()
    if alpha<1 {cg.endTransparencyLayer()}
    cg.restoreGState()
}
func local(_ x:Double,_ y:Double,_ scale:Double=1,_ content:()->Void){
    cg.saveGState();cg.translateBy(x:x,y:1080-y);cg.scaleBy(x:scale,y:scale);cg.translateBy(x:0,y:-1080);content();cg.restoreGState()
}
@discardableResult
func text(_ s:String,_ x:Double,_ y:Double,_ size:Double,_ col:C,_ weight:NSFont.Weight = .regular,_ align:Double=0,_ face:String="")->Double {
    let font = NSFont(name:face,size:size) ?? NSFont.systemFont(ofSize:size,weight:weight)
    let attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:col]
    let str=s as NSString,dim=str.size(withAttributes:attrs)
    str.draw(at:pt(x-align*dim.width,y+dim.height/2),withAttributes:attrs)
    return dim.width
}
func gate(_ u:Double)->Double{min(1,max(0,u))}
func ease(_ t:Double)->Double{let a=gate(t);return a*a*(3-2*a)}
func step(_ time:Double,_ start:Double,_ d:Double)->Double{ease((time-start)/d)}
func shadow(_ amount:Double,_ blur:Double=50,_ shift:Double=26) {
    cg.setShadow(offset:CGSize(width:2,height:-shift),blur:blur,color:C.black.withAlphaComponent(amount).cgColor)
}
func logo(_ x:Double,_ y:Double,_ width:Double,_ inverse:Bool=false){
    let back=inverse ? paper : black,front=inverse ? black : white
    rect(x,y,width,width,back,width/4)
    local(x+width/10,y+width/10,width/125){
        let p=CGMutablePath()
        p.move(to:pt(7,54));p.addQuadCurve(to:pt(13,48),control:pt(6,51))
        p.addLine(to:pt(86,15));p.addQuadCurve(to:pt(92,20),control:pt(94,11))
        p.addLine(to:pt(61,75));p.addQuadCurve(to:pt(55,79),control:pt(59,79))
        for v in [(46.0,76.0),(69,34),(28,62)]{p.addLine(to:pt(v.0,v.1))}
        p.closeSubpath();shape(p,front)
        let f=CGMutablePath()
        f.move(to:pt(30,66));f.addLine(to:pt(64,42));f.addLine(to:pt(43,79));f.addLine(to:pt(28,86))
        f.addQuadCurve(to:pt(24,82),control:pt(24,88));f.closeSubpath();shape(f,front.withAlphaComponent(0.73))
    }
}
func pointer(_ x:Double,_ y:Double,_ pulse:Double = -1) {
    if pulse>=0 && pulse<0.44 {
        let p=pulse/0.44
        dot(x,y,13+42*p,black.withAlphaComponent(0.19*(1-p)))
        dot(x,y,7+17*p,white.withAlphaComponent(0.75*(1-p)))
    }
    local(x,y,1.18) {
        let tri=CGMutablePath()
        tri.move(to:pt(0,0))
        for (px,py) in [(0.0,39.0),(9,30),(16,45),(22,42),(15,27),(28,27)]{tri.addLine(to:pt(px,py))}
        tri.closeSubpath()
        shadow(0.17,5,3);cg.setLineJoin(.round)
        cg.setStrokeColor(white.cgColor);cg.setLineWidth(4);cg.addPath(tri);cg.strokePath();shape(tri,black)
    }
}
let w=Double(W), h=Double(H), cx=w/2, cy=h/2, pi=Double.pi
let milk=color(0xfafaf9), umber=color(0x292927)
func mix(_ a:Double,_ b:Double,_ t:Double)->Double{a+(b-a)*t}

let wash=color(0xf2f2ef), faint=color(0xe6e6e1), quiet=color(0x81817b)
let accent=color(0xb4513a)
let serif="Songti SC", mono="Menlo"
func drift(_ t:Double,_ start:Double,_ duration:Double)->Double{
    let x=gate((t-start)/duration)
    return x*x*x*(10+x*(-15+6*x))
}
func clip(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ r:Double=0,_ body:()->Void){
    layer{cg.addPath(rounded(x,y,w,h,r));cg.clip();body()}
}
func stroke(_ p:CGPath,_ c:C,_ size:Double=2){
    cg.addPath(p);cg.setStrokeColor(c.cgColor);cg.setLineWidth(size)
    cg.setLineJoin(.round);cg.setLineCap(.round);cg.strokePath()
}
func ring(_ x:Double,_ y:Double,_ r:Double,_ col:C,_ width:Double=2) {
    stroke(CGPath(ellipseIn:box(x-r,y-r,2*r,2*r),transform:nil),col,width)
}
func sheet(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ r:Double=22,_ fill:C=white){
    layer {shadow(0.105,42,18);rect(x,y,w,h,fill,r)}
    layer {shadow(0.06,8,2);rect(x,y,w,h,fill,r)}
    stroke(rounded(x,y,w,h,r),black.withAlphaComponent(0.11),1.4)
}
func hair(_ y:Double,_ l:Double=44,_ r:Double=916){
    line(pt(l,y),pt(r,y),faint,1.6)
}
func mark(_ x:Double,_ y:Double,_ size:Double){
    logo(x,y-size/2,size)
    text("Glide",x+size*1.24,y,size*0.86,black,.semibold)
}
func file(_ x:Double,_ y:Double,_ size:Double){
    local(x,y,size/34){
        let p=CGMutablePath()
        p.move(to:pt(1,0))
        for (a,b) in [(22.0,0.0),(33,11),(33,42),(1,42),(1,0)]{p.addLine(to:pt(a,b))}
        p.move(to:pt(22,0));p.addLine(to:pt(22,11));p.addLine(to:pt(33,11))
        stroke(p,graphite,1.9)
        for k in [21.0,28.0]{line(pt(8,k),pt(25,k),graphite,1.8)}
    }
}
func check(_ x:Double,_ y:Double,_ radius:Double){
    dot(x,y,radius,black)
    let p=CGMutablePath()
    p.move(to:pt(x-radius*0.48,y));p.addLine(to:pt(x-radius*0.12,y+radius*0.32));p.addLine(to:pt(x+radius*0.49,y-radius*0.33))
    stroke(p,white,radius*0.145)
}
func typeLine(_ str:String,_ x:Double,_ y:Double,_ t:Double,_ duration:Double,_ size:Double=37){
    let s=gate(t/duration)
    let n=Int(Double(str.count)*s)
    let end=text(String(str.prefix(n)),x,y,size,black,.medium)
    if s<1 || cos((t-duration)*6)>0 { rect(x+end+4,y-size*0.54,2.9,size*1.08,black) }
}
func arrow(_ x:Double,_ y:Double,_ len:Double,_ col:C){
    line(pt(x,y),pt(x+len,y),col,2.4)
    line(pt(x+len-10,y-9),pt(x+len,y),col,2.4)
    line(pt(x+len-10,y+9),pt(x+len,y),col,2.4)
}
func key(_ key:String,_ x:Double,_ y:Double,_ length:Double,_ press:Double){
    let p=step(press,-0.13,0.12)*(1-step(press,0.13,0.26))
    rect(x,y+4,length,62,faint,12)
    rect(x,y+4*p,length,62,milk,12)
    stroke(rounded(x,y+4*p,length,62,12),color(0xcdcdc7),1.35)
    text(key,x+length/2,y+31+4*p,key.count==1 ? 35:26,black,.medium,0.5)
}
struct Chapter{
    let at:Double, name:String, title:[String], keys:[String], delay:Double, hint:String, height:Double
    init(_ at:Double,_ name:String,_ title:[String],_ keys:[String],_ delay:Double,_ hint:String,_ height:Double){
        self.at=at;self.name=name;self.title=title;self.keys=keys;self.delay=delay;self.hint=hint;self.height=height
    }
}
let chapters=[
    Chapter(1.78,"Mac 划词",["读到哪儿，","就在哪儿译。"],["⇧","⌘","D"],2.16,"Glide 自带 · 已开启直接翻译",438),
    Chapter(6.75,"剪贴板历史",["集合时间，","刚才复制过。"],["⇧","⌘","V"],0.84,"开启记录后，输入关键词查找",494),
    Chapter(13.5,"今日待办",["出发之前，","还有件小事。"],["⇧","⌘","L"],0.96,"回车保存，再按 Esc 收起",428),
    Chapter(19.5,"会议记录",["临时开会，","先听，后记。"],["本机转录"],3.38,"征得同意后录音 · 转录演示已加速",438),
    Chapter(26.25,"访达",["写份纪要，","就放在这里。"],["右键","新建文件"],1.22,"需启用 Glide 访达扩展",532),
    Chapter(33,"截图标注",["在哪儿休息？","圈给大家看。"],["⇧","⌘","X"],0.97,"画完再改颜色和粗细",610),
    Chapter(39,"滚动截图",["一路的风景，","收进一张图。"],["2"],0.85,"截图时按 2，边滚动边看预览",612)
]
let finish=44.25
func caption(_ idx:Int,_ t:Double){
    let ch=chapters[idx], x=portrait ? 86.0:144.0
    let top=portrait ? 286.0:283.0
    let size=portrait ? 85.0:78.0
    text(ch.name,x,top,portrait ? 35:28,graphite,.medium)
    for i in 0..<2{
        let e=drift(t,Double(i)*0.073,0.59)
        let lineY=top+111+Double(i)*(size+23)
        layer(step(t,Double(i)*0.075,0.42)){
            text(ch.title[i],x,lineY+32*(1-e),size,black,.medium,0,serif)
        }
    }
    let alpha=step(t,0.24,0.46)
    layer(alpha){
        let y=top+(portrait ? 342.0:312.0)+10*(1-alpha)
        var cursor=x
        for (k,s) in ch.keys.enumerated(){
            let width=s.count==1 ? 72.0:Double(s.count)*28+46
            if k>0 && idx==4 {arrow(cursor+7,y+31,34,quiet);cursor+=60}
            key(s,cursor,y,width,t-ch.delay-Double(k)*0.026)
            cursor+=width+13
        }
        text(ch.hint,x,y+123,portrait ? 31:26,graphite)
    }
}
// Only the selection advances. The document and its baseline stay still.
func translation(_ t:Double) {
    text("周六骑行",50,53,28,graphite,.medium)
    text("08:00",907,53,24,quiet,.regular,1,mono)
    hair(99)
    let phrase="Meet at the east pier."
    let width=text(phrase,52,181,67,black,.regular,0,"Georgia")
    let x=52+width*drift(t,0.78,1.02)
    if t>0.78 {
        clip(50,134,x-50,93) {
            rect(50,139,width+6,85,black)
            text(phrase,52,181,67,white,.regular,0,"Georgia")
        }
    }
    let open=drift(t,2.18,0.60)
    layer(step(t,0.47,0.28)*(1-open)){
        line(pt(x,149),pt(x,215),graphite,2)
        for y in [149.0,215.0]{line(pt(x-7,y),pt(x+7,y),graphite,2)}
    }
    layer(1-open){
        text("Bring your bike. We’ll ride by the lake.",52,289,43,color(0x898984),.regular,0,"Georgia")
    }
    layer(open){
        local(47,241+18*(1-open)){
            rect(0,0,866,158,wash,17)
            text("英语",30,42,25,graphite);arrow(104,42,34,graphite)
            text("简体中文",159,42,25,graphite)
            text("在东码头见。",29,102,44,black,.medium)
            text("⌘ C   复制译文",835,104,23,graphite,.regular,1)
        }
    }
}
func history(_ t:Double){
    let q=step(t,2.1,0.48)
    let taken=drift(t,3.69,0.62)
    layer(1-taken){
        local(0,-36*taken){
            text("剪贴板",46,58,37,black,.semibold)
            text("最近",912,58,26,graphite,.regular,1)
            rect(39,108,882,82,wash,16)
            ring(81,146,14,graphite,3.3);line(pt(92,157),pt(104,169),graphite,3.3)
            if t<1.76{text("搜索历史记录",130,149,32,quiet)}
            else {typeLine("码头",130,149,t-1.76,0.41,33)}
            let rows=["沿湖骑行路线.pdf","周六早上八点，东码头集合。","周末租车清单"]
            for j in [0,2,1]{
                let y=257+86*Double(j)-(j==1 ? 86*q:0)
                layer(j==1 ? 1:1-step(t,2.00,0.19)) {
                    if j==1{rect(39,y-39,882,78,black.withAlphaComponent(q),14)}
                    let ink=j==1 && q>0.5 ? white:black
                    if j==0{file(71,y-18,29)}
                    else{text("T",83,y,34,ink,.regular,0.5,"Georgia")}
                    text(rows[j],131,y,34,ink,.medium)
                    text(["刚刚","2 分钟前","昨天"][j],887,y,24,ink.withAlphaComponent(0.73),.regular,1)
                }
            }
            layer(q){
                text("回车取回",816,437,26,graphite,.regular,1)
                key("↩",836,405,79,t-3.6)
            }
        }
    }
    layer(taken){
        local(0,36*(1-taken)){
            text("骑行小队",478,55,32,black,.medium,0.5)
            hair(102)
            rect(46,149,423,91,wash,26)
            text("明早几点，在哪儿见？",73,195,36,black)
            let reply=drift(t,4.57,0.47)
            rect(43,325,874,111,milk,18)
            stroke(rounded(43,325,874,111,18),faint,2)
            layer(1-reply){text("输入消息",77,381,35,quiet)}
            clip(74,331,700*reply,96){text("周六早上八点，东码头集合。",77,381,39,black,.medium)}
            dot(855,381,32,reply==1 ? black:quiet)
            line(pt(855,396),pt(855,367),white,3)
            line(pt(844,378),pt(855,367),white,3);line(pt(855,367),pt(866,378),white,3)
            text("⌘ V　粘贴",908,286,25,graphite,.medium,1)
        }
    }
}
func task(_ t:Double) {
    text("今日待办",47,61,38,black,.semibold)
    text("速记",254,63,30,quiet)
    hair(112)
    rect(41,147,878,97,wash,15)
    let note="借两辆自行车"
    let saved=drift(t,3.22,0.47)
    key("↩",822,164,74,t-3.12)
    if t<1.25 {text("添加待办",77,196,37,quiet)}
    else {
        layer(1-saved){typeLine(note,77,196,t-1.25,1.26,39)}
        layer(saved){text("添加待办",77,196,37,quiet)}
    }
    layer(saved){
        let y=328-24*(1-saved)
        ring(91,y,19,graphite,2.5)
        text(note,141,y,39,black,.medium)
    }
}


func meeting(_ t:Double) {
    let done=drift(t,2.23,0.46), decoded=drift(t,3.42,0.55)
    text("会议记录",45,60,37,black,.semibold)
    text(t<2.36 ? String(format:"00:%02d",Int(max(0,t))):"周六骑行.m4a",910,60,26,graphite,.regular,1)
    hair(111)
    let press=(step(t,2.04,0.15)*(1-step(t,2.21,0.22)) + step(t,3.17,0.15)*(1-step(t,3.34,0.22)))
    rect(687,147+press*3,226,71,black,15)
    text(t<2.4 ? "停止并保存":"本机转录",800,183+press*3,32,white,.medium,0.5)
    layer(1-done){
        dot(64,182,9,accent);text("录制中",92,182,29,graphite)
        for j in 0..<103{
            let u=Double(j)/102
            let z=u+t*0.15
            let a=abs(sin(z*13.2)*cos(z*21.0)+0.5*sin(z*47.8))
            let height=7+97*a*pow(sin(pi*u),0.6)*abs(cos(z*191.8))
            rect(47+8.46*Double(j),317-height/2,4.5,height,black,2.25)
        }
    }
    layer(done*(1-decoded)){text("已保存录音",48,181,29,graphite)}
    layer(decoded){
        text("简体中文",48,181,29,graphite)
        text("我来带水。",48,282,40,black,.medium)
        let v=drift(t,3.91,0.5)
        layer(v){text("沿湖骑，到白桥休息。",48,352+10*(1-v),40,black,.medium)}
    }
    layer(step(t,1,0.85)*(1-step(t,3.55,0.52))){
        pointer(880-42*drift(t,0.8,1.1),322-116*drift(t,0.8,1.1),t<2.74 ? t-2.18:t-3.31)
    }
}
func folder(_ t:Double) {
    for n in 0...2 {dot(49+Double(n)*31,57,10.0,color(0xd6d6d1))}
    text("周六骑行",480,57,32,black,.semibold,0.5)
    hair(109,0,960)
    let made=drift(t,4.83,0.49)
    for (j,s) in ["沿湖骑行路线.pdf","集合地点.txt","骑行纪要.md"].enumerated(){
        let y=174+Double(j)*91
        layer(j==2 ? made:1){
            if j==2{ rect(21,y-42,918,84,wash,11) }
            file(54,y-21,34);text(s,122,y,36,black,.medium)
        }
    }
    let one=drift(t,1.23,0.33),two=drift(t,2.06,0.33),name=drift(t,2.84,0.36)
    layer(one*(1-name)){
        local(0,10*(1-one)){
            sheet(184,256,298,216,17,milk)
            rect(193,265,280,65,black.withAlphaComponent(two),10)
            text("新建文件",216,296,31,two>0.5 ? white:black,.medium)
            text("›",431,294,44,two>0.5 ? white:black)
            text("粘贴为文件",216,366,30,graphite);text("复制路径",216,432,30,graphite)
            layer(two){
                sheet(483,248,408,229,17,milk)
                let hit=step(t,2.47,0.17)
                rect(492,331,390,65,black.withAlphaComponent(hit),10)
                text("纯文本 (.txt)",510,296,30,black)
                text("Markdown (.md)",510,363,30,hit>0.5 ? white:black,.medium)
                text("JSON (.json)",510,430,30,black)
            }
        }
    }
    layer(name*(1-made)){
        local(0,23*(1-name)-10*made){
            sheet(151,119,658,323,25)
            text("新建 Markdown",192,176,34,black,.semibold)
            rect(187,222,584,79,wash,13)
            typeLine("骑行纪要",212,261,t-3.16,0.75,36)
            text(".md",740,261,33,graphite,.regular,1)
            text("取消",531,372,30,graphite,.medium,0.5)
            rect(605,337,163,69,black,13)
            text("创建",686,371,31,white,.medium,0.5)
        }
    }
    let x=302-116*drift(t,0.43,0.72)+218*drift(t,1.5,0.62)+323*drift(t,2.14,0.59)-14*drift(t,3.75,0.83)
    let y=403-143*drift(t,0.46,0.73)+41*drift(t,1.47,0.62)+75*drift(t,2.16,0.59)+11*drift(t,3.75,0.78)
    layer(step(t,0.34,0.33)*(1-step(t,5.01,0.44))){pointer(x,y,t<2 ? t-1.2:(t<3 ? t-2.8:t-4.76))}
}
let stations=["东码头","银杏路","白桥","老街","观景台","北岸公园","石滩","旧车站","林荫道","西湾"]
func map(){
    rect(0,0,960,481,color(0xf2f1eb))
    layer{
        for n in 0...8 {
            let y=Double(n)*93-120
            line(pt(0,y),pt(960,y+154),white,8)
        }
        for n in 0...14 {
            let x=Double(n)*102-213
            line(pt(x,485),pt(x+231,0),white,9)
        }
    }
    let shore=CGMutablePath()
    shore.move(to:pt(-8,12))
    shore.addCurve(to:pt(463,253),control1:pt(295,-18),control2:pt(159,395))
    shore.addCurve(to:pt(972,218),control1:pt(632,162),control2:pt(815,102))
    shore.addLine(to:pt(972,495));shore.addLine(to:pt(-5,495));shore.closeSubpath()
    shape(shore,color(0xdde6e5))
    let ride=CGMutablePath()
    ride.move(to:pt(103,69));ride.addCurve(to:pt(471,205),control1:pt(232,105),control2:pt(209,351))
    ride.addCurve(to:pt(865,130),control1:pt(604,138),control2:pt(692,60))
    stroke(ride,white,15);stroke(ride,graphite,8)
    for (x,y,label) in [(103.0,69.0,"东码头"),(316,251,"银杏路"),(600,144,"白桥"),(865,130,"老街")]{
        dot(x,y,16,black);dot(x,y,8,white)
        text(label,x,y+59,34,black,.semibold,0.5)
    }
    text("东 湖",536,390,32,color(0x859795),.regular,0.5,serif)
}
func annotation(_ t:Double){
    clip(0,0,960,477){map()}
    let a=drift(t,1.32,0.96),b=step(t,2.91,0.24),c=step(t,3.77,0.23)
    let red=color(0xce412d)
    if a>0 {
        stroke(rounded(503,81,193*a,183*a,2),black.blended(withFraction:b,of:red)!,4+6*c)
    }
    hair(477,0,960)
    stroke(rounded(46,524,50,37,3),black,3)
    arrow(151,542,44,graphite)
    text("T",267,542,40,graphite,.medium,0.5,"Georgia")
    line(pt(335,518),pt(335,566),faint,2)
    for (j,col) in [black,red,color(0xe7b565),color(0x517885)].enumerated(){
        let x=399+Double(j)*67
        dot(x,542,18,col)
        if j==(b<0.5 ? 0:1){ ring(x,542,26,black,2.7) }
    }
    line(pt(665,518),pt(665,566),faint,2)
    for j in 0...2{
        let x=731+Double(j)*78
        if j==(c<0.5 ? 0:2){rect(x-33,510,66,64,wash,12)}
        line(pt(x-20,542),pt(x+20,542),black,4+Double(j)*3)
    }
    let u=drift(t,2.35,0.6),v=drift(t,3.15,0.66)
    let x=444+59*drift(t,0.47,0.76)+193*a-230*u+420*v
    let y=263-182*drift(t,0.47,0.76)+183*a+282*u
    layer(step(t,0.44,0.29)*(1-step(t,4.14,0.42))){
        pointer(x,y,t<3.35 ? t-2.97:t-3.79)
    }
    let copy=step(t,4.26,0.42)
    layer(copy){rect(298,340,364,78,black,18);text("⌘ ↩　复制并返回",480,379,32,white,.medium,0.5)}
}
func route(){
    text("沿湖骑行",50,62,48,black,.semibold)
    text("14 km",562,62,29,graphite,.regular,1,mono)
    line(pt(77,193),pt(77,1273),faint,4)
    for i in 0...9{
        let y=193.0+120*Double(i)
        hair(y-60,121,568)
        dot(77,y,13,i==2 ? accent:black)
        dot(77,y,5,white)
        text(stations[i],125,y,36,black,.medium)
        let tag=["集合","出发","休息","补给","拍照","午餐","过桥","补水","骑行","终点"][i]
        text(tag,560,y,27,graphite,.regular,1)
    }
}
func scroll(_ t:Double){
    let offset=730*drift(t,0.82,3.14)
    clip(0,0,610,612){local(0,-offset){route()}}
    rect(610,0,350,612,wash)
    rect(587,18+offset/730*347,6,229,color(0xc1c2bc),3)
    text("拼接预览",787,49,29,graphite,.medium,0.5)
    let s=0.344
    let height=(612+offset)*s
    sheet(681,92,610*s,height,7)
    clip(681,92,610*s,height,7){local(681,92,s){route()}}
    layer(step(t,3.95,0.43)){check(886,549,23)}
}


let actions:[(Double)->Void]=[translation,history,task,meeting,folder,annotation,scroll]
func draw(_ seconds:Double){
    let t=max(0,seconds),poster=seconds<0
    let raise=drift(t,1.5,1.36), lower=drift(t,44.12,1.17)
    let open=raise-lower
    layer {
        if portrait{cg.translateBy(x:0,y:h-1080)}
        rect(0,0,w,h,paper)
        // The boat moves in a single direction for the whole film.
        let wide=(portrait ? 3690.0:2496.0)+93*t/48
        let high=wide*0.375
        let bx=cx-0.551*wide+31*(t/24-1)
        let by=h-high+(portrait ? 158:92)*open
        cg.interpolationQuality = .medium
        cg.draw(lake,in:box(bx,by,wide,high))
        let stops=[paper.cgColor,paper.withAlphaComponent(0).cgColor] as CFArray
        let sky=CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB),colors:stops,locations:[0,1])!
        cg.drawLinearGradient(sky,start:pt(0,by+1),end:pt(0,by+high*0.32),options:[.drawsBeforeStartLocation])
        rect(0,0,w,h,paper.withAlphaComponent(0.06+0.70*open))
        layer((1-step(t,1.53,0.6))){
            let v=poster ? 1:drift(t,-0.53,1.26)
            local(0,(1-v)*29-31*raise){
                mark(cx-96,portrait ? 390:156,58)
                text("周六，东岸见。",cx+26,portrait ? 597:309,portrait ? 122:115,black,.medium,0.5,serif)
            }
        }
        let leave=step(t,43.9,0.74)
        layer(step(t,2.06,0.64)*(1-leave)){mark(portrait ? 88:139,portrait ? 150:108,portrait ? 58:43)}
        if t>=chapters[0].at && t<finish+0.42{
            let i=chapters.lastIndex(where:{$0.at<=t})!
            let time=t-chapters[i].at
            let next=i+1<chapters.count ? chapters[i+1].at:finish
            let a=step(time,0,0.30)*(1-step(t,next-0.37,0.37))
            let y=portrait ? 1164.0:538.0
            let x=portrait ? cx:1276.0
            let turn=chapters.lastIndex(where:{$0.at<=t+0.39}) ?? 0
            let turnTime=t-chapters[turn].at
            // One sliding sheet covers the old content. No blank frames
            // between chapters or double-exposed paragraphs.
            let roll=turn==0 ? 1:drift(turnTime,-0.39,0.92)
            let old=max(0,turn-1)
            let height=mix(chapters[old].height,chapters[turn].height,roll)
            let scale=(portrait ? 0.94:1.035)*(1-0.046*(1-open))
            layer(step(t,1.86,0.65)*(1-step(t,44.05,0.57))){
                local(x-480*scale,y-height/2*scale+48*(1-raise)-44*lower,scale){
                    sheet(0,0,960,height,32)
                    clip(0,0,960,height,32){
                        if roll<1 {
                            local(0,-128*roll){actions[old](t-chapters[old].at)}
                        }
                        if roll>0 {
                            let y=(height+4)*(1-roll)
                            if roll<1 {
                                layer{shadow(0.08,30,-8);rect(-2,y,964,height+20,white,0)}
                                line(pt(0,y),pt(960,y),faint)
                            }
                            clip(0,y,960,height){
                                local(0,y){actions[turn](max(0,turnTime))}
                            }
                        }
                    }
                }
            }
            layer(a){local(0,-16*step(t,next-0.47,0.47)){caption(i,time)}}
        }
        let end=drift(t,44.43,1.02)
        layer(end){
            let y=(portrait ? 508.0:245.0)+42*(1-end)
            mark(cx-201,y,121)
            text("github.com/BinInk/Glide",cx,y+146,portrait ? 40:34,umber,.medium,0.5,mono)
        }
    }
}
if let dir=samples {
    let times=[-1.0,2.9,5.43,7.83,9.9,12.24,15.55,17.9,21,24.4,28.94,30.85,32.02,37.65,40.1,43.31,46.8]
    for (n,t) in times.enumerated(){
        draw(t)
        let image=NSBitmapImageRep(cgImage:cg.makeImage()!)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dir+"/still-\(n).png"))
    }
} else {
    for f in 0..<2880 {
        try autoreleasepool{
            draw(Double(f)/60)
            try FileHandle.standardOutput.write(contentsOf:Data(bytesNoCopy:mem,count:W*H*4,deallocator:.none))
        }
    }
}
