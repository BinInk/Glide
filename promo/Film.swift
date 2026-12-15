// Glide / East Bank — 40s @ 30 fps. Top-left design coordinates, sRGB working space.
// Native sample windows are from Previews/. Motion, mouse gestures and typing are staged.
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
func asset(_ name:String)->CGImage {
    let u = dir.appendingPathComponent(name+".png")
    let src=CGImageSourceCreateWithURL(u as CFURL,nil)!
    return CGImageSourceCreateImageAtIndex(src,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary)!
}
let lake=CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(dir.appendingPathComponent("lake.jpg") as CFURL,nil)!,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary)!
let focus=asset("focus"),ink=asset("ink"),scroll=asset("scroll"),paste=asset("paste"),quick=asset("quick"),today=asset("today")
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
func arrive(_ t:Double)->Double{1-pow(1-gate(t/0.75),4)}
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
let milk=color(0xfafaf9), umber=color(0x292927), night=color(0x212120)
func mix(_ a:Double,_ b:Double,_ t:Double)->Double{a+(b-a)*t}
func crop(_ art:CGImage,_ x:Int,_ y:Int,_ width:Int,_ height:Int)->CGImage{
    art.cropping(to:CGRect(x:x,y:y,width:width,height:height))!
}
func place(_ art:CGImage,_ x:Double,_ y:Double,_ width:Double) {
    cg.draw(art,in:box(x,y,width,width*Double(art.height)/Double(art.width)))
}
func float(_ x:Double,_ y:Double,_ width:Double,_ height:Double,_ radius:Double,_ fill:C,_ body:()->Void){
    layer{shadow(0.18,44,18);rect(x,y,width,height,fill,radius)}
    layer{cg.addPath(rounded(x,y,width,height,radius));cg.clip();rect(x,y,width,height,fill)
        local(x,y){body()}
    }
}
func frame(_ art:CGImage,_ x:Double,_ y:Double,_ width:Double,_ r:Double=20) {
    float(x,y,width,width*Double(art.height)/Double(art.width),r,white){place(art,0,0,width)}
}
func pivot(_ x:Double,_ y:Double,_ u:Double,_ v:Double,_ s:Double,_ body:()->Void){
    local(x-u*s,y-v*s,s,body)
}
func heading(_ s:String,_ y:Double,_ fontSize:Double,_ c:C=black){
    text(s,cx,y,fontSize,c,.semibold,0.5)
}
func landscape(_ t:Double,_ tint:Double=0) {
    let zoom=1+0.045*cos(t*0.55)
    let wide=(portrait ? 4300:2740.0)*zoom, high=wide*0.375
    let y=h-high
    rect(0,0,w,h,paper)
    place(lake,cx-wide*(portrait ? 0.534:0.508)+30*sin(t*0.6),y,wide)
    if tint>0 {rect(0,0,w,h,paper.withAlphaComponent(tint))}
}
// The overlay illustrates the custom bindings. No global shortcut is pressed by the render.
func keys(_ items:[String],_ action:String,_ t:Double,_ reversed:Bool=false) {
    let a=arrive(t*2.9)
    if a==0{return}
    let scale=(portrait ? 1.28:1.0)*(1-0.055*sin(gate((t-0.10)/0.19)*pi))
    let run=Double(items.count)*59, size=run+Double(action.count)*30+64
    let bg=reversed ? paper:color(0x20201e), fg=reversed ? black:paper
    layer(a){
        pivot(cx,(portrait ? 1573:963)+20*(1-a),size/2,42,scale) {
            layer{shadow(0.18,21,7);rect(0,0,size,84,bg,22)}
            for (i,item) in items.enumerated() {
                let x=16+59*Double(i)
                let pressed=t>0.09+Double(i)*0.044 && t<0.38
                rect(x,15,52,54,pressed ? fg:fg.withAlphaComponent(0.16),11)
                text(item,x+26,41,32,pressed ? bg:fg,.medium,0.5)
            }
            text(action,run+32,41,30,fg,.medium)
        }
    }
}
func signature(_ dark:Bool=false){
    let k=portrait ? 1.14:0.90
    local(portrait ? 64:70,portrait ? 118:56,k){
        logo(0,0,54,dark)
        text("Glide",70,25,43,dark ? paper:black,.semibold)
    }
}
let doc=crop(focus,192,284,1296,788), choose=crop(focus,392,116,896,88)
let chart=crop(ink,130,128,1440,800), tools=crop(ink,254,948,1316,212)
let taskWindow=crop(quick,54,45,912,590)
let thumb=crop(scroll,1137,145,258,557), side=crop(scroll,1066,58,404,838)
let chatText="周六沿江骑行 14 公里，从东岸码头出发。"
let task="核对山地路线的补给点"
func cover(){
    if portrait {outro(1.3);return}
    landscape(2.4)
    logo(700,157,151)
    text("Glide",882,225,146,black,.semibold)
    text("刚复制的内容，又要回去找？",980,401,55,black,.medium,0.5)
    let x=767.0,y=598.0
    cg.setStrokeColor(black.cgColor);cg.setLineWidth(2.0);cg.stroke(box(x,y,580,295))
    for u in [x,x+580] {for v in [y,y+295] {
        rect(u-7,v-7,14,14,black,3);rect(u-5,v-5,10,10,white,1)
    }}
    pointer(x+580,y+295)
}
func window(_ t:Double) {
    landscape(2+t,0.32)
    let a=arrive((t+0.01)*1.86)
    let m=step(t,0.03,0.86)
    let s=(portrait ? 0.74:0.946)*(0.94+0.06*a)
    let dest=portrait ? 974.0:524.0
    layer(a){
        rect(0,0,w,h,black.withAlphaComponent(0.27))
        pivot(cx,dest+32*(1-a),648,394,s){
            frame(doc,0,0,1296,5)
            cg.setLineWidth(3);cg.setStrokeColor(white.cgColor);cg.stroke(box(-1,-1,1298,790))
            rect(0,802,263,48,black,10)
            text("窗口   1296 × 788 px",131,826,26,white,.medium,0.5)
            frame(choose,200,-128,896)
        }
        if portrait {heading("点一下，选中窗口。",396,67,white)}
    }
    keys(["⇧","⌘","X"],"截取窗口",t+0.55)
    pointer(cx+(portrait ? 156:346)+108*m,cy+75-159*m+38*sin(pi*m),t-0.98)
    rect(0,0,w,h,white.withAlphaComponent(0.38*sin(pi*gate((t-0.99)/0.26))))
}
@discardableResult
func arrow(_ v:Double)->(Double,Double) {
    // Use the exact paper and bar colours from the fixture, then redraw the arrow tip as it moves.
    let plain=crop(chart,890,251,80,111)
    cg.draw(plain,in:box(971,251,139,111))
    cg.draw(plain,in:box(1098,269,57,45))
    cg.draw(crop(chart,1110,334,38,12),in:box(1110,314,38,26))
    let blue=color(0x1569d5), startX=898.0, startY=245.0
    let x=startX+229*v,y=startY+82*v
    if v>0 {
        cg.setLineCap(.round)
        line(pt(startX,startY),pt(x-17*v,y-6*v),blue,7)
        let path=CGMutablePath()
        path.move(to:pt(x,y));path.addLine(to:pt(x-34*v,y+4*v))
        path.addLine(to:pt(x-23*v,y-25*v));path.closeSubpath();shape(path,blue)
    }
    return (x,y)
}
// One continuous 980 × 2120 document feeds both the viewport and the growing thumbnail.
let rawChart=crop(paste,1092,163,618,343)
let stops=["东岸码头","旧桥","林间步道","石滩","河堤","咖啡小店","老车站","北岸公园","红叶路","终点"]
func route(){
    rect(0,0,980,2120,color(0xfafafa))
    place(rawChart,0,0,980)
    for (i,stop) in stops.enumerated(){
        let y=596+154*Double(i)
        text(String(format:"%02d   ",i+1)+stop,50,y,30,color(0x36332e),.semibold)
        text("沿江骑行   /   累计 \(4*i+6) 公里    ·    海拔 \(i*3+25) 米",50,y+50,25,color(0x555555))
        rect(50,y+104,880,2,color(0xd4d4d4))
    }
}
func panorama(_ t:Double) {
    let a=arrive(t*1.94),exit=step(t,3.71,0.29)
    let d=440*step(t,0.32,0.93)+420*step(t,1.18,0.85)+420*step(t,2.01,0.93)
    let scrollY=Double(Int(d)), extent=840+scrollY
    let z=step(t,2.23,1.01)
    let zoom=(portrait ? 0.69:0.903)*(1+z*(portrait ? 0.035:0.065))
    let center=706.0+(portrait ? 16:87)*z
    landscape(6.5+t,0.85)
    if portrait {
        heading("往下滚。",270,83)
        heading("长图在右边拼好。",394,60,graphite)
    }
    layer(1-exit) {
        pivot(cx,(portrait ? 976:466)+76*(1-a)-exit*124,center,420,zoom){
            float(0,0,980,840,3,white) {local(0,-scrollY){route()}}
            cg.setStrokeColor(black.cgColor);cg.setLineWidth(1.5);cg.stroke(box(0,0,980,840))
            frame(side,1008,0,404,24)
            rect(1030,79,360,574,color(0xf0efec),7)
            let s=min(328/980.0,556/extent), tx=1210-490*s
            layer{
                shadow(0.16,12,3);rect(tx,88,980*s,extent*s,white)
            }
            layer{
                cg.clip(to:box(tx,88,980*s,extent*s));local(tx,88,s){route()}
            }
            rect(1025,662,345,53,milk)
            text("980 × \(Int(extent).formatted(.number.locale(Locale(identifier:"en_US")))) px",1029,689,22,black,.medium)
            let move=step(t,2.63,0.84)
            pointer(704+626*move,414+34*sin(scrollY/68)*(1-move)+378*move,t-3.5)
        }
    }
    if t<1.54{keys(["2"],"切换滚动截图",t+0.12)}
    else if !portrait {heading("一边滚，一边看长图。",959,44)}
}
func clipboard(_ t:Double) {
    let a=arrive(t*1.68), focus=step(t,0.58,0.85), hit=step(t,1.39,0.26), leave=step(t,2.94,0.31)
    landscape(t+10.5)
    rect(0,0,w,h,color(0x101110,0.85))
    if portrait {
        heading("集合地点，",369,89,white)
        heading("刚才复制过。",487,89,white)
    }
    let s=(portrait ? 0.86:0.962)+focus*(portrait ? 0.095:0.070)+hit*(portrait ? 0:0.249)
    let center=mix(portrait ? 530:872,530,focus)
    let base=(portrait ? 1001.0:455.0)+46*(1-a)+86*leave
    let pick=crop(paste,0,0,1062,804)
    layer(a*(1-leave)){
        pivot(cx,base,center,402-147*hit,s*(1-0.16*leave)) {
            let width=portrait ? 1062.0:1744-682*focus
            let height=804-319*hit
            float(0,0,width,height,24,night){
                place(paste,0,0,1744)
                if portrait || focus>0.99{
                    rect(860,25,184,49,night)
                    rect(871,29,157,42,color(0x343433),9)
                    text("预览  ⌘Y",949,49,23,color(0xe1e1dd),.medium,0.5)
                }
                if t>1.15{
                    rect(86,103,912,47,color(0x282827))
                    let val=t<1.45 ? "码":"码头"
                    text(val,98,125,31,paper)
                    rect(val.count==1 ? 132:163,107,2,36,paper)
                }
                if hit>0 {
                    layer(hit){
                        rect(0,167,1062,640,night)
                        rect(35,177,958,92,color(0x3b3b3a),14)
                        rect(48,188,92,70,color(0x30302e),13)
                        for i in 0..<3{rect(73,204+Double(i)*15,i==2 ? 31:44,3,color(0xbeBeba),1.5)}
                        text(chatText,166,206,26,paper,.semibold)
                        text("文本  ·  前台 备忘录",166,242,22,color(0xcecfca))
                        text("14:22",862,221,23,color(0xc2c2c2),.medium)
                        text("★",941,221,28,color(0xb8b8b8))
                        place(crop(pick,880,715,182,89),880,height-89,182)
                        text("⌘E  内容快选       ⌥↩  纯文本       ⌘V  粘贴",33,height-43,21,paper,.medium)
                    }
                }
            }
        }
    }
    if t<1.97{keys(["⇧","⌘","V"],"打开剪贴板",t+0.05,true)}
    else {keys(["↩"],"取回这段话",t-1.97,true)}
}
func reply(_ t:Double) {
    landscape(13.75+t,0.37)
    let a=arrive(t*2.12), send=step(t,0.82,0.38), out=step(t,1.97,0.28)
    let scale=portrait ? 0.86:1.025
    layer((1-out)*a){
        pivot(cx,cy-(portrait ? 0:66)+(1-a)*65-out*81,570,400,scale) {
            float(0,0,1140,800,39,white) {
                text("骑行小队",570,52,32,black,.semibold,0.5)
                rect(0,101,1140,2,color(0xe7e7e5))
                rect(52,146,490,83,color(0xf0f0ed),31)
                text("周六骑多远？从哪儿出发？",84,187,34,black,.medium)
                let dy=76*(1-send)
                local(408,278+dy,468/1440.0){
                    frame(chart,0,0,1440,30)
                    arrow(1)
                }
                frame(thumb,905,246+dy,136,10)
                rect(48,672,1044,91,color(0xf3f3ef),31)
                rect(1014,688,58,58,black,29)
                text("↑",1043,714,37,paper,.medium,0.5)
                let bx=80+315*send,by=717-112*send
                rect(bx-28,by-42,678,84,black.withAlphaComponent(send),31)
                let replyWidth=text(chatText,bx,by,33,send>0.58 ? white:black,.medium)
                if send==0{rect(bx+replyWidth+4,by-19,2,38,black)}
                let press=step(t,0.10,0.68)
                pointer(811+234*press,787-76*press-71*sin(press*pi),t-0.82)
            }
        }
    }
    if t<0.84{keys(["⌘","V"],"粘贴到对话",t+0.1)}
    else if portrait {heading("路线和集合点，发出。",394,56)}
}
func tasks(_ t:Double) {
    landscape(16+t,0.20)
    let a=arrive(t*1.92), commit=step(t,2.14,0.19), out=step(t,2.83,0.17)
    let size=(portrait ? 1.016:1.10)+0.052*step(t,0,2.45)
    let time=[0.46,0.58,0.68,0.84,0.96,1.13,1.27,1.40,1.55,1.65]
    let n=time.filter{$0<t}.count
    let mid=portrait ? 925.0:531.0
    heading("还得查一下补给点。",portrait ? 445:116,portrait ? 68:53)
    layer(a*(1-out)){
        pivot(cx,mid+48*(1-a)-110*out,456,295,size*(0.97+0.03*a-0.13*out)){
            frame(taskWindow,0,0,912,25)
            if commit<1 {
                let empty=crop(taskWindow,20,372,872,24)
                cg.draw(empty,in:box(16,197,880,165))
                place(crop(taskWindow,22,281,861,64),22,206+75*commit,861)
                layer(1-commit){
                    rect(215,26,185,44,color(0xfafafa))
                    text("0 项未完成",225,47,24,color(0x868583))
                }
                if n>0 {
                    rect(92,108,673,58,color(0xf0f0ee))
                    let width=text(String(task.prefix(n)),97,136,30,black)
                    rect(101+width,118,2,36,black)
                }
                layer(commit) { place(crop(taskWindow,20,201,872,72),20,201,872) }
            }
        }
    }
    if t<1.88 {keys(["⇧","⌘","L"],"今日待办",t+0.13)}
    else {keys(["↩"],"添加待办",t-1.88)}
}
func workbench(_ t:Double){
    landscape(19+t)
    let a=arrive(t*1.85),out=step(t,1.91,0.38),z=step(t,0.30,0.79)
    let s=(portrait ? 0.65:0.656)+(portrait ? 0.53:0.50)*z
    let x=mix(portrait ? 754:940,portrait ? 692:835,z),y=mix(618,portrait ? 440:392,z)
    if portrait{heading("记进今天的待办。",302,69)}
    layer((1-out)*a){
        pivot(cx,(portrait ? 971:478)+19*(1-a)+out*36,x,y,s*(1-0.15*out)) {
            frame(today,0,0,1880,28)
            let d=step(t,0.32,0.81), finish=step(t,1.18,0.18)
            if finish>0 {
                dot(373,343,14*finish,color(0x74746f))
                line(pt(367,343),pt(372,348),white,2);line(pt(372,348),pt(380,337),white,2)
                line(pt(407,344),pt(407+258*finish,344),graphite,2)
            }
            let roll=step(t,1.28,0.28)
            pointer(735-362*d+36*roll,516-173*d-90*sin(d*pi)+29*roll,t-1.18)
        }
    }
    if t>1.36 && t<2.28 {keys(["⌘","W"],"收起工作台",t-1.36)}
}
func outro(_ t:Double) {
    landscape(37+t)
    let a=arrive(t*1.83),b=arrive((t-0.17)*1.72)
    let center=portrait ? 535.0:215.0, s=portrait ? 1.11:1.0
    layer(a) {
        pivot(cx,center+55*(1-a),283,78,s) {
            logo(0,0,157)
            text("Glide",190,71,156,black,.semibold)
        }
    }
    layer(b){
        text("github.com/BinInk/Glide",cx,center+149+30*(1-b),portrait ? 47:42,black,.medium,0.5,"Menlo")
    }
}
// The five interruptions share the same ride, chat and meeting. No private data or live audio.
func interruption(_ t:Double, _ lead:String, _ question:String, _ code:String, _ duration:Double) {
    landscape(t+3,0.45)
    let intro=arrive(t*1.8), second=arrive((t-0.17)*1.55), out=step(t,duration-0.25,0.25)
    let y=portrait ? 660.0:310.0
    signature()
    layer(1-out){
        let small=portrait ? 42.0:34.0
        layer(intro) {
            heading(lead,y-55+25*(1-intro),portrait ? 56:61,graphite)
        }
        layer(second){
            heading(question,y+63+42*(1-second),portrait ? 72:95,black)
            let x=cx-182, at=y+225
            rect(x,at,364,74,black,37)
            text(code,cx,at+36,small-4,paper,.medium,0.5)
        }
    }
}
func meeting(_ t:Double) {
    landscape(t+17,0.29)
    let appear=arrive(t*1.9), end=step(t,4.99,0.26)
    let stop=step(t,1.94,0.20), convert=step(t,2.86,0.27)
    let y=portrait ? 924.0:532.0
    heading(t<2.20 ? "先问大家，能录音吗？" : "会后，在本机转成文字。",portrait ? 387:123,portrait ? 64:68)
    layer(appear*(1-end)) {
        pivot(cx,y+(1-appear)*36,550,275,(portrait ? 0.87:1.1)*(1+0.035*step(t,1.5,2.0))) {
            float(0,0,1100,550,32,white) {
                text("会议记录",51,57,40,black,.semibold)
                let live=t>=0.55 && t<2.05
                if t>=0.55 {
                    text(live ? (t<1.5 ? "00:01":"00:02"):"沿江骑行.m4a",1044,57,29,graphite,.medium,1)
                }
                rect(45,105,1010,2,color(0xe3e3de))
                if t<0.55{
                    rect(50,145,155,66,black,14)
                    text("录音",127,177,32,white,.medium,0.5)
                    text("已征得参与者同意",50,326,36,graphite)
                } else if stop<1 {
                    rect(50,145,163,64,color(0xeeeeeb),12)
                    text("暂停",131,175,30,black,.medium,0.5)
                    rect(815,145,234,64,black,12)
                    text("停止并保存",932,175,30,white,.medium,0.5)
                    for j in 0..<89 {
                        let u=Double(j),envelope=pow(sin(pi*(u+0.4)/89),0.56)
                        let amp=7+envelope*(26+82*abs(sin(u*0.51-t*6)*cos(u*0.10+t*3)))
                        rect(62+11*u,351-amp/2,5.6,amp,black.withAlphaComponent(j<78 ? 0.83:0.23),3)
                    }
                    text("正在录制麦克风声音",550,479,29,graphite,.regular,0.5)
                } else {
                    rect(48,142,256,66,color(0xf1f1ee),14)
                    text("简体中文",176,175,31,black,.medium,0.5)
                    rect(811,143,236,66,black,14)
                    text("本机转录",929,175,31,white,.medium,0.5)
                    if convert<1 {
                        text("已保存录音",51,341,37,graphite)
                    } else {
                        text("逐字稿",50,267,28,graphite,.medium)
                        let entries=["周六八点，在东岸码头集合。","我来核对路线上的补给点。"]
                        for (i,s) in entries.enumerated() {
                            let a=arrive((t-3.10-Double(i)*0.34)*1.83)
                            layer(a) { text(s,50,343+Double(i)*80+22*(1-a),42,black,.medium) }
                        }
                    }
                }
            }
            let x=mix(127,930,step(t,0.67,1.15))
            pointer(x,179+123*sin(pi*step(t,0.67,1.15)),t<1 ? t-0.47:t<2.41 ? t-1.92:t-2.85)
        }
    }
    heading(t<2.2 ? "对话照常，Glide 录下声音。" : "示例转录结果 · 需本机语音资源",portrait ? 1370:961,portrait ? 40:35,graphite)
}
func newFile(_ t:Double) {
    landscape(22+t,0.35)
    let enter=arrive(t*1.64), reveal=step(t,0.74,0.20), sub=step(t,1.53,0.18)
    let save=step(t,2.85,0.23), done=step(t,4.35,0.18), exit=step(t,5.73,0.27)
    let title=t<2.85 ? "写纪要，先开编辑器？" : "就在当前文件夹新建。"
    heading(title,portrait ? 392:120,portrait ? 65:66)
    layer(enter*(1-exit)){
        pivot(cx,cy+38*(1-enter),578,340,(portrait ? 0.86:1.015)*(1+0.032*sub)) {
            float(0,0,1156,680,31,white) {
                rect(0,0,1156,102,color(0xf4f4f1))
                for i in 0...2 {dot(49+Double(i)*35,50,11,color(0xc8c8c2))}
                text("骑行小队",202,50,37,black,.semibold)
                text("Finder",1095,50,30,graphite,.medium,1)
                for (i,name) in ["路线图.png","集合地点.txt","骑行纪要.md"].enumerated() {
                    let dy=169.0+Double(i)*80.0
                    layer(i==2 ? done:1) {
                        if i==2 {rect(28,dy-36,1100,72,color(0xe8e8e4),11)}
                        rect(61,dy-24,38,48,color(0xc7c7bf),5)
                        rect(64,dy-21,32,42,white,3)
                        for n in 0...2 {rect(71,dy-10+Double(n)*9,18,2,graphite)}
                        text(name,122,dy,32,black,.medium)
                    }
                }
            }
            layer(reveal*(1-save)) {
                float(239,279,340,226,18,color(0xf8f8f6)){
                    if sub>0{rect(9,12,322,62,black,10)}
                    text("新建文件",30,41,34,sub>0 ? white:black,.medium)
                    text("›",310,39,38,sub>0 ? white:black,.semibold,1)
                    text("粘贴为文件…",30,111,32,black)
                    text("复制路径",30,176,32,black)
                }
                layer(sub){
                    float(579,272,454,347,20,color(0xf8f8f6)){
                        for (i,item) in ["纯文本 (.txt)","Markdown (.md)","CSV 表格 (.csv)","JSON (.json)","我的模板…"].enumerated(){
                            let on=i==1 && t>2.24
                            if on{rect(10,77,434,63,black,10)}
                            text(item,31,44+Double(i)*65,33,on ? white:black,.medium)
                        }
                    }
                }
            }
            layer(save*(1-done)){
                float(152,135,852,386,24,paper){
                    text("新建 Markdown",47,57,38,black,.semibold)
                    rect(42,111,770,81,white,11)
                    let name=t<3.32 ? "未命名.md" : "骑行纪要.md"
                    text(name,66,152,38,black,.medium)
                    text("位置　骑行小队",52,242,30,graphite)
                    rect(628,282,181,68,black,15)
                    text("创建",718,316,32,white,.medium,0.5)
                }
            }
            let a=step(t,0.18,0.56),b=step(t,0.99,0.59),c=step(t,1.75,0.67),d=step(t,3.56,0.65)
            let x=389-150*a+259*b+302*c+73*d, y=534-255*a+41*b+63*c+68*d
            pointer(x,y,t<1.4 ? t-0.71:t<3.3 ? t-2.79:t-4.29)
        }
    }
    heading(t<3 ? "启用 Glide 访达扩展后，在空白处右键。" : "输入文件名，点「创建」。",portrait ? 1378:972,portrait ? 39:36,graphite)
}
func boxDemo(_ t:Double){
    landscape(30+t,0.62)
    let enter=arrive(t*2.9), draw=step(t,0.14,0.75), recolor=step(t,1.39,0.10), heavy=step(t,2.14,0.12)
    let s=portrait ? 0.82:0.96, y=portrait ? 975.0:543.0
    heading(t<1.19 ? "默认画框，拖出范围。" : "刚画好的框，直接调。",portrait ? 384:113,portrait ? 67:64)
    layer(enter) {
        pivot(cx,y,562,350,s) {
            float(0,0,1124,706,22,white){
                place(crop(chart,450,169,966,572),0,0,1124)
                rect(0,0,1124,230,color(0xf6f1e5))
                text("本周骑行距离",45,67,32,graphite,.medium)
                text("48.6 公里",44,143,62,black,.semibold)
                if draw>0 {
                    cg.setStrokeColor((recolor>0 ? color(0xca4537):black).cgColor)
                    cg.setLineWidth(4+7*heavy)
                    cg.stroke(box(737,178,148*draw,378*draw))
                }
            }
            let x0=737+148*draw,y0=178+378*draw
            let a=step(t,0.92,0.43),b=step(t,1.61,0.48),c=step(t,2.35,0.39)
            float(60,570,1004,113,20,white){
                text("矩形",43,56,31,black,.semibold)
                for (i,col) in [black,color(0xca4537),color(0xe99a21),color(0x2a735f),color(0x2360b1)].enumerated(){
                    let x=209+Double(i)*61
                    dot(x,56,19,col)
                    if i==(recolor>0 ? 1:0){cg.setLineWidth(3);cg.setStrokeColor(black.cgColor);cg.strokeEllipse(in:box(x-26,30,52,52))}
                }
                text("线宽",529,56,30,graphite)
                for i in 0..<4 {
                    let x=679+Double(i)*77,height=[3.0,6.0,11.0,17.0][i]
                    if i==(heavy>0 ? 2:1) {rect(x-32,24,64,64,color(0xe8e8e4),10)}
                    rect(x-20,56-height/2,40,height,black,height/2)
                }
            }
            let x=mix(mix(x0,330,a),893,b)
            pointer(x, mix(y0,626,a)-sin(a*pi)*107-42*sin(pi*b)+36*c,t<1.75 ? t-1.38:t-2.12)
        }
    }
    if t<2.48 {heading("不用切换到选择工具。",portrait ? 1372:977,40,graphite)}
    else {keys(["⌘","↩"],"复制并返回",t-2.48)}
}

func draw(_ t:Double){
    layer {
        if portrait{cg.translateBy(x:0,y:840)}
        rect(0,0,w,h,paper)
        switch t {
        case ..<0: cover()
        case ..<2.25: interruption(t+0.12,"刚才复制的集合地点，","又得翻回去找？","剪贴板历史",2.37)
        case ..<5.5: clipboard(t-2.25)
        case ..<7.75: reply(t-5.5)
        case ..<9.75: interruption(t-7.75,"回了条消息，","刚要做什么来着？","今日待办",2)
        case ..<12.75: tasks(t-9.75)
        case ..<15.25: workbench(t-12.75)
        case ..<17.25: interruption(t-15.25,"临时开会，","边听边记，跟不上？","会议记录",2)
        case ..<22.5: meeting(t-17.25)
        case ..<28.5: newFile(t-22.5)
        case ..<29.75: window(t-28.5)
        case ..<33: boxDemo(t-29.75)
        case ..<37: panorama(t-33)
        default: outro(t-37)
        }
    }
}
if let dir=samples {
    let times=[-1.0,1.5,4.4,6.9,9.1,11.9,14.4,16.5,18.6,19.9,21.65,25.0,26.5,27.85,29.3,30.65,32.15,35.6,38.6]
    for (n,t) in times.enumerated() {
        draw(t)
        let image=NSBitmapImageRep(cgImage:cg.makeImage()!)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dir+"/still-\(n).png"))
    }
} else {
    for f in 0..<1200 {
        try autoreleasepool{
            draw(Double(f)/30)
            try FileHandle.standardOutput.write(contentsOf:Data(bytesNoCopy:mem,count:W*H*4,deallocator:.none))
        }
    }
}
