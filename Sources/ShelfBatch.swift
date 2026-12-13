import Foundation
import Darwin

final class ShelfBatch {
    private let lock = NSLock()
    private var stopped = false
    static func failure(_ message: String) -> NSError {
        NSError(domain: "MacKit.Shelf", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    func cancel() { lock.withLock { stopped = true } }
    func check() throws {
        if lock.withLock({ stopped }) { throw Self.failure("已取消处理。") }
    }
    func zip(_ files: [ShelfEntry], to destination: URL) throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("mackit-shelf-" + UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let items = temp.appendingPathComponent("暂存文件")
        try fm.createDirectory(at: items, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for file in files {
            try check()
            let source = file.url.resolvingSymlinksInPath().standardizedFileURL.path
            guard source != "/", !(temp.resolvingSymlinksInPath().path + "/").hasPrefix(source + "/") else {
                throw Self.failure("请选取具体文件或子目录。")
            }
            guard file.stillAtPath && !file.cloudPlaceholder else { throw Self.failure(file.url.lastPathComponent + " 已移动或尚未下载。") }
            let name = file.url.lastPathComponent
            var copy = items.appendingPathComponent(name), number = 2
            while fm.fileExists(atPath: copy.path) {
                copy = items.appendingPathComponent("\(number)-" + name)
                number += 1
            }
            try fm.copyItem(at: file.url, to: copy)
            guard file.stillAtPath else { throw Self.failure("复制过程中原文件已被替换。") }
        }
        let pending = destination.deletingLastPathComponent().appendingPathComponent(".mackit-" + UUID().uuidString + ".zip")
        defer { try? fm.removeItem(at: pending) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", items.path, pending.path]
        process.standardError = FileHandle.nullDevice
        try check()
        try process.run()
        while process.isRunning {
            if lock.withLock({ stopped }) { process.terminate(); process.waitUntilExit(); try check() }
            Thread.sleep(forTimeInterval: 0.07)
        }
        guard process.terminationStatus == 0 else { throw Self.failure("ZIP 生成失败，请检查磁盘空间。") }
        try lock.withLock {
            if stopped { throw Self.failure("已取消处理。") }
            guard renamex_np(pending.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
                throw Self.failure(errno == EEXIST ? "目标文件已存在，请选用新名称。" : "无法写入目标目录。")
            }
        }
    }
}
