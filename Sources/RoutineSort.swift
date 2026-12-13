import Foundation
import Darwin

enum RoutineSortRule: String, Codable, CaseIterable {
    case type = "文件类型", date = "修改月份", source = "来源网站"
}

private struct RoutineNode: Hashable {
    let device: dev_t
    let inode: ino_t
    let born: Int
    let nanos: Int
    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        born = info.st_birthtimespec.tv_sec
        nanos = info.st_birthtimespec.tv_nsec
    }
}
private struct RoutineStamp: Hashable {
    let node: RoutineNode
    let bytes: off_t
    let seconds: Int
    let nanos: Int
    let mode: mode_t
    let changed: Int
    let changeNanos: Int
    init(_ info: stat) {
        node = RoutineNode(info); bytes = info.st_size; mode = info.st_mode
        seconds = info.st_mtimespec.tv_sec; nanos = info.st_mtimespec.tv_nsec
        changed = info.st_ctimespec.tv_sec; changeNanos = info.st_ctimespec.tv_nsec
    }
    func matchesAfterRename(_ other: RoutineStamp) -> Bool {
        node == other.node && bytes == other.bytes && mode == other.mode && seconds == other.seconds && nanos == other.nanos
    }
}

struct RoutineFolder: Equatable {
    let url: URL
    fileprivate let identity: RoutineNode
    static let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    init(_ url: URL) throws {
        let path = url.standardizedFileURL
        var info = stat()
        guard path.isFileURL, path.pathComponents.count > 1, lstat(path.path,&info) == 0,
              info.st_mode & S_IFMT == S_IFDIR else { throw DocumentToolError.message("请选择可访问的普通文件夹。") }
        self.url = path
        identity = RoutineNode(info)
    }
    func access<T>(_ action:(Int32) throws -> T) throws -> T {
        let fd = Darwin.open(url.path,Self.flags)
        guard fd >= 0 else { throw DocumentToolError.message("无法访问文件夹，请重新选择。") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd,&info) == 0, RoutineNode(info) == identity else {
            throw DocumentToolError.message("文件夹已被替换，请重新选择。")
        }
        return try action(fd)
    }
}

struct RoutineMove: Identifiable {
    let name: String
    let group: String
    let issue: String?
    fileprivate let stamp: RoutineStamp
    fileprivate let child: RoutineNode?
    var id: String { name }
}

struct RoutineScan {
    let root: RoutineFolder
    let rule: RoutineSortRule
    var pending: [RoutineMove]
    let skipped: Int
    var ready: [RoutineMove] { pending.filter { $0.issue == nil } }
}

struct RoutineJournal {
    let root: RoutineFolder
    var moves: [RoutineMove] = []
    var issues: [String] = []
}

/// Only files not present at activation and unchanged across two consecutive
/// observations are considered. An undo stops monitoring before files return.
struct RoutineArrivalFilter {
    private var initial: Set<RoutineNode>
    private var previous: Set<RoutineStamp> = []
    init(_ baseline: RoutineScan) { initial = Set(baseline.pending.map { $0.stamp.node }) }
    mutating func admitted(_ scan: RoutineScan, at date: Date = Date()) -> [RoutineMove] {
        let set = Set(scan.ready.map(\.stamp))
        defer { previous = set }
        return scan.ready.filter { file in
            !initial.contains(file.stamp.node) && previous.contains(file.stamp)
            && date.timeIntervalSince1970 - Double(file.stamp.seconds) >= 15
        }
    }
}

enum RoutineSort {
    private static let groups: [String:String] = {
        var result = [String:String]()
        for (name,extensions) in [
            ("图片","jpg jpeg png webp heic heif avif gif tiff tif bmp"),
            ("文档","pdf txt md csv rtf docx xlsx pptx pages numbers key"),
            ("音频","mp3 wav m4a flac aac ogg"),
            ("视频","mp4 mov m4v mkv webm avi"),
            ("压缩包","zip tar gz 7z rar bz2 xz")
        ] {
            for ext in extensions.split(separator:" ") { result[String(ext)] = name }
        }
        return result
    }()
    static func sourceGroup(_ data: Data) -> String {
        guard data.count <= 32_768,
              let records = try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String] else { return "来源未知" }
        let alphabet = CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyz0123456789.-")
        for link in records {
            guard let url = URL(string:link), ["http","https"].contains(url.scheme?.lowercased() ?? ""),
                  let host = url.host?.lowercased(), (1...180).contains(host.utf8.count),
                  host.unicodeScalars.allSatisfy(alphabet.contains), host.first != ".", host.last != "." else { continue }
            return "来源 · " + host
        }
        return "来源未知"
    }
    private static func origin(_ fd: Int32) -> String {
        let key = "com.apple.metadata:kMDItemWhereFroms"
        let count = fgetxattr(fd,key,nil,0,0,0)
        guard (1...32_768).contains(count) else { return "来源未知" }
        var data = Data(count:count)
        guard data.withUnsafeMutableBytes({ fgetxattr(fd,key,$0.baseAddress,count,0,0) }) == count else { return "来源未知" }
        return sourceGroup(data)
    }
    private static func allowed(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_mode & 0o111 == 0 &&
        info.st_nlink == 1 && info.st_size > 0 && info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE) == 0
    }
    private static func child(_ root: Int32, name: String) throws -> RoutineNode? {
        var info = stat()
        if fstatat(root,name,&info,AT_SYMLINK_NOFOLLOW) != 0 {
            guard errno == ENOENT else { throw DocumentToolError.message("无法核对目标目录。") }
            return nil
        }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw DocumentToolError.message("目标不是普通目录。") }
        return RoutineNode(info)
    }
    private static func trusted(_ fd:Int32) -> Bool {
        // Do not silently move quarantined items or anything whose trust flag cannot be read.
        fgetxattr(fd,"com.apple.quarantine",nil,0,0,0) == -1 && errno == ENOATTR
    }
    static func scan(_ root: RoutineFolder, rule: RoutineSortRule, automatic: Bool = false) throws -> RoutineScan {
        try root.access { fd in
            var pending = [RoutineMove](), skipped = 0
            let dates = DateFormatter()
            dates.locale = Locale(identifier:"en_US_POSIX"); dates.dateFormat = "yyyy-MM"
            let items = try FileManager.default.contentsOfDirectory(at:root.url,includingPropertiesForKeys:[.isRegularFileKey,.isAliasFileKey,.isUbiquitousItemKey,.ubiquitousItemDownloadingStatusKey],options:.skipsHiddenFiles)
            for url in items {
                let name = url.lastPathComponent
                var info = stat()
                guard fstatat(fd,name,&info,AT_SYMLINK_NOFOLLOW) == 0 else { skipped += 1; continue }
                if info.st_mode & S_IFMT == S_IFDIR { continue }
                guard allowed(info), let type = groups[url.pathExtension.lowercased()],
                      !name.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
                      let values = try? url.resourceValues(forKeys:[.isAliasFileKey,.isUbiquitousItemKey,.ubiquitousItemDownloadingStatusKey]),
                      values.isAliasFile != true, values.isUbiquitousItem != true || values.ubiquitousItemDownloadingStatus == .current else { skipped += 1; continue }
                let file = openat(fd,name,O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
                guard file >= 0 else { skipped += 1; continue }
                defer { close(file) }
                var opened = stat()
                guard fstat(file,&opened) == 0, RoutineStamp(opened) == RoutineStamp(info) else { skipped += 1; continue }
                let group: String
                switch rule {
                case .type: group = type
                case .date: group = dates.string(from:Date(timeIntervalSince1970:TimeInterval(info.st_mtimespec.tv_sec)))
                case .source: group = origin(file)
                }
                var target: RoutineNode?
                var errorText: String?
                if automatic && !trusted(file) { errorText = "隔离标记或状态不明" }
                do {
                    target = try child(fd,name:group)
                    if target != nil {
                        let folder = openat(fd,group,RoutineFolder.flags)
                        guard folder >= 0 else { throw DocumentToolError.message("无法读取分类目录") }
                        defer { close(folder) }
                        var test = stat()
                        if fstatat(folder,name,&test,AT_SYMLINK_NOFOLLOW) == 0 || errno != ENOENT {
                            errorText = "同名文件或无法写入"
                        }
                    }
                } catch { errorText = error.localizedDescription }
                pending.append(RoutineMove(name:name,group:group,issue:errorText,stamp:RoutineStamp(opened),child:target))
            }
            guard (try? RoutineFolder(root.url)) == root else { throw DocumentToolError.message("扫描期间目录已变化。") }
            return RoutineScan(root:root,rule:rule,pending:pending.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },skipped:skipped)
        }
    }

    static func change(_ root: RoutineFolder, files: [RoutineMove], undo: Bool = false, automatic: Bool = false,
                       cancellation: BatchCancellation? = nil) throws -> RoutineJournal {
        try root.access { fd in
            var journal = RoutineJournal(root:root)
            var created = [String:RoutineNode]()
            for plan in files {
                do {
                    try cancellation?.check()
                    guard plan.issue == nil, ![plan.name,plan.group].contains(where:{ $0.isEmpty || $0 == "." || $0 == ".." || $0.contains("/") }),
                          (try? RoutineFolder(root.url)) == root else { throw DocumentToolError.message("项目状态不安全，跳过。") }
                    var expected = plan.child ?? created[plan.group]
                    if expected == nil && !undo {
                        guard mkdirat(fd,plan.group,0o700) == 0, let child = try child(fd,name:plan.group) else {
                            throw DocumentToolError.message("分类目录发生变化，请重新预览。")
                        }
                        expected = child; created[plan.group] = child
                    }
                    let folder = openat(fd,plan.group,RoutineFolder.flags)
                    guard folder >= 0 else { throw DocumentToolError.message("无法打开分类目录。") }
                    defer { close(folder) }
                    var info = stat()
                    guard fstat(folder,&info) == 0, RoutineNode(info) == expected,
                          try child(fd,name:plan.group) == expected else { throw DocumentToolError.message("分类目录已替换。") }
                    let source = undo ? folder : fd, destination = undo ? fd : folder
                    let openFile = openat(source,plan.name,O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
                    guard openFile >= 0 else { throw DocumentToolError.message("文件已移动或无法读取。") }
                    defer { close(openFile) }
                    guard fstat(openFile,&info) == 0, allowed(info), RoutineStamp(info) == plan.stamp,
                          !automatic || trusted(openFile),
                          fstatat(source,plan.name,&info,AT_SYMLINK_NOFOLLOW) == 0, RoutineStamp(info) == plan.stamp else {
                        throw DocumentToolError.message("文件已被更改，保留原位置。")
                    }
                    guard renameatx_np(source,plan.name,destination,plan.name,UInt32(RENAME_EXCL)) == 0 else {
                        throw DocumentToolError.message(errno == EEXIST ? "同名文件已存在，未覆盖。" : "移动失败，保留原位置。")
                    }
                    guard fstatat(destination,plan.name,&info,AT_SYMLINK_NOFOLLOW) == 0,
                          plan.stamp.matchesAfterRename(RoutineStamp(info)),
                          (try? child(fd,name:plan.group)) == expected else {
                        let restored = renameatx_np(destination,plan.name,source,plan.name,UInt32(RENAME_EXCL)) == 0
                        throw DocumentToolError.message(restored ? "移动中发现变化，已退回。" : "移动后发现变化，请检查原目录及分类目录。")
                    }
                    journal.moves.append(RoutineMove(name:plan.name,group:plan.group,issue:nil,stamp:RoutineStamp(info),child:expected))
                } catch {
                    journal.issues.append(plan.name + " · " + error.localizedDescription)
                    if let cancellation, (try? cancellation.check()) == nil { break }
                }
            }
            return journal
        }
    }
}
