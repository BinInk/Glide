import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Owns all inputs needed for rendering after AppKit has committed any active text composition.
struct AnnotationFrame {
    let revision: UUID
    let image: CGImage
    let original: Data?
    let scene: AnnotationModel.Scene
    let outputSize: CGSize
    let transform: CGAffineTransform

    func renderedImage() throws -> CGImage {
        let fullSize = CGSize(width:image.width,height:image.height)
        guard outputSize.width >= 1, outputSize.height >= 1,
              let context = CGContext(data:nil,width:Int(outputSize.width),height:Int(outputSize.height),bitsPerComponent:8,
                                      bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                      bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        context.concatenate(transform)
        context.draw(image,in:CGRect(origin:.zero,size:fullSize))
        scene.marks.forEach { $0.draw(in:context,imageSize:fullSize,source:image) }
        guard let flat = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return flat
    }
    func png() throws -> Data {
        let flat = try renderedImage()
        let buffer = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(buffer,UTType.png.identifier as CFString,1,nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(writer,flat,nil)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        return buffer as Data
    }

    func writeProject(preview: Data, to destination: URL) throws {
        guard let original else { throw CocoaError(.fileWriteUnknown) }
        let metadata = try PropertyListEncoder().encode(scene)
        let bundle = FileWrapper(directoryWithFileWrappers:[
            "original.image":FileWrapper(regularFileWithContents:original),
            "preview.png":FileWrapper(regularFileWithContents:preview),
            "scene-v1.plist":FileWrapper(regularFileWithContents:metadata)])
        try bundle.write(to:destination,options:.atomic,originalContentsURL:nil)
    }
}

struct AnnotationDestination {
    private struct Stamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let bytes: off_t
        let seconds: Int
        let nanoseconds: Int
        let mode: mode_t
    }
    let url: URL
    private let initial: Stamp?
    private var projectMembers: [String:Stamp]?
    init(_ url: URL, project: Bool) throws {
        self.url = url
        initial = try Self.stamp(url)
        if let initial {
            let type = initial.mode & S_IFMT
            if project {
                let entries = try FileManager.default.contentsOfDirectory(atPath:url.path)
                guard type == S_IFDIR, Set(entries) == ["original.image","preview.png","scene-v1.plist"] else {
                    throw DocumentToolError.message("请为工程选择新目录，或替换已有的截图工程。")
                }
                var stamps = [String:Stamp]()
                for name in entries {
                    guard let member = try Self.stamp(url.appendingPathComponent(name)), member.mode & S_IFMT == S_IFREG else {
                        throw DocumentToolError.message("现有工程包含非常规文件，请选择新位置。")
                    }
                    stamps[name] = member
                }
                projectMembers = stamps
            } else if type != S_IFREG { throw DocumentToolError.message("请选择常规 PNG 文件。") }
        }
    }
    private static func stamp(_ url: URL) throws -> Stamp? {
        var s = stat()
        if lstat(url.path,&s) != 0 {
            if errno == ENOENT { return nil }
            throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno))
        }
        return Stamp(device:s.st_dev,inode:s.st_ino,bytes:s.st_size,seconds:s.st_mtimespec.tv_sec,
                     nanoseconds:s.st_mtimespec.tv_nsec,mode:s.st_mode)
    }

    /// A single same-volume namespace operation publishes a fully encoded file or project.
    func publish(_ prepared: PreparedAnnotationFile) throws {
        guard try Self.stamp(url) == initial else { throw DocumentToolError.message("目标文件发生变化，请重新选择保存位置。") }
        for (name,stamp) in projectMembers ?? [:] {
            guard try Self.stamp(url.appendingPathComponent(name)) == stamp else {
                throw DocumentToolError.message("工程文件已改变，请另存新工程。")
            }
        }
        let flags = UInt32(initial == nil ? RENAME_EXCL : RENAME_SWAP)
        guard renamex_np(prepared.file.path,url.path,flags) == 0 else { throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno)) }
    }
}

final class PreparedAnnotationFile {
    private let folder: URL
    let file: URL
    let png: Data
    convenience init(frame: AnnotationFrame, destination: AnnotationDestination, project: Bool, progress: Progress) throws {
        let rendered = try frame.png()
        try self.init(png:rendered,destination:destination,progress:progress,project:project ? frame : nil)
    }
    convenience init(png: Data, destination: AnnotationDestination, progress: Progress, project: AnnotationFrame? = nil) throws {
        try self.init(png:png, near:destination.url, progress:progress, project:project)
    }
    init(png: Data, near url: URL, progress: Progress, project: AnnotationFrame? = nil) throws {
        self.png = png
        guard !progress.isCancelled else { throw CocoaError(.userCancelled) }
        folder = try FileManager.default.url(for:.itemReplacementDirectory,in:.userDomainMask,
                                            appropriateFor:url,create:true)
        file = folder.appendingPathComponent(UUID().uuidString)
        do {
            if let project { try project.writeProject(preview:png,to:file) }
            else { try png.write(to:file,options:.withoutOverwriting) }
        } catch {
            try? FileManager.default.removeItem(at:folder)
            throw error
        }
    }
    deinit {
        let cleanup = folder
        DispatchQueue.global(qos:.utility).async { try? FileManager.default.removeItem(at:cleanup) }
    }
}

/// Pasteboard consumers can request the same representation more than once during a drag.
final class AnnotationDragData {
    private let lock = NSLock()
    private var waiting: [(Data?,Error?) -> Void] = []
    private var cached: Result<Data,Error>?
    private let start: (@escaping (Result<Data,Error>) -> Void) -> Void
    init(start: @escaping (@escaping (Result<Data,Error>) -> Void) -> Void) { self.start = start }

    func load(_ reply: @escaping (Data?,Error?) -> Void) -> Progress? {
        lock.lock()
        if let cached { lock.unlock(); Self.deliver(cached,to:reply); return nil }
        let first = waiting.isEmpty
        waiting.append(reply)
        lock.unlock()
        if first {
            DispatchQueue.main.async {
                self.start { result in
                    self.lock.lock()
                    self.cached = result
                    let consumers = self.waiting
                    self.waiting.removeAll()
                    self.lock.unlock()
                    consumers.forEach { Self.deliver(result,to:$0) }
                }
            }
        }
        return nil
    }
    private static func deliver(_ result: Result<Data,Error>, to callback: (Data?,Error?) -> Void) {
        switch result {
        case .success(let data): callback(data,nil)
        case .failure(let error): callback(nil,error)
        }
    }
}
