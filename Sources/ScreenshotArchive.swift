import Foundation

final class ScreenshotArchive {
    private static let queue = DispatchQueue(label:"MacKit.screenshotHistory",qos:.utility)
    static let maxBytes = 48*1024*1024
    static let maxCount = 8
    struct Item {
        let id: UUID
        let url: URL
        let date: Date
        let bytes: Int
    }
    let folder: URL
    var failure: (String) -> Void = { _ in }
    init(folder: URL) { self.folder = folder }

    private func items() throws -> [Item] {
        guard FileManager.default.fileExists(atPath:folder.path) else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]
        let entries = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:Array(keys))
        return entries.compactMap { url -> Item? in
            guard url.pathExtension == "png", let id = UUID(uuidString:url.deletingPathExtension().lastPathComponent),
                  let v = try? url.resourceValues(forKeys:keys), v.isRegularFile == true, v.isSymbolicLink != true,
                  let bytes = v.fileSize, let date = v.contentModificationDate else { return nil }
            return Item(id:id,url:url,date:date,bytes:bytes)
        }.sorted { $0.date > $1.date }
    }

    private func prune(days: Int) throws -> [Item] {
        let cutoff = Date().addingTimeInterval(-Double(days)*86400)
        var used = 0, kept = [Item]()
        for item in try items() {
            if item.date >= cutoff && used+item.bytes <= Self.maxBytes && kept.count < Self.maxCount {
                kept.append(item); used += item.bytes
            } else { try FileManager.default.removeItem(at:item.url) }
        }
        return kept
    }

    func read(days: Int) throws -> [(Item,Data)] {
        try Self.queue.sync { try prune(days:days).map { ($0,try Data(contentsOf:$0.url)) } }
    }

    private func perform(_ block: @escaping () throws -> Void) {
        Self.queue.async {
            do { try block() }
            catch { DispatchQueue.main.async { self.failure(error.localizedDescription) } }
        }
    }
    func write(id: UUID, png: Data, days: Int) {
        guard png.count <= Self.maxBytes else { failure("单张图超过 48 MB，仅留在本次会话。"); return }
        perform {
            let fm = FileManager.default
            try fm.createDirectory(at:self.folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let target = self.folder.appendingPathComponent(id.uuidString + ".png")
            try png.write(to:target,options:.atomic)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:target.path)
            _ = try self.prune(days:days)
        }
    }
    func pruneLater(days: Int) { perform { _ = try self.prune(days:days) } }
    func remove(_ id: UUID) {
        perform {
            let item = self.folder.appendingPathComponent(id.uuidString + ".png")
            if FileManager.default.fileExists(atPath:item.path) { try FileManager.default.removeItem(at:item) }
        }
    }
    func clear() { perform { for item in try self.items() { try FileManager.default.removeItem(at:item.url) } } }
    func flush() { Self.queue.sync {} }
}
