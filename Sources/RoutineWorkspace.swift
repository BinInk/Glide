import AppKit
import ApplicationServices
import CryptoKit
import Darwin
import UniformTypeIdentifiers

struct RoutineTarget: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case application, website, directory, document }
    let kind: Kind
    let url: URL
    let file: ShelfEntry?
    let bundleID: String?
    var id: String { kind.rawValue + url.absoluteString }
    var label: String {
        if kind == .website { return url.absoluteString }
        return kind == .application ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
    }
    var detail: String { kind == .website ? url.absoluteString : url.path }
    var icon: String {
        switch kind {
        case .application: return "macwindow"
        case .directory: return "folder"
        case .website: return "globe"
        case .document: return "doc.text"
        }
    }

    static func web(_ input: String) throws -> Self {
        let text = input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.utf8.count <= 4096, !text.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
              let parts = URLComponents(string:text), ["https","http"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              let url = parts.url else { throw DocumentToolError.message("请填入完整的 HTTP 或 HTTPS 网址，勿包含账号和密码。") }
        return Self(kind:.website,url:url,file:nil,bundleID:nil)
    }
    static let documentTypes = ["txt","md","markdown","json","csv","pdf"]
    var documentReader: URL? {
        guard kind == .document else { return nil }
        let app = url.pathExtension.lowercased() == "pdf" ? "Preview" : "TextEdit"
        return URL(fileURLWithPath:"/System/Applications/\(app).app",isDirectory:true)
    }
    private static func validateDocument(_ entry:ShelfEntry) throws {
        let ext = entry.url.pathExtension.lowercased()
        let error = DocumentToolError.message("请选择本机普通文本、Markdown、JSON、CSV 或 PDF 文档。")
        guard documentTypes.contains(ext), !entry.cloudPlaceholder,
              !entry.url.lastPathComponent.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
              let values = try? entry.url.resourceValues(forKeys:[.isRegularFileKey,.isAliasFileKey,.isSymbolicLinkKey]),
              values.isRegularFile == true, values.isAliasFile != true, values.isSymbolicLink != true else { throw error }
        let fd = open(entry.url.path,O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { throw error }
        defer { close(fd) }
        var info = stat(), found = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o111 == 0,
              lstat(entry.url.path,&found) == 0, info.st_ino == found.st_ino, info.st_dev == found.st_dev,
              entry.stillAtPath else { throw error }
        var head = [UInt8](repeating:0,count:1024)
        let count = pread(fd,&head,head.count,0)
        guard count >= 0 else { throw error }
        let bytes = head.prefix(count)
        if ext == "pdf" { guard bytes.starts(with:"%PDF-".utf8) else { throw error } }
        else {
            let opening = String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{FEFF}")))
            guard !bytes.contains(0), !opening.hasPrefix("#!") else { throw error }
        }
    }
    static func local(_ url: URL, kind: Kind) throws -> Self {
        let path = url.standardizedFileURL
        guard path.isFileURL, let item = ShelfEntry(path) else { throw DocumentToolError.message("无法读取所选项目。") }
        if kind == .document {
            try validateDocument(item)
            return Self(kind:kind,url:path,file:item,bundleID:nil)
        }
        let values = try path.resourceValues(forKeys:[.isDirectoryKey,.isPackageKey,.isSymbolicLinkKey,.isApplicationKey])
        guard values.isDirectory == true, values.isSymbolicLink != true, !item.cloudPlaceholder else {
            throw DocumentToolError.message("请选择本机目录或应用原件。")
        }
        if kind == .application, values.isApplication == true, let identifier = Bundle(url:path)?.bundleIdentifier,
           !identifier.isEmpty, identifier != Bundle.main.bundleIdentifier {
            return Self(kind:kind,url:path,file:item,bundleID:identifier)
        }
        guard kind == .directory, values.isPackage != true, values.isApplication != true else {
            throw DocumentToolError.message("仅支持普通项目目录，或 Glide 之外的应用。")
        }
        return Self(kind:kind,url:path,file:item,bundleID:nil)
    }

    var valid: Bool {
        if kind == .website { return (try? Self.web(url.absoluteString)) == self }
        guard let file, file.url == url, file.stillAtPath else { return false }
        return (try? Self.local(url,kind:kind)) == self
    }
}

struct RoutineScreen {
    let key: String
    let frame: CGRect
    static func current() -> [RoutineScreen] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.enumerated().map { i, screen in
            let visible = screen.visibleFrame
            let display = (screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value
            let key = display.flatMap { CGDisplayCreateUUIDFromDisplayID($0)?.takeRetainedValue() }
                .map { CFUUIDCreateString(nil,$0) as String } ?? "screen-\(i)"
            return RoutineScreen(key:key,frame:CGRect(x:visible.minX,y:top-visible.maxY,width:visible.width,height:visible.height))
        }
    }
}

struct RoutineWindow: Codable, Equatable {
    let app: String
    let index: Int
    let screen: String
    let normalized: CGRect
    let identity: Data?

    init?(app: String, index: Int, bounds: CGRect, screens: [RoutineScreen], identity: Data? = nil) {
        func area(_ screen: RoutineScreen) -> CGFloat {
            let overlap = bounds.intersection(screen.frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let target = screens.max(by:{ area($0) < area($1) }),
              area(target) > 0, !target.frame.isEmpty, !bounds.isEmpty else { return nil }
        self.app = app; self.index = index; self.identity = identity; screen = target.key
        let f = target.frame
        normalized = CGRect(x:(bounds.minX-f.minX)/f.width, y:(bounds.minY-f.minY)/f.height,
                            width:bounds.width/f.width,height:bounds.height/f.height)
    }

    func resolve(_ screens: [RoutineScreen]) -> CGRect? {
        guard let target = screens.first(where:{ $0.key == screen }) ?? screens.first,
              !target.frame.isEmpty, !normalized.isEmpty, !normalized.isInfinite else { return nil }
        let area = target.frame
        let width = min(area.width,max(80,round(normalized.width * area.width)))
        let height = min(area.height,max(60,round(normalized.height * area.height)))
        let x = min(max(area.minX,area.minX + round(normalized.minX * area.width)),area.maxX-width)
        let y = min(max(area.minY,area.minY + round(normalized.minY * area.height)),area.maxY-height)
        return CGRect(x:x,y:y,width:width,height:height)
    }
}

struct RoutineWorkspace: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var targets: [RoutineTarget] = []
    var windows: [RoutineWindow] = []
    var aiModel: UUID?
    var focusMinutes: Int?
    var hasActions: Bool { !targets.isEmpty || aiModel != nil || focusMinutes != nil }
    var applications: [RoutineTarget] { targets.filter { $0.kind == .application } }
    mutating func add(_ target: RoutineTarget) {
        if !targets.contains(where:{ $0.id == target.id }) { targets.append(target) }
    }
    mutating func remove(_ target: RoutineTarget) {
        targets.removeAll { $0.id == target.id }
        windows.removeAll { $0.app == target.id }
    }
    var restorable: Bool { hasActions && targets.allSatisfy(\.valid) && (focusMinutes.map { (1...360).contains($0) } ?? true) }
}

enum RoutineAX {
    struct Instance { let target: String; let pid: pid_t }
    private struct Live { let window: AXUIElement; let frame: CGRect; let identity: Data? }

    private static func read(_ element: AXUIElement,_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,attribute as CFString,&value) == .success else { return nil }
        return value
    }
    private static func windows(_ instance: Instance) -> [Live] {
        let root = AXUIElementCreateApplication(instance.pid)
        AXUIElementSetMessagingTimeout(root,0.25)
        guard let entries = read(root,kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return entries.prefix(32).compactMap { window -> Live? in
            AXUIElementSetMessagingTimeout(window,0.2)
            var origin = CGPoint.zero, size = CGSize.zero
            guard (read(window,kAXMinimizedAttribute) as? Bool) != true,
                  (read(window,"AXFullScreen") as? Bool) != true,
                  read(window,kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                  let p = read(window,kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
                  let s = read(window,kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID(),
                  AXValueGetValue(p as! AXValue,.cgPoint,&origin),
                  AXValueGetValue(s as! AXValue,.cgSize,&size) else { return nil }
            let name = read(window,kAXTitleAttribute) as? String ?? ""
            let digest = name.isEmpty ? nil : Data(SHA256.hash(data:Data(name.utf8)))
            return Live(window:window,frame:CGRect(origin:origin,size:size),identity:digest)
        }
    }
    static func snapshot(instances: [Instance], screens: [RoutineScreen]) -> [RoutineWindow] {
        guard AXIsProcessTrusted() else { return [] }
        return instances.flatMap { instance in
            windows(instance).enumerated().compactMap { index, item in
                RoutineWindow(app:instance.target,index:index,bounds:item.frame,screens:screens,identity:item.identity)
            }
        }
    }
    static func apply(_ saved: [RoutineWindow], to instances: [Instance], screens: [RoutineScreen]) -> Int {
        guard AXIsProcessTrusted() else { return 0 }
        var moved = 0
        for app in instances {
            let targets = saved.filter { $0.app == app.target }
            guard !targets.isEmpty else { continue }
            let live = windows(app)
            var free = Set(live.indices)
            for item in targets {
                let matches = free.filter { live[$0].identity == item.identity && item.identity != nil }
                let index: Int
                if matches.count == 1 { index = matches.first! }
                else if targets.count == 1 && live.count == 1 { index = 0 }
                else if free.contains(item.index), live[item.index].identity == item.identity { index = item.index }
                else { continue }
                free.remove(index)
                guard let frame = item.resolve(screens) else { continue }
                var point = frame.origin, size = frame.size
                let window = live[index].window
                guard let p = AXValueCreate(.cgPoint,&point), let s = AXValueCreate(.cgSize,&size) else { continue }
                let placed = AXUIElementSetAttributeValue(window,kAXPositionAttribute as CFString,p)
                let resized = AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,s)
                if placed == .success && resized == .success { moved += 1 }
            }
        }
        return moved
    }
}
