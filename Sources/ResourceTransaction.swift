import Foundation
import Darwin

struct ResourceFileState: Equatable {
    let device: dev_t
    let inode: ino_t
    let mode: mode_t
    let seconds: Int
    let nanoseconds: Int
    let data: Data
    func sameContents(as other: Self) -> Bool {
        device == other.device && inode == other.inode && mode == other.mode && data == other.data
    }
}
struct ResourceTarget {
    let url: URL
    private let root: URL
    private let components: [String]
    private let parents: [Int: (dev_t, ino_t)]
    private var filename: String { components.last! }

    init(root: URL, path: String) throws {
        let fixed = root.standardizedFileURL.resolvingSymlinksInPath()
        url = try ClientResources.target(root: fixed, relative: path)
        self.root = fixed
        components = path.components(separatedBy: "/")
        var chain: [Int: (dev_t, ino_t)] = [:]
        var directory = fixed
        for i in 0..<components.count {
            var info = stat()
            if lstat(directory.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFDIR else { throw ResourceReviewError("资源目录发生变化。") }
                chain[i] = (info.st_dev, info.st_ino)
            } else if errno != ENOENT { throw ResourceReviewError("无法核对资源目录。") }
            if i < components.count - 1 { directory.appendPathComponent(components[i]) }
        }
        guard chain[0] != nil else { throw ResourceReviewError("已选择的项目目录不可访问。") }
        parents = chain
    }
    // All target operations use an open directory descriptor. A symlink substitution on the
    // final path, or any intermediate component, cannot redirect writes out of the project.
    private func openParent(create: Bool) throws -> Int32? {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var fd = Darwin.open(root.path, flags)
        guard fd >= 0 else { throw ResourceReviewError("项目目录已移动、替换或无法访问。") }
        do {
            for depth in 0..<components.count {
                var info = stat()
                guard fstat(fd, &info) == 0 else { throw ResourceReviewError("无法核对目录。") }
                if let expected = parents[depth], expected.0 != info.st_dev || expected.1 != info.st_ino {
                    throw ResourceReviewError("项目目录在预览后已被替换，请重新预览。")
                }
                if depth == components.count - 1 { return fd }
                let component = components[depth]
                var next = openat(fd, component, flags)
                if next < 0, errno == ENOENT {
                    if !create { close(fd); return nil }
                    guard mkdirat(fd, component, 0o700) == 0 || errno == EEXIST else { throw ResourceReviewError("无法创建项目资源目录。") }
                    next = openat(fd, component, flags)
                }
                guard next >= 0 else { throw ResourceReviewError("目录含符号链接、已移动或无写入权限。") }
                close(fd)
                fd = next
            }
            throw ResourceReviewError("目标路径无效。")
        } catch { close(fd); throw error }
    }
    private func read(_ directory: Int32, name: String) throws -> ResourceFileState? {
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw ResourceReviewError("目标已变化，含符号链接或无法读取。")
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= 0, info.st_size <= 1024 * 1024 else { throw ResourceReviewError("此入口支持不超过 1 MB 的普通文件。") }
        var bytes = Data(count: Int(info.st_size))
        try bytes.withUnsafeMutableBytes { buffer in
            var cursor = 0
            while cursor < buffer.count {
                let n = pread(fd, buffer.baseAddress!.advanced(by: cursor), buffer.count - cursor, off_t(cursor))
                guard n > 0 else { throw ResourceReviewError("读取时文件发生变化。") }
                cursor += n
            }
        }
        var end = stat()
        guard fstat(fd, &end) == 0, info.st_ctimespec.tv_sec == end.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec == end.st_ctimespec.tv_nsec,
              info.st_size == end.st_size else { throw ResourceReviewError("读取时文件发生变化。") }
        return ResourceFileState(device: info.st_dev, inode: info.st_ino, mode: info.st_mode & 0o777,
                                 seconds: info.st_ctimespec.tv_sec, nanoseconds: info.st_ctimespec.tv_nsec, data: bytes)
    }
    func read() throws -> ResourceFileState? {
        guard let fd = try openParent(create: false) else { return nil }
        defer { close(fd) }
        return try read(fd, name: filename)
    }
    func commit(expected: ResourceFileState?, replacement: Data?) throws -> ResourceFileState? {
        var coordinated: NSError?
        var observed: ResourceFileState?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinated) { _ in
            do { observed = try apply(expected: expected, replacement: replacement) }
            catch { failure = error }
        }
        if let failure { throw failure }
        if let coordinated { throw coordinated }
        return observed
    }
    private func apply(expected: ResourceFileState?, replacement: Data?) throws -> ResourceFileState? {
        guard let parent = try openParent(create: replacement != nil && expected == nil) else { throw ResourceReviewError("目标所在目录已移除。") }
        defer { close(parent) }
        let observed = try read(parent, name: filename)
        guard observed == expected else { throw ResourceReviewError("文件在预览后已有改动，请重新核对。") }
        let tmp = ".mackit-recovery-" + UUID().uuidString
        let path = url.deletingLastPathComponent().appendingPathComponent(tmp).path
        if replacement == nil {
            guard let expected, renameatx_np(parent, filename, parent, tmp, UInt32(RENAME_EXCL)) == 0 else { throw ResourceReviewError("撤销失败，目标已变化。") }
            if let displaced = try? read(parent, name: tmp), displaced.sameContents(as: expected), unlinkat(parent, tmp, 0) == 0 { return nil }
            if renameatx_np(parent, tmp, parent, filename, UInt32(RENAME_EXCL)) == 0 { throw ResourceReviewError("文件已有改动，已保留原件。") }
            throw ResourceReviewError("无法恢复到原路径，已保留文件于 " + path)
        }
        guard let replacement, replacement.count <= 1024 * 1024 else { throw ResourceReviewError("成品配置超过 1 MB。") }
        let fd = openat(parent, tmp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ResourceReviewError("无法在项目中暂存写入内容。") }
        var cleanup = true
        defer { close(fd); if cleanup { unlinkat(parent, tmp, 0) } }
        try replacement.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                guard n > 0 else { throw ResourceReviewError("写入失败，请检查磁盘空间。") }
                offset += n
            }
        }
        if let expected {
            let predecessor = openat(parent, filename, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard predecessor >= 0 else { throw ResourceReviewError("原配置已变化。") }
            defer { close(predecessor) }
            var info = stat(), current = stat()
            guard fstat(predecessor, &info) == 0, fstat(fd, &current) == 0, info.st_dev == expected.device && info.st_ino == expected.inode,
                  info.st_uid == geteuid(), info.st_gid == current.st_gid || fchown(fd, uid_t.max, info.st_gid) == 0,
                  fcopyfile(predecessor, fd, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR)) == 0,
                  fchmod(fd, expected.mode) == 0 else { throw ResourceReviewError("无法完整保留原配置的身份或文件权限。") }
        }
        guard fsync(fd) == 0 else { throw ResourceReviewError("无法同步资源文件。") }
        guard let staged = try read(parent, name: tmp), staged.data == replacement else { throw ResourceReviewError("暂存内容核对失败。") }
        guard try read(parent, name: filename) == expected else { throw ResourceReviewError("文件在提交期间已有改动，请重新预览。") }
        let flags = UInt32(expected == nil ? RENAME_EXCL : RENAME_SWAP)
        guard renameatx_np(parent, tmp, parent, filename, flags) == 0 else { throw ResourceReviewError("配置在写入期间变化或目录不可写。") }
        cleanup = false
        if let expected {
            // Inspect the actual displaced object after atomic swap, including identity and bytes.
            // Preserve both versions if another writer changed the destination during recovery.
            if let old = try? read(parent, name: tmp), old.sameContents(as: expected),
               let new = try? read(parent, name: filename), new.sameContents(as: staged) {
                guard unlinkat(parent, tmp, 0) == 0 else { throw ResourceReviewError("已提交，旧版本仍保留在 " + path) }
                return new
            }
            if let new = try? read(parent, name: filename), new.sameContents(as: staged),
               renameatx_np(parent, tmp, parent, filename, UInt32(RENAME_SWAP)) == 0 {
                if let recovered = try? read(parent, name: tmp), recovered.sameContents(as: staged) { unlinkat(parent, tmp, 0) }
                throw ResourceReviewError("发现并发改动，已恢复实际原件，请重新预览。")
            }
            throw ResourceReviewError("配置在提交期间再次变化。已保留被替换的版本于 " + path)
        }
        guard let new = try read(parent, name: filename), new.sameContents(as: staged) else { throw ResourceReviewError("写入后目标被其他操作替换。") }
        return new
    }
}
