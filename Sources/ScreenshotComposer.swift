import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct StitchPiece: Identifiable {
    let id = UUID()
    let image: CGImage
    let label: String
    var trimTop = 0
    var trimBottom = 0
    var height: Int { image.height - trimTop - trimBottom }
}

struct ScreenshotSeam: Equatable {
    let bottomOfFirst: Int
    let topOfSecond: Int

    /// Ignore a blinking insertion caret, but not a page moving by even one text row.
    static func isStationary(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        let width = min(256,a.width), height = min(1024,a.height)
        func pixels(_ image: CGImage) -> [UInt8] {
            var bytes = [UInt8](repeating:0,count:width*height*4)
            bytes.withUnsafeMutableBytes { buffer in
                let context = CGContext(data:buffer.baseAddress,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                    space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
            }
            return bytes
        }
        let first = pixels(a), second = pixels(b)
        let allowance = max(2,width*height/1000)
        var changed = 0
        for index in stride(from:0,to:first.count,by:4) {
            if (0..<3).contains(where:{ abs(Int(first[index+$0])-Int(second[index+$0])) > 18 }) { changed += 1 }
            if changed > allowance { return false }
        }
        return true
    }

    /// A thumbnail keeps the original row count. Compare distant rows to avoid confusing plain backgrounds with overlap.
    static func detect(_ a: CGImage, _ b: CGImage, live: Bool = false) -> ScreenshotSeam? {
        guard a.width == b.width, min(a.height,b.height) >= 56, max(a.height,b.height) <= 16_384 else { return nil }
        // Preserve enough horizontal detail to distinguish nearby lines of text.
        let columns = 128
        func samples(_ image: CGImage) -> [UInt8] {
            var output = [UInt8](repeating:0,count:columns*4*image.height)
            output.withUnsafeMutableBytes { bytes in
                guard let cg = CGContext(data:bytes.baseAddress,width:columns,height:image.height,bitsPerComponent:8,bytesPerRow:columns*4,
                                         space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                cg.interpolationQuality = .medium
                cg.draw(image,in:CGRect(x:0,y:0,width:columns,height:image.height))
            }
            return output
        }
        let first = samples(a), second = samples(b)
        func difference(_ bytes: [UInt8], _ row: Int, _ other: [UInt8], _ target: Int) -> Double {
            let i = row*4*columns, j = target*4*columns
            var error = 0
            for col in stride(from:0,to:columns*4,by:4) {
                error += abs(Int(bytes[i+col])-Int(other[j+col]))
                error += abs(Int(bytes[i+col+1])-Int(other[j+col+1]))
                error += abs(Int(bytes[i+col+2])-Int(other[j+col+2]))
            }
            return Double(error)/Double(columns*3)
        }
        let common = min(a.height,b.height)
        var header = 0, footer = 0
        while header < common/5 && difference(first,header,second,header) < 1.3 { header += 1 }
        while footer < common/5 && difference(first,a.height-1-footer,second,b.height-1-footer) < 1.3 { footer += 1 }
        let maxOverlap = common - header - footer - 2
        let minimum = live ? max(24,min(144,common/4)) : 20
        guard maxOverlap > minimum else { return nil }
        var candidates = [(overlap:Int,error:Double)]()
        let rows = 15
        for overlap in minimum...maxOverlap {
            let start = a.height-footer-overlap
            var score = 0.0, variation = 0.0
            for sample in 0..<rows {
                let offset = (overlap-1)*sample/(rows-1)
                score += difference(first,start+offset,second,header+offset)
                variation += difference(first,start+offset,first,start)
                if score > 5*Double(rows) { break }
            }
            if variation > 2.4*Double(rows), score <= 5*Double(rows) { candidates.append((overlap,score/Double(rows))) }
        }
        if live {
            // Sparse tables often have the same fifteen sampled rows when
            // scrolling backwards. Verify the whole overlap, including ink
            // between the samples, before admitting any new pixels.
            var checked = [(overlap:Int,error:Double)]()
            for candidate in candidates.sorted(by:{ $0.error < $1.error }).prefix(32) {
                let n = candidate.overlap
                let start = a.height-footer-n
                var total = 0.0, bad = 0, detail = 0
                for row in 0..<n {
                    let d = difference(first,start+row,second,header+row)
                    total += d
                    if d > 1.6 { bad += 1 }
                    if row > 0 && difference(first,start+row,first,start+row-1) > 1.1 { detail += 1 }
                    if bad > max(2,n/24) || total > Double(n)*0.65 { break }
                }
                guard bad <= max(2,n/24), total <= Double(n)*0.65, detail >= 5 else { continue }
                checked.append((n,total/Double(n)))
            }
            candidates = checked
        }
        guard let best = candidates.min(by:{ $0.error < $1.error }) else { return nil }
        if let other = candidates.filter({ abs($0.overlap-best.overlap) > 2 }).min(by:{ $0.error < $1.error }),
           other.error < max(0.35,best.error * 2.5) { return nil }
        return ScreenshotSeam(bottomOfFirst:footer,topOfSecond:header+best.overlap)
    }
}

enum StitchStyle: String, CaseIterable {
    case plain = "长图无缝", paper = "白底留白", card = "圆角卡片"
    var margin: Int { self == .plain ? 0 : 32 }
    var gap: Int { self == .plain ? 0 : 24 }
}

final class ScreenshotComposer: ObservableObject {
    @Published private(set) var pieces = [StitchPiece]()
    @Published var selected: UUID?
    @Published var style = StitchStyle.plain { didSet { refreshPreview() } }
    @Published private(set) var preview: NSImage?
    @Published var message = ""
    var onExport: (Data) -> Bool = { _ in true }
    private var panel: NSPanel?
    var width: Int { (pieces.map { $0.image.width }.max() ?? 0) + 2*style.margin }
    var height: Int { pieces.reduce(0) { $0+$1.height } + max(0,pieces.count-1)*style.gap + 2*style.margin }
    var active: StitchPiece? { pieces.first(where:{ $0.id == selected }) }

    func present() {
        if panel == nil {
            let p = NSPanel(contentRect:CGRect(x:0,y:0,width:720,height:460),styleMask:[.closable,.titled,.resizable],backing:.buffered,defer:false)
            p.title = "长截图与多图拼接"
            p.contentMinSize = CGSize(width:590,height:370)
            p.isReleasedWhenClosed = false
            p.contentView = NSHostingView(rootView:ScreenshotComposerPanel(model:self).padding(16))
            p.center()
            panel = p
        }
        NSApp.unhide(nil); NSApp.activate(); panel?.makeKeyAndOrderFront(nil)
    }

    func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for url in p.urls {
            do { try add(Data(contentsOf:url),label:url.lastPathComponent) }
            catch { message = error.localizedDescription; break }
        }
    }

    @discardableResult
    func add(_ png: Data, label: String) throws -> StitchPiece {
        try appendImage(AnnotationModel.decode(png),label:label)
    }
    @discardableResult
    func appendImage(_ cg: CGImage, label: String) throws -> StitchPiece {
        guard pieces.count < 24 else { throw DocumentToolError.message("每组最多容纳 24 张图，已加入的片段仍可编辑。") }
        let pixels = pieces.reduce(cg.width*cg.height) { $0 + $1.image.width*$1.image.height }
        guard pixels <= 70_000_000 else { throw DocumentToolError.message("原图总像素超过七千万，请分组导出。") }
        let entry = StitchPiece(image:cg,label:label)
        pieces.append(entry); selected = entry.id; message = ""; refreshPreview()
        return entry
    }

    func reset() { pieces.removeAll(); selected = nil; message = ""; refreshPreview() }

    func remove() {
        guard let index = pieces.firstIndex(where:{ $0.id == selected }) else { return }
        pieces.remove(at:index)
        message = ""
        selected = pieces.isEmpty ? nil : pieces[min(index,pieces.count-1)].id
        refreshPreview()
    }
    func move(_ offset: Int) {
        guard let i = pieces.firstIndex(where:{ $0.id == selected }), pieces.indices.contains(i+offset) else { return }
        pieces.swapAt(i,i+offset); refreshPreview()
    }

    func trim(top: Int, bottom: Int) {
        guard let i = pieces.firstIndex(where:{ $0.id == selected }) else { return }
        pieces[i].trimTop = min(pieces[i].image.height-1,max(0,top))
        pieces[i].trimBottom = min(pieces[i].image.height-pieces[i].trimTop-1,max(0,bottom))
        refreshPreview()
    }

    @discardableResult func detect(at index: Int) -> Bool {
        guard index > 0, pieces.indices.contains(index),
              let seam = ScreenshotSeam.detect(pieces[index-1].image,pieces[index].image),
              seam.bottomOfFirst < pieces[index-1].image.height-pieces[index-1].trimTop,
              seam.topOfSecond < pieces[index].image.height-pieces[index].trimBottom else { return false }
        pieces[index-1].trimBottom = seam.bottomOfFirst
        pieces[index].trimTop = seam.topOfSecond
        return true
    }

    func autoTrim() {
        guard pieces.count > 1 else { return }
        var failed = 0
        for i in 1..<pieces.count where !detect(at:i) { failed += 1 }
        message = failed == 0 ? "重叠内容已对齐，导出前可在右侧检查。" : "有 \(failed) 处接缝无法可靠对齐。选择片段并调整上下裁切。"
        refreshPreview()
    }

    func loadSession(_ frames: [StitchPiece], note: String) {
        pieces = frames
        selected = frames.last?.id
        message = note
        style = .plain
    }

    // Immutable input permits live thumbnails and the final export to run off the main thread.
    static func render(_ pieces: [StitchPiece], style: StitchStyle, scale: CGFloat) throws -> CGImage {
        let width = (pieces.map { $0.image.width }.max() ?? 0) + 2*style.margin
        let height = pieces.reduce(0) { $0+$1.height } + max(0,pieces.count-1)*style.gap + 2*style.margin
        guard !pieces.isEmpty, width > 0, height > 0 else { throw DocumentToolError.message("请先加入图片。") }
        if scale == 1 && width > 70_000_000/height { throw DocumentToolError.message("拼接成品超过七千万像素，请减少留白或拆分为多组。") }
        guard let ctx = CGContext(data:nil,width:max(1,Int(ceil(CGFloat(width)*scale))),height:max(1,Int(ceil(CGFloat(height)*scale))),
                                  bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        ctx.scaleBy(x:scale,y:scale)
        if style != .plain {
            ctx.setFillColor(CGColor(gray:style == .paper ? 1 : 0.95,alpha:1)); ctx.fill(CGRect(x:0,y:0,width:width,height:height))
        }
        var top = height-style.margin
        for piece in pieces {
            let y = top-piece.height
            let r = CGRect(x:(width-piece.image.width)/2,y:y,width:piece.image.width,height:piece.height)
            let radius: CGFloat = style == .card ? min(18,r.height/2,r.width/2) : 0
            let shape = CGPath(roundedRect:r,cornerWidth:radius,cornerHeight:radius,transform:nil)
            if style == .card {
                ctx.saveGState()
                ctx.setShadow(offset:CGSize(width:0,height:-3),blur:9,color:CGColor(gray:0,alpha:0.22))
                ctx.setFillColor(CGColor(gray:1,alpha:1)); ctx.addPath(shape); ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.saveGState(); ctx.addPath(shape); ctx.clip()
            ctx.draw(piece.image,in:CGRect(x:r.minX,y:r.minY-CGFloat(piece.trimBottom),width:CGFloat(piece.image.width),height:CGFloat(piece.image.height)))
            ctx.restoreGState()
            top = y-style.gap
        }
        guard let image = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }

    func refreshPreview() {
        guard !pieces.isEmpty else { preview = nil; return }
        let scale = min(1,600/CGFloat(width),660/CGFloat(height))
        preview = (try? Self.render(pieces,style:style,scale:scale)).map { NSImage(cgImage:$0,size:.zero) }
    }
    func png() throws -> Data {
        try Self.png(pieces,style:style)
    }
    static func png(_ pieces: [StitchPiece], style: StitchStyle) throws -> Data {
        let image = try render(pieces,style:style,scale:1)
        guard let png = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
        return png
    }
    func useResult() {
        do { if onExport(try png()) { panel?.orderOut(nil) } }
        catch { message = error.localizedDescription }
    }
}

private struct ScreenshotComposerPanel: View {
    @ObservedObject var model: ScreenshotComposer
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Button("加入图片…") { model.choose() }
                Button("检测接缝") { model.autoTrim() }.disabled(model.pieces.count < 2)
                Spacer()
                Picker("样式",selection:$model.style) { ForEach(StitchStyle.allCases,id:\.self) { Text($0.rawValue).tag($0) } }.fixedSize()
            }
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:8) {
                    List(model.pieces,selection:$model.selected) { item in Text(item.label).lineLimit(1).tag(item.id) }
                    HStack {
                        Button { model.move(-1) } label: { Image(systemName:"arrow.up") }
                        Button { model.move(1) } label: { Image(systemName:"arrow.down") }
                        Spacer()
                        Button { model.remove() } label: { Image(systemName:"trash") }
                    }.disabled(model.active == nil)
                    if let item = model.active {
                        HStack {
                            Text("上裁").font(.caption)
                            TextField("像素",value:Binding(get:{ item.trimTop },set:{ model.trim(top:$0,bottom:item.trimBottom) }),format:.number)
                            Text("下裁").font(.caption)
                            TextField("像素",value:Binding(get:{ item.trimBottom },set:{ model.trim(top:item.trimTop,bottom:$0) }),format:.number)
                        }
                    }
                }.frame(width:210)
                Group {
                    if let preview = model.preview { Image(nsImage:preview).resizable().scaledToFit() }
                    else { Text("按从上到下的顺序加入截图").foregroundStyle(.secondary) }
                }.padding(10).frame(maxWidth:.infinity,maxHeight:.infinity).background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:8))
            }
            if !model.message.isEmpty { Text(model.message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                if !model.pieces.isEmpty { Text("\(model.width) × \(model.height) px").monospacedDigit().foregroundStyle(.secondary) }
                Spacer()
                Button("生成截图结果") { model.useResult() }.buttonStyle(GlidePrimaryStyle()).disabled(model.pieces.isEmpty)
            }
        }
    }
}
