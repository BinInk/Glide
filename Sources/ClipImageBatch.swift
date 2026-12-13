import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import Darwin

enum ClipBatchKind:String,CaseIterable {
    case strip = "竖拼长图", pdf = "多页 PDF", jpeg = "批量压缩"
}

struct ClipBatchRow:Identifiable {
    let id = UUID()
    let label:String
    let thumb:CGImage
    let data:Data
    let width:Int
    let height:Int
    let file:ShelfEntry?

    static func load(_ entries:[ClipRecord],token:BatchCancellation) throws -> [Self] {
        var rows = [Self]()
        var bytes = 0
        func append(_ data:Data,_ title:String,_ file:ShelfEntry?) throws {
            try token.check()
            bytes += data.count
            guard rows.count < 64, bytes <= 192*1024*1024 else { throw DocumentToolError.message("每批最多 64 张、共 192 MB。请减少图片数量。") }
            guard let src = CGImageSourceCreateWithData(data as CFData,nil),
                  let type = CGImageSourceGetType(src), UTType(type as String)?.conforms(to:.image) == true,
                  CGImageSourceGetCount(src) == 1,
                  let meta = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
                  let w = meta[kCGImagePropertyPixelWidth] as? Int,let h = meta[kCGImagePropertyPixelHeight] as? Int,
                  w > 0,h > 0,w <= 50_000_000/h,
                  let thumb = thumbnail(src,limit:480) else {
                throw DocumentToolError.message("「" + title + "」无法读取。请选择单帧、5000 万像素以内的图片。")
            }
            let rotated = (meta[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
            rows.append(Self(label:title,thumb:thumb,data:data,width:rotated ? h : w,height:rotated ? w : h,file:file))
        }
        for entry in entries {
            try token.check()
            if entry.kind == .image,let data = entry.formats.values.first {
                try append(data,entry.title,nil)
            } else if entry.kind == .files && !entry.files.isEmpty {
                for ref in entry.files {
                    try token.check()
                    let name = ref.url.lastPathComponent
                    guard ref.url.isFileURL,ref.stillAtPath,!ref.cloudPlaceholder else {
                        throw DocumentToolError.message("图片已移动、被替换或尚未下载。「" + name + "」")
                    }
                    let fd = open(ref.url.path,O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
                    guard fd >= 0 else { throw DocumentToolError.message("文件不可用，请重新选择「" + name + "」。") }
                    let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
                    defer { try? handle.close() }
                    var info = stat(), path = stat()
                    guard ref.stillAtPath,fstat(fd,&info) == 0,info.st_mode & S_IFMT == S_IFREG,
                          lstat(ref.url.path,&path) == 0,info.st_dev == path.st_dev,info.st_ino == path.st_ino else {
                        throw DocumentToolError.message("文件已移动、被替换或未下载。「" + name + "」")
                    }
                    guard info.st_size > 0,info.st_size <= 192*1024*1024-bytes else {
                        throw DocumentToolError.message("文件为空或整批超过 192 MB。")
                    }
                    guard let data = try handle.read(upToCount:Int(info.st_size)),data.count == info.st_size,ref.stillAtPath else {
                        throw DocumentToolError.message("读取时文件发生变化。")
                    }
                    try append(data,name,ref)
                }
            } else { throw DocumentToolError.message("请只选择图片或包含图片的文件记录。") }
        }
        guard !rows.isEmpty else { throw DocumentToolError.message("没有可用图片。") }
        return rows
    }

    private static func thumbnail(_ src:CGImageSource,limit:Int) -> CGImage? {
        let settings:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                                       kCGImageSourceShouldCacheImmediately:true,kCGImageSourceThumbnailMaxPixelSize:limit]
        return CGImageSourceCreateThumbnailAtIndex(src,0,settings as CFDictionary)
    }

    func decode() throws -> CGImage {
        guard let src = CGImageSourceCreateWithData(data as CFData,nil),
              let image = Self.thumbnail(src,limit:max(width,height)) else { throw DocumentToolError.message("无法解码「" + label + "」。") }
        return image
    }
}

/// The user sees one new file or one complete JPEG folder, never half a set.
final class ClipBatchExport {
    let folder:CaptureSaveFolder
    let name:String
    let stage:URL
    let output:URL
    let token:BatchCancellation
    let inputs:[ShelfEntry]
    init(rows:[ClipBatchRow],kind:ClipBatchKind,destination:URL,limit:Int,token:BatchCancellation,progress:(Int)->Void = { _ in }) throws {
        try token.check()
        guard !rows.isEmpty else { throw DocumentToolError.message("没有可导出的图片。") }
        self.token = token
        inputs = rows.compactMap(\.file)
        guard inputs.allSatisfy(\.stillAtPath) else { throw DocumentToolError.message("图片文件已改变，请重新选择。") }
        folder = try CaptureSaveFolder(destination.deletingLastPathComponent())
        name = destination.lastPathComponent
        stage = try FileManager.default.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:destination,create:true)
        output = stage.appendingPathComponent("result")
        do {
            let fm = FileManager.default
            var canvas:CGContext?
            let w = rows.map(\.width).max()!,h = rows.reduce(0){ $0+$1.height }
            switch kind {
            case .jpeg:
                guard (1...1_000_000).contains(limit) else { throw DocumentToolError.message("请填写 1 至 1,000,000 kB 的整数。") }
                try fm.createDirectory(at:output,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            case .strip:
                guard w <= 60_000_000/h, h <= 100_000,
                      let c = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
                else { throw DocumentToolError.message("长图超过画布上限，请减少图片或改为多页 PDF。") }
                c.clear(CGRect(x:0,y:0,width:w,height:h))
                canvas = c
            case .pdf:
                guard let c = CGContext(output as CFURL,mediaBox:nil,nil) else { throw DocumentToolError.message("无法创建 PDF。") }
                canvas = c
            }
            var y = h
            for (index,row) in rows.enumerated() {
                try token.check()
                try autoreleasepool {
                    switch kind {
                    case .strip:
                        y -= row.height
                        canvas!.draw(try row.decode(),in:CGRect(x:(w-row.width)/2,y:y,width:row.width,height:row.height))
                    case .pdf:
                        let image = try row.decode()
                        var rect = CGRect(x:0,y:0,width:row.width,height:row.height)
                        let box = Data(bytes:&rect,count:MemoryLayout<CGRect>.size)
                        canvas!.beginPDFPage([kCGPDFContextMediaBox:box] as CFDictionary)
                        canvas!.draw(image,in:rect)
                        canvas!.endPDFPage()
                    case .jpeg:
                        let input = stage.appendingPathComponent("source-" + UUID().uuidString)
                        try row.data.write(to:input,options:.withoutOverwriting)
                        defer { try? fm.removeItem(at:input) }
                        let jpeg = try TargetJPEG.measure(input,byteLimit:limit*1000,maxEdge:nil,quality:0.92,cancellation:token)
                        let dest = output.appendingPathComponent(String(format:"%03d.jpg",index+1))
                        try jpeg.data.write(to:dest,options:.withoutOverwriting)
                    }
                }
                progress(index+1)
            }
            try token.check()
            if kind == .strip {
                guard let image = canvas?.makeImage(),let target = CGImageDestinationCreateWithURL(output as CFURL,UTType.png.identifier as CFString,1,nil)
                else { throw DocumentToolError.message("无法写入长图。") }
                CGImageDestinationAddImage(target,image,nil)
                guard CGImageDestinationFinalize(target) else { throw DocumentToolError.message("长图编码失败。") }
            }
            if kind == .pdf {
                canvas?.closePDF()
                guard CGPDFDocument(output as CFURL)?.numberOfPages == rows.count else { throw DocumentToolError.message("PDF 页数不完整，已取消导出。") }
            }
        } catch { try? FileManager.default.removeItem(at:stage); throw error }
    }
    func publish(live:()->Bool) throws -> URL {
        try token.check()
        guard live(),inputs.allSatisfy(\.stillAtPath) else { throw DocumentToolError.message("历史记录或原文件已变更，已取消导出。") }
        return try folder.withDirectory { fd in
            guard renameatx_np(AT_FDCWD,output.path,fd,name,UInt32(RENAME_EXCL)) == 0 else {
                if errno == EEXIST { throw DocumentToolError.message("目标已经存在，请更换名称。") }
                throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno))
            }
            return folder.url.appendingPathComponent(name)
        }
    }
    deinit { let old = stage; DispatchQueue.global(qos:.utility).async { try? FileManager.default.removeItem(at:old) } }
}

final class ClipImageBatch:NSObject,ObservableObject,NSWindowDelegate {
    private weak var bench:Workbench?
    private var panel:NSPanel?
    private var live:()->Bool = { false }
    private var token:BatchCancellation?
    private var timer:Timer?
    @Published private(set) var rows = [ClipBatchRow]()
    @Published private(set) var busy = false
    @Published var kind = ClipBatchKind.strip
    @Published var kilobytes = "500"
    @Published var status = ""
    @Published var selected = 0
    init(bench:Workbench) { self.bench = bench }
    deinit { timer?.invalidate(); token?.cancel() }

    func present(_ entries:[ClipRecord],live:@escaping ()->Bool = { true }) {
        if busy { panel?.makeKeyAndOrderFront(nil); bench?.notify("请先完成当前批次或取消。"); return }
        guard live() else { bench?.notify("历史记录已改变。"); return }
        clear()
        if let old = panel { old.delegate = nil; old.orderOut(nil); old.contentView = nil; panel = nil }
        self.live = live
        let p = NSPanel(contentRect:CGRect(x:0,y:0,width:574,height:398),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        p.title = "多图处理"
        p.contentMinSize = CGSize(width:528,height:335)
        p.isReleasedWhenClosed = false
        p.level = .floating
        p.hidesOnDeactivate = false
        p.delegate = self
        p.contentView = NSHostingView(rootView:ClipBatchPanel(model:self).padding(16).background(GlideStyle.surface).tint(GlideStyle.accent))
        p.center()
        panel = p
        NSApp.activate()
        p.makeKeyAndOrderFront(nil)
        let guardTimer = Timer(timeInterval:0.6,repeats:true) { [weak self] _ in
            guard let self,!self.live() else { return }
            self.clear()
            self.status = "历史已改变，请重新选择图片。"
        }
        timer = guardTimer
        RunLoop.main.add(guardTimer,forMode:.common)
        let job = BatchCancellation()
        token = job; busy = true; status = "正在准备预览…"
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = Result { try ClipBatchRow.load(entries,token:job) }
            DispatchQueue.main.async { [weak self] in
                guard let self,self.token === job else { return }
                self.busy = false; self.token = nil
                do {
                    guard self.live() else { self.clear(); self.status = "历史已改变，请重新选择图片。"; return }
                    self.rows = try result.get()
                    self.status = ""
                } catch { self.status = error.localizedDescription }
            }
        }
    }
    func move(_ delta:Int) {
        let next = selected+delta
        guard !busy,rows.indices.contains(selected),rows.indices.contains(next) else { return }
        rows.swapAt(selected,next)
        selected = next
    }
    func cancel() {
        token?.cancel()
        token = nil
        busy = false
        status = "已取消，未导出文件。"
    }
    private func clear() {
        cancel()
        timer?.invalidate()
        timer = nil
        live = { false }
        rows = []
        selected = 0
    }
    func windowWillClose(_ notification:Notification) {
        clear()
        panel?.contentView = nil
        panel = nil
    }
    func save() {
        guard !busy,!rows.isEmpty,live() else { return }
        let limit = Int(kilobytes.trimmingCharacters(in:.whitespaces)) ?? 0
        guard kind != .jpeg || (1...1_000_000).contains(limit) else { status = "请填写 1 至 1,000,000 kB 的整数。"; return }
        let file:URL
        let owner = panel
        owner?.level = .normal
        defer { owner?.level = .floating }
        if kind == .jpeg {
            let dialog = NSOpenPanel()
            dialog.canChooseDirectories = true
            dialog.canChooseFiles = false
            dialog.canCreateDirectories = true
            dialog.message = "按顺序导出 JPG 到所选位置的新子文件夹。"
            dialog.prompt = "选择位置"
            guard dialog.runModal() == .OK,let parent = dialog.url else { return }
            file = parent.appendingPathComponent("Glide 压缩图片 " + UUID().uuidString.prefix(6))
        } else {
            let dialog = NSSavePanel()
            dialog.allowedContentTypes = [kind == .strip ? .png : .pdf]
            dialog.nameFieldStringValue = kind == .strip ? "长图.png" : "图片合集.pdf"
            dialog.message = "请使用新文件名，原文件不会被替换。"
            guard dialog.runModal() == .OK,let target = dialog.url else { return }
            file = target
        }
        guard owner === panel,live(),!rows.isEmpty else { return }
        let job = BatchCancellation(), images = rows, format = kind
        token = job; busy = true; status = "正在处理…"
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = Result {
                try ClipBatchExport(rows:images,kind:format,destination:file,limit:limit,token:job) { n in
                    DispatchQueue.main.async { [weak self] in
                        if self?.token === job { self?.status = "正在处理 \(n) / \(images.count)" }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self,self.token === job else { return }
                self.busy = false; self.token = nil
                do {
                    let url = try result.get().publish(live:self.live)
                    self.status = "已导出 " + url.lastPathComponent
                    self.bench?.noteResult(url)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } catch { self.status = error.localizedDescription }
            }
        }
    }
}

private struct ClipBatchPanel:View {
    @ObservedObject var model:ClipImageBatch
    var body:some View {
        VStack(spacing:12) {
            HStack {
                Picker("格式",selection:$model.kind) {
                    ForEach(ClipBatchKind.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                if model.kind == .jpeg {
                    Text("每张 ≤")
                    TextField("500",text:$model.kilobytes).frame(width:68)
                    Text("kB")
                } else { Text("\(model.rows.count) 张").foregroundStyle(.secondary) }
            }.disabled(model.busy)
            Divider()
            HStack(spacing:12) {
                VStack {
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(spacing:2) {
                                ForEach(Array(model.rows.enumerated()),id:\.element.id) { index,row in
                                    Button { model.selected = index } label: {
                                        HStack(spacing:7) {
                                            Text(String(index+1)).monospacedDigit().font(.caption)
                                            Image(decorative:row.thumb,scale:1).resizable().scaledToFit().frame(width:46,height:36)
                                            VStack(alignment:.leading,spacing:3) {
                                                Text(row.label).font(.system(size:12)).lineLimit(1).truncationMode(.middle)
                                                Text("\(row.width) × \(row.height)").font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer(minLength:0)
                                        }.padding(6).background(.primary.opacity(index == model.selected ? 0.08 : 0),in:RoundedRectangle(cornerRadius:5))
                                    }.buttonStyle(GlideRowStyle()).help(row.label).id(row.id)
                                }
                            }
                        }
                        .onChange(of:model.selected) { _, index in
                            if model.rows.indices.contains(index) { reader.scrollTo(model.rows[index].id) }
                        }
                    }
                    HStack {
                        Button("上移") { model.move(-1) }.keyboardShortcut(.upArrow,modifiers:[.command]).disabled(model.selected == 0)
                        Button("下移") { model.move(1) }.keyboardShortcut(.downArrow,modifiers:[.command]).disabled(model.selected+1 >= model.rows.count)
                        Spacer()
                    }.disabled(model.busy)
                }.frame(width:220)
                Divider()
                preview.frame(maxWidth:.infinity,maxHeight:.infinity).background(GlideStyle.sidebar,in:RoundedRectangle(cornerRadius:5))
            }
            Divider()
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                Text(model.status.isEmpty ? (model.kind == .jpeg ? "JPEG 白底，必要时等比缩小。" : "上移或下移调整导出顺序。") : model.status)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2).help(model.status)
                Spacer()
                if model.busy { Button("取消") { model.cancel() } }
                else { Button("导出…") { model.save() }.buttonStyle(GlidePrimaryStyle()).disabled(model.rows.isEmpty).keyboardShortcut(.defaultAction) }
            }
        }
    }
    @ViewBuilder private var preview:some View {
        if model.kind == .strip,!model.rows.isEmpty {
            let width = CGFloat(model.rows.map(\.width).max()!)
            GeometryReader { space in
                ScrollView {
                    VStack(spacing:0) {
                        ForEach(model.rows) { row in
                            Image(decorative:row.thumb,scale:1).resizable()
                                .frame(width:space.size.width*CGFloat(row.width)/width,height:space.size.width*CGFloat(row.height)/width)
                        }
                    }.frame(width:space.size.width)
                }
            }
        } else if model.rows.indices.contains(model.selected) {
            Image(decorative:model.rows[model.selected].thumb,scale:1).resizable().scaledToFit().padding(8)
        } else { Image(systemName:"photo.on.rectangle").foregroundStyle(.secondary) }
    }
}
