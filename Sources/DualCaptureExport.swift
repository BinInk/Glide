import AppKit
import SwiftUI

/// Persist only the explicitly chosen directory. A replacement at the same path
/// (including a symlink) must not silently receive a later screenshot.
struct CaptureSaveFolder: Codable, Equatable {
    let url: URL
    private let device: dev_t
    private let inode: ino_t
    private let created: Int
    private let createdNanos: Int

    init(_ chosen: URL) throws {
        guard chosen.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        url = chosen.resolvingSymlinksInPath()
        var info = stat()
        guard lstat(url.path,&info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileNoSuchFile)
        }
        device = info.st_dev
        inode = info.st_ino
        created = info.st_birthtimespec.tv_sec
        createdNanos = info.st_birthtimespec.tv_nsec
    }

    func withDirectory<T>(_ work: (Int32) throws -> T) throws -> T {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno)) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd,&info) == 0, device == info.st_dev, inode == info.st_ino,
              created == info.st_birthtimespec.tv_sec, createdNanos == info.st_birthtimespec.tv_nsec else {
            throw DocumentToolError.message("所选文件夹已变化。")
        }
        return try work(fd)
    }

    static func choose(current: URL?, exporting: Bool) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = current
        panel.prompt = exporting ? "复制并保存" : "使用此文件夹"
        panel.message = "记住「复制并保存」的 PNG 存储位置。单独复制时不会写入此文件夹。"
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}

/// Rendering and staging happen off the main thread. Only publish after the
/// existing canvas revision and cancellation checks have passed.
struct DualCaptureExport {
    private struct PreviousFile {
        let url: URL
        let stamp: stat

        init?(url: URL, directory: Int32, matching png: Data) {
            let fd = openat(directory,url.lastPathComponent,O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == png.count,
                  (try? FileHandle(fileDescriptor:fd,closeOnDealloc:false).read(upToCount:png.count+1)) == png else { return nil }
            self.url = url
            stamp = info
        }

        func validate(in directory: Int32) throws -> URL {
            var latest = stat()
            guard fstatat(directory,url.lastPathComponent,&latest,AT_SYMLINK_NOFOLLOW) == 0,
                  latest.st_mode & S_IFMT == S_IFREG, latest.st_dev == stamp.st_dev,
                  latest.st_ino == stamp.st_ino, latest.st_size == stamp.st_size,
                  latest.st_mtimespec.tv_sec == stamp.st_mtimespec.tv_sec,
                  latest.st_mtimespec.tv_nsec == stamp.st_mtimespec.tv_nsec,
                  latest.st_ctimespec.tv_sec == stamp.st_ctimespec.tv_sec,
                  latest.st_ctimespec.tv_nsec == stamp.st_ctimespec.tv_nsec else {
                throw DocumentToolError.message("原文件已变化。")
            }
            return url
        }
    }

    private enum File {
        case reuse(PreviousFile)
        case staged(PreparedAnnotationFile)
    }
    let png: Data
    private let destination: CaptureSaveFolder
    private let file: Result<File,Error>

    init(png: Data, in folder: CaptureSaveFolder, previous: URL?, progress: Progress) {
        self.png = png
        destination = folder
        file = Result {
            try folder.withDirectory { fd in
                if let previous, previous.deletingLastPathComponent().path == folder.url.path,
                   let existing = PreviousFile(url:previous,directory:fd,matching:png) {
                    return .reuse(existing)
                }
                let hint = folder.url.appendingPathComponent("Glide.png")
                return .staged(try PreparedAnnotationFile(png:png,near:hint,progress:progress))
            }
        }
    }

    func publish(now: Date = Date()) throws -> URL {
        let ready = try file.get()
        return try destination.withDirectory { fd in
            switch ready {
            case .reuse(let existing): return try existing.validate(in:fd)
            case .staged(let prepared):
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier:"en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
                let timestamp = formatter.string(from:now)
                for attempt in 1...100 {
                    let suffix = attempt == 1 ? "" : " (\(attempt))"
                    let name = "Glide \(timestamp)\(suffix).png"
                    if renameatx_np(AT_FDCWD,prepared.file.path,fd,name,UInt32(RENAME_EXCL)) == 0 {
                        return destination.url.appendingPathComponent(name)
                    }
                    let code = errno
                    guard code == EEXIST else { throw NSError(domain:NSPOSIXErrorDomain,code:Int(code)) }
                }
                throw CocoaError(.fileWriteFileExists)
            }
        }
    }
}

struct DualSaveControl: View {
    @ObservedObject var model: AnnotationModel
    let board: NSPasteboard
    let onCopy: () -> Void

    var body: some View {
        HStack(spacing:0) {
            Button {
                model.copyAndSave(to:board,onCopy:onCopy)
            } label: {
                Text(model.dualFolder == nil ? "复制并保存…" : "复制并保存")
                    .padding(.horizontal,6).frame(height:25).contentShape(Rectangle())
            }
            .buttonStyle(.plain).keyboardShortcut("s",modifiers:[.command,.shift])
            .help("复制并保存扁平 PNG（⇧⌘S）\n" + (model.dualFolder?.url.path ?? "首次使用请选择文件夹"))
            if let folder = model.dualFolder {
                Divider().frame(height:13)
                Menu {
                    Button("打开「\(folder.url.lastPathComponent)」") { model.revealDualFolder() }
                    Button("更改存储位置…") { model.chooseDualFolder() }
                    Button("忘记存储位置") { model.setDualFolder(nil) }
                } label: { Image(systemName:"chevron.down").font(.system(size:9,weight:.medium)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width:22)
                .accessibilityLabel("管理截图存储位置").help(folder.url.path)
            }
        }
        .font(.system(size:12)).fixedSize()
        .background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:5))
        .disabled(model.isExporting || model.scanningPrivacy)
    }
}
