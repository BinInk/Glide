import SwiftUI
import AppKit
import ImageIO
import CryptoKit
import Darwin
import UniformTypeIdentifiers

enum RoutineKind: String, Codable, CaseIterable { case text = "文本", image = "图片", files = "文件" }

/// The only operations a persisted recipe can request. No URLs, executables
/// or file destinations are part of the saved plan.
enum RoutineStep: String, Codable, CaseIterable {
    case unique = "逐行去重", clean = "去空行", sort = "按行排序", pretty = "整理 JSON", compact = "压缩 JSON"
    case encode = "Base64 编码", decode = "Base64 解码", escape = "URL 编码", unescape = "URL 解码", digest = "文本 SHA-256"
    case names = "提取文件名", paths = "提取完整路径", hashes = "文件 SHA-256", read = "合并 UTF-8 文本"
    case rotate = "顺时针旋转 90°", reduce = "最长边缩至 1600 px", jpeg = "JPEG 压至 500 kB", png = "转换为 PNG", ocr = "识别图片文字"
    var input: RoutineKind {
        switch self {
        case .names,.paths,.hashes,.read: return .files
        case .rotate,.reduce,.jpeg,.png,.ocr: return .image
        default: return .text
        }
    }
    var output: RoutineKind {
        switch self {
        case .rotate,.reduce,.jpeg,.png: return .image
        default: return .text
        }
    }
    var textOperation: TextOperation? {
        switch self {
        case .unique: return .unique
        case .clean: return .trim
        case .sort: return .sort
        case .pretty: return .json
        case .compact: return .compactJSON
        case .encode: return .encode64
        case .decode: return .decode64
        case .escape: return .encodeURL
        case .unescape: return .decodeURL
        case .digest: return .sha
        default: return nil
        }
    }
}

struct RoutineRecipe: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var input: RoutineKind = .text
    var steps: [RoutineStep] = []
    var next: RoutineKind? {
        var kind = input
        for step in steps {
            guard step.input == kind else { return nil }
            kind = step.output
        }
        return kind
    }
    var valid: Bool { (1...16).contains(steps.count) && next != nil }
    static var examples: [RoutineRecipe] {
        [.init(name:"清理重复行",steps:[.clean,.unique]),
         .init(name:"图片取词去重",input:.image,steps:[.ocr,.clean,.unique]),
         .init(name:"压缩图片",input:.image,steps:[.reduce,.jpeg]),
         .init(name:"生成文件清单",input:.files,steps:[.names,.unique,.sort])]
    }
}

enum RoutineOutput {
    case text(String)
    case image(Data, jpeg: Bool)
    var data: Data {
        switch self { case .text(let text): return Data(text.utf8); case .image(let data,_): return data }
    }
    var type: UTType {
        switch self { case .text: return .plainText; case .image(_,let jpeg): return jpeg ? .jpeg : .png }
    }
    func copy(to board:NSPasteboard) -> Bool {
        board.clearContents()
        switch self {
        case .text(let text): return board.setString(text,forType:.string)
        case .image(let data,let jpeg): return board.setData(data,forType:jpeg ? .init("public.jpeg") : .png)
        }
    }
    func save(_ url: URL) throws {
        guard url.isFileURL else { throw DocumentToolError.message("请选择本机保存位置。") }
        try data.write(to:url,options:.withoutOverwriting)
    }
}

enum RoutineEngine {
    private static let textLimit = 1024 * 1024
    private static func bytes(_ entry:ShelfEntry,limit:Int,token:BatchCancellation,consume:(Data)throws -> Void) throws {
        let fd = open(entry.url.path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC)
        guard fd >= 0 else { throw DocumentToolError.message("无法读取所选文件。") }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? handle.close() }
        var initial = stat()
        var selected = stat()
        guard fstat(fd,&initial) == 0, initial.st_mode & S_IFMT == S_IFREG,
              lstat(entry.url.path,&selected) == 0, selected.st_dev == initial.st_dev, selected.st_ino == initial.st_ino,
              initial.st_size >= 0, initial.st_size <= limit,
              entry.stillAtPath, !entry.cloudPlaceholder else {
            throw DocumentToolError.message("所选文件已变化、未下载或超出步骤限制。")
        }
        var total = 0
        while let part = try handle.read(upToCount:64*1024), !part.isEmpty {
            try token.check()
            total += part.count
            guard total <= limit else { throw DocumentToolError.message("文件超过处理上限。") }
            try consume(part)
        }
        var end = stat()
        guard fstat(fd,&end) == 0, initial.st_dev == end.st_dev, initial.st_ino == end.st_ino,
              initial.st_ctimespec.tv_sec == end.st_ctimespec.tv_sec,
              initial.st_ctimespec.tv_nsec == end.st_ctimespec.tv_nsec,
              total == initial.st_size, entry.stillAtPath else { throw DocumentToolError.message("读取期间文件已变化。") }
    }
    private static func load(_ entry:ShelfEntry,limit:Int,token:BatchCancellation) throws -> Data {
        var data = Data()
        try bytes(entry,limit:limit,token:token) { data.append($0) }
        return data
    }
    private static func fileText(_ files:[ShelfEntry],step:RoutineStep,token:BatchCancellation) throws -> String {
        var lines = [String](), remaining = textLimit
        for file in files {
            try token.check()
            guard file.stillAtPath, !file.cloudPlaceholder,
                  (try? file.url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])).map({
                      $0.isRegularFile == true && $0.isSymbolicLink != true
                  }) == true else { throw DocumentToolError.message("文件已变化或不是本机普通文件。") }
            let value: String
            switch step {
            case .names: value = file.url.lastPathComponent
            case .paths: value = file.url.path
            case .hashes:
                var hasher = SHA256()
                try bytes(file,limit:Int.max,token:token) { hasher.update(data:$0) }
                value = hasher.finalize().map { String(format:"%02x",$0) }.joined() + "  " + file.url.lastPathComponent
            case .read:
                let data = try load(file,limit:remaining,token:token)
                guard let decoded = String(data:data,encoding:.utf8), !decoded.utf8.contains(0) else {
                    throw DocumentToolError.message("仅支持 UTF-8 纯文本。")
                }
                value = decoded
            default: throw DocumentToolError.message("文件步骤无效。")
            }
            remaining -= value.utf8.count + (lines.isEmpty ? 0 : 1)
            guard remaining >= 0 else { throw DocumentToolError.message("结果超过 1 MiB。") }
            lines.append(value)
        }
        return lines.joined(separator:"\n")
    }
    private static func image(_ data:Data, step:RoutineStep,token:BatchCancellation) throws -> RoutineOutput {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil), CGImageSourceGetCount(source) == 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 40_000_000 / height else {
            throw DocumentToolError.message("请选择 4000 万像素内的单帧图片。")
        }
        if step == .ocr {
            let text = try Workbench.recognizeText(in:data)
            guard !text.isEmpty else { throw DocumentToolError.message("没有识别到文字。") }
            return .text(text)
        }
        if step == .jpeg {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            defer { try? FileManager.default.removeItem(at:temp) }
            let url = temp.appendingPathComponent("image")
            try data.write(to:url,options:.withoutOverwriting)
            let sample = try TargetJPEG.measure(url,byteLimit:500_000,maxEdge:nil,quality:0.86,cancellation:token)
            return .image(sample.data,jpeg:true)
        }
        let size = step == .reduce ? min(1600,max(width,height)) : max(width,height)
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                       kCGImageSourceThumbnailMaxPixelSize:size] as CFDictionary
        guard let pixels = CGImageSourceCreateThumbnailAtIndex(source,0,options) else { throw DocumentToolError.message("无法解码图片。") }
        let output = try ImageEdits(turns:step == .rotate ? 1 : 0).apply(to:pixels)
        let result = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(result,UTType.png.identifier as CFString,1,nil) else { throw DocumentToolError.message("无法创建 PNG。") }
        CGImageDestinationAddImage(dest,output,nil)
        guard CGImageDestinationFinalize(dest) else { throw DocumentToolError.message("无法写入 PNG。") }
        return .image(result as Data,jpeg:false)
    }

    static func run(_ recipe:RoutineRecipe,text:String,files:[ShelfEntry],token:BatchCancellation = BatchCancellation()) throws -> RoutineOutput {
        guard recipe.valid else { throw DocumentToolError.message("请检查步骤顺序与输入类型。") }
        var current: RoutineOutput?
        switch recipe.input {
        case .text:
            guard !text.isEmpty, text.utf8.count <= textLimit else { throw DocumentToolError.message("请输入 1 MiB 内的文本。") }
            current = .text(text)
        case .files:
            guard (1...128).contains(files.count) else { throw DocumentToolError.message("请选择 1 至 128 个文件。") }
        case .image:
            guard files.count == 1 else { throw DocumentToolError.message("请选择单张图片。") }
            current = .image(try load(files[0],limit:64*1024*1024,token:token),jpeg:false)
        }
        for (i,step) in recipe.steps.enumerated() {
            try token.check()
            do {
                switch current {
                case nil: current = .text(try fileText(files,step:step,token:token))
                case .image(let data,_): current = try autoreleasepool { try image(data,step:step,token:token) }
                case .text(let value):
                    guard let op = step.textOperation else { throw DocumentToolError.message("无效文本步骤。") }
                    current = .text(try op.apply(to:value))
                }
                if case .text(let value) = current, value.utf8.count > textLimit { throw DocumentToolError.message("文本超过 1 MiB。") }
            } catch { throw DocumentToolError.message("第 \(i+1) 步「\(step.rawValue)」· " + error.localizedDescription) }
        }
        try token.check()
        guard let output = current else { throw DocumentToolError.message("未生成结果。") }
        return output
    }
}
