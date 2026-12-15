// Lake at dawn. An original procedurally drawn landscape. No downloaded assets.
// The same composition is used for the screenshot exercise, the film and the disk image.
import AppKit
import simd

let W=3200,H=1200,scale=2.0
let rgb=CGColorSpace(name:CGColorSpace.sRGB)!
func context(_ w:Int,_ h:Int)->CGContext{
    CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
}
let ctx=context(W,H)
func clamp(_ t:Double)->Double{max(0,min(t,1))}
func fade(_ t:Double)->Double{let k=clamp(t);return k*k*(3-2*k)}
var seed:UInt64=8142526
func roll()->Double {
    seed=seed &* 6364136223846793005 &+ 1442695040888963407
    return Double(seed>>32)/4294967296.0
}
func mix(_ a:Double,_ b:Double,_ d:Double)->Double{a+(b-a)*d}
let table=(0..<65536).map{_ in roll()-0.5}
func noise(_ x:Double,_ y:Double)->Double {
    let a=Int(floor(x)),b=Int(floor(y)),s=fade(x-Double(a)),t=fade(y-Double(b))
    let i=(a+b*3259)&65535
    return mix(mix(table[i],table[(i+1)&65535],s),mix(table[(i+3259)&65535],table[(i+3260)&65535],s),t)
}
func fractal(_ x:Double,_ y:Double)->Double{
    var v=0.0,x=x,y=y,k=1.0
    for _ in 0..<7{v+=k*noise(x,y);x=x*2.08+431;y=y*2.01+281;k*=0.57}
    return v
}
struct Ridge {
    var coords:[Double]
    var black,rough,base:Double
}
let ranges=[
    Ridge(coords:[190,148,177,205,161,212,235,261,216,252,185,149,212,177,107,134,152],black:0.15,rough:69,base:375),
    Ridge(coords:[147,185,126,187,245,237,273,301,280,271,260,219,202,242,165,152,107],black:0.22,rough:64,base:391),
    Ridge(coords:[191,152,215,257,282,275,296,315,355,354,300,270,244,238,225,183,132],black:0.34,rough:51,base:395),
    Ridge(coords:[151,204,253,238,289,313,335,374,389,378,342,311,271,270,217,217,180],black:0.51,rough:40,base:398),
    Ridge(coords:[227,258,247,310,325,349,395,414,421,418,393,353,334,297,281,246,254],black:0.66,rough:39,base:414),
    Ridge(coords:[272,289,337,343,371,398,429,450,447,430,421,408,383,351,309,300,277],black:0.83,rough:22,base:424)
]
let pixels=ctx.data!.assumingMemoryBound(to:UInt8.self)
let inkColor=SIMD3(30.0,32.0,31.0),sky=SIMD3(249.0,249.0,246.0)
for i in 0..<W {
    let x=Double(i)/scale,j=Int(x/100),d=x/100-Double(j)
    var edge=[Double]()
    for (idx,r) in ranges.enumerated() {
        let jitter=fractal(x/118,Double(idx)*31.43+14.23)
        edge.append(mix(r.coords[j],r.coords[j+1],d*0.7+fade(d)*0.3)+r.rough*jitter)
    }
    for k in 0..<H {
        let y=Double(k)/scale
        let haze=fractal(x/148,y/66)
        let fine=noise(x*0.8,y*0.6)
        let v=fractal(x/27+y/56,y/84)
        var density=0.011+0.064*fade(y/370)+haze*0.035
        let surf=393.0+6*noise(x/142,78)
        let sy = y<surf ? y : 2*surf-y+6*noise(x/75,y/1.3)+0.17*(y-surf)*noise(x/31,y/2.8)
        for idx in 0..<ranges.count {
            let ridge=ranges[idx]
            let currentY = (idx>=4 && y<ridge.base) ? y:sy
            let rise=currentY-edge[idx]
            if rise < -9 || currentY>ridge.base { continue }
            let level=ridge.black
            let wash=fade((rise+3+fine*3)/(10-Double(idx)*1.38))
            let m=fade((currentY+23*haze-edge[idx])/max(4,ridge.base-edge[idx]))
            let dry=0.88+v*0.26+0.09*fine+0.28*haze
            let tone=level*dry*(1-(idx>3 ? 0.43:0.78)*m)+0.047
            density=mix(density,max(density,tone),wash)
        }
        if y>surf {
            let ripple=fractal(x/42,y/1.7)
            let water=0.041+0.035*haze+ripple*0.047+0.018*noise(x/12,y)
            let reflection=0.38*(1-fade((y-surf)/196))
            let shore=fade((y-surf)/4)
            let shoreStop = (edge[5]<414 ? 422.0 : (edge[4]<409 ? 412.0 : surf))
            density=mix(density,water+reflection*density,shore*fade((y-shoreStop)/4))
        }
        density*=fade(y/125)
        let paperNoise = (roll()-0.5)*(4+17*density)+fine*3
        let value=sky+(inkColor-sky)*clamp(density)+SIMD3(repeating:paperNoise)
        let off=4*(i+k*W)
        pixels[off]=UInt8(clamping:Int(value.x));pixels[off+1]=UInt8(clamping:Int(value.y));pixels[off+2]=UInt8(clamping:Int(value.z));pixels[off+3]=255
    }
}
ctx.translateBy(x:0,y:CGFloat(H));ctx.scaleBy(x:scale,y:-scale)
func polygon(_ list:[(Double,Double)],_ tone:Double,_ alpha:Double=1){
    ctx.beginPath()
    for (i,p) in list.enumerated(){let a=CGPoint(x:p.0,y:p.1);if i==0{ctx.move(to:a)}else{ctx.addLine(to:a)}}
    ctx.closePath();ctx.setFillColor(CGColor(gray:tone,alpha:alpha));ctx.fillPath()
}
func stroke(_ x:Double,_ y:Double,_ u:Double,_ v:Double,_ width:Double,_ tone:Double,_ a:Double){
    ctx.setStrokeColor(CGColor(gray:tone,alpha:a));ctx.setLineWidth(width);ctx.move(to:CGPoint(x:x,y:y));ctx.addLine(to:CGPoint(x:u,y:v));ctx.strokePath()
}
func pine(_ x:Double,_ y:Double,_ h:Double,_ alpha:Double){
    let lean=(roll()-0.5)*h*0.18
    stroke(x,y,x+lean,y-h,h*0.023,0.09,alpha)
    for n in 0..<13{
        let d=0.1+Double(n)/17
        let b=h*(0.013+d*0.225)*(0.42+roll()*0.75)
        let px=x+lean*(1-d),py=y-h*(1-d)
        polygon([(px-b,py+b*0.51),(px,py-b*0.7),(px+b,py+b*0.46),(px+b*0.21,py+b*0.19),(px,py+b*0.41)],0.06+roll()*0.15,alpha)
    }
}
// Irregular shores at two distances.
for (x0,span,y,h) in [(1447.0,252.0,417.0,42.0),(117.0,256.0,434.0,69.0),(1664.0,245.0,466.0,76.0)]{
    var row=[(Double,Double)]()
    for k in 0...Int(span*2) {
        let x=x0-span+Double(k), a=1-pow(abs((x-x0)/span),1.28)
        let level=a*h*(0.61+0.31*fractal(x/42,y))
        row.append((x,y-level))
        if roll()<0.68{pine(x,y-level+2,(3+h*0.77*pow(roll(),1.3))*a,0.55+roll()*0.4)}
    }
    polygon(row,0.11,0.96)
    for _ in 0..<1600{
        let s=roll(),x=x0+(roll()-0.5)*span*2
        let base=y+h*s*(1-abs(x-x0)/span)
        stroke(x,base,x+roll()*21,base,roll()*2,0.12,(1-s)*0.32)
    }
}
// Boat and its broken reflection. The sail repeats the folded mark in Glide's icon.
func sail(_ x:Double,_ y:Double,_ h:Double){
    ctx.saveGState();ctx.translateBy(x:x,y:y);ctx.scaleBy(x:h/95,y:h/95)
    stroke(0,-98,0,-1,1.3,0.09,1)
    polygon([(-35,-6),(-10,-4),(3,-4),(29,-6),(21,0),(-26,0)],0.08)
    polygon([(-30,-11),(-15,-45),(-2,-95),(-2,-10)],0.16)
    polygon([(2,-76),(19,-36),(25,-13),(2,-10)],0.34)
    for n in 1...6{let y = -Double(n)*11;stroke(-31-y*0.33,y,-2,y-1,0.58,0.93,0.45)}
    for _ in 0..<390{
        let f=roll(),yy=f*91
        let x=(roll()-0.5)*(53-f*41)+7*sin(yy*3)+roll()*6
        stroke(x,yy,x+roll()*10,yy,0.8,0.15,(1-f)*0.54)
    }
    ctx.restoreGState()
}
sail(884,449,80)
for _ in 0..<210{
    let x=330+roll()*950,y=434+roll()*140
    stroke(x,y,x+roll()*54,y,roll()*0.8,0.25,roll()*0.21)
}
for (x,y,w) in [(665.0,269.0,19.0),(627.0,248.0,12.0),(592.0,277.0,9.0),(698.0,232.0,12.0),(710.0,281.0,6.5)]{
    polygon([(x-w,y-0.31*w),(x-0.21*w,y-0.22*w),(x,y),(x+0.35*w,y-0.41*w),(x+w,y-0.55*w),(x+0.42*w,y-0.32*w),(x+0.05*w,y+0.15*w),(x-0.32*w,y-0.1*w)],0.16,0.96)
}
let rep=NSBitmapImageRep(cgImage:ctx.makeImage()!)
try rep.representation(using:.jpeg,properties:[.compressionFactor:0.94])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
