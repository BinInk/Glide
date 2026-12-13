import AppKit
import SwiftUI
import ApplicationServices
import UniformTypeIdentifiers

struct UploadItem: Identifiable {
    let id: String
    let label: String
    let context: String
    let file: ShelfEntry?
    let shot: ScreenshotResult?
    let folder: Bool
    init(_ file: ShelfEntry, _ source:String, folder:Bool = false) {
        self.file = file; id = "file:" + file.clipIdentity; self.folder = folder
        context = source; label = file.url.lastPathComponent; shot = nil
    }
    init(_ shot: ScreenshotResult) {
        self.shot = shot; id = shot.id.uuidString; file = nil; folder = false
        label = "截图 " + shot.date.formatted(date:.omitted,time:.standard)
        context = shot.dimensions
    }
}

final class UploadDock: NSObject, ObservableObject, NSWindowDelegate {
    enum Source:String, CaseIterable { case recent = "最近", downloads = "下载", shelf = "暂存架", folders = "文件夹" }
    @Published var source: Source = .recent
    @Published var query = ""
    @Published var message = ""
    @Published private(set) var pinned = [ShelfEntry]()
    @Published private(set) var downloads = [ShelfEntry]()
    @Published private(set) var finder = [ShelfEntry]()
    @Published private(set) var scanning = false
    private weak var bench: Workbench?
    private let prefs:UserDefaults
    private var panel:NSPanel?
    private var generation = UUID()
    private var notes:URL?
    func stagedNote(_ text:String) throws -> URL {
        if notes == nil {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Glide-Note-"+UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            notes = dir
        }
        guard let notes else { throw CocoaError(.fileWriteUnknown) }
        let sub = notes.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:sub,withIntermediateDirectories:false)
        let item = sub.appendingPathComponent("剪贴板笔记.md")
        try Data(text.utf8).write(to:item,options:.withoutOverwriting)
        return item
    }
    private var temporary: URL?
    private var recentFolders: [ShelfEntry] = []
    init(preferences:UserDefaults) {
        prefs = preferences
        super.init()
        if let data = prefs.data(forKey:"Glide.UploadFolders") { pinned = (try? JSONDecoder().decode([ShelfEntry].self,from:data)) ?? [] }
    }
    func present(_ model: Workbench) {
        if let panel, panel.isVisible { panel.close(); return }
        bench = model; source = .recent; message = ""; query = ""
        let p = panel ?? NSPanel(contentRect:.init(x:0,y:0,width:355,height:440),styleMask:[.titled,.closable,.resizable,.nonactivatingPanel,.utilityWindow],backing:.buffered,defer:false)
        p.isReleasedWhenClosed = false; p.delegate = self; p.title = "上传助手"
        p.isFloatingPanel = true; p.level = .floating; p.hidesOnDeactivate = false
        p.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView:UploadDockView(dock:self,bench:model,shots:model.shots,shelf:model.shelf).tint(GlideStyle.accent))
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            let size = p.frame.size, origin = NSEvent.mouseLocation
            let x = origin.x+size.width+16 < area.maxX ? origin.x+12 : origin.x-size.width-12
            p.setFrameOrigin(.init(x:max(area.minX,min(area.maxX-size.width,x)),y:max(area.minY,min(area.maxY-size.height,origin.y-size.height*0.65))))
        }
        panel = p; p.orderFrontRegardless()
    }
    func close(){ panel?.close() }
    func windowWillClose(_ notification:Notification) {
        generation = UUID(); panel?.contentView = nil; query = ""; downloads = []; finder = []; scanning = false
    }
    func update() {
        generation = UUID()
        let id = generation
        message = ""
        scanning = false
        guard source == .downloads || source == .folders else { return }
        let scope = source
        scanning = true
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let found = scope == .downloads ? Self.loadDownloads(FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first) : Self.finderFolders()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == id else { return }
                self.scanning = false
                if scope == .downloads {
                    self.downloads = found
                    if found.isEmpty { self.message = "下载目录为空或未授权。可在「文件夹」中添加目录。" }
                } else { self.finder = found }
            }
        }
    }
    static func loadDownloads(_ directory:URL?) -> [ShelfEntry] {
        guard let directory, let files = try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.isRegularFileKey,.contentModificationDateKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles]) else { return [] }
        return files.compactMap { file -> (URL,Date)? in
            guard !["part","crdownload","download","tmp","partial"].contains(file.pathExtension.lowercased()),
                  let values = try? file.resourceValues(forKeys:[.isRegularFileKey,.contentModificationDateKey,.isSymbolicLinkKey]),
                  values.isSymbolicLink != true, values.isRegularFile == true else { return nil }
            return (file,values.contentModificationDate ?? .distantPast)
        }.sorted { $0.1 > $1.1 }.prefix(40).compactMap { ShelfEntry($0.0) }
    }
    private static func finderFolders() -> [ShelfEntry] {
        guard AXIsProcessTrusted(), let finder = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.finder").first else { return [] }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(app,0.2)
        var windows:CFTypeRef?
        guard AXUIElementCopyAttributeValue(app,kAXWindowsAttribute as CFString,&windows) == .success, let items = windows as? [AXUIElement] else { return [] }
        return items.prefix(16).compactMap { window in
            var attr:CFTypeRef?
            guard AXUIElementCopyAttributeValue(window,kAXDocumentAttribute as CFString,&attr) == .success,
                  let path = attr as? String, let url = URL(string:path), url.isFileURL,
                  (url.host ?? "").isEmpty || url.host == "localhost",
                  (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true else { return nil }
            return ShelfEntry(url)
        }
    }
    func chooseFolder() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "收藏文件夹"
        if p.runModal() == .OK, let url = p.url, let folder = ShelfEntry(url) { pin(folder) }
    }
    func pin(_ folder:ShelfEntry) {
        pinned.removeAll{ $0.url == folder.url }
        pinned.insert(folder,at:0); pinned = Array(pinned.prefix(30)); persist()
    }
    func unpin(_ folder:ShelfEntry) { pinned.removeAll { $0 == folder }; persist() }
    private func persist(){ prefs.set(try? JSONEncoder().encode(pinned),forKey:"Glide.UploadFolders") }

    func rows(_ bench:Workbench) -> [UploadItem] {
        var rows = [UploadItem]()
        switch source {
        case .recent:
            rows += bench.shots.recent.map { UploadItem($0) }
            rows += bench.otherResults.map { UploadItem($0,"最近生成") }
        case .shelf:
            for group in bench.shelf.groups { rows += group.items.compactMap(\.file).map { UploadItem($0,group.name) } }
        case .downloads: rows = downloads.map { UploadItem($0,"下载") }
        case .folders:
            rows = pinned.map { UploadItem($0,"收藏",folder:true) }
            rows += finder.map { UploadItem($0,"Finder",folder:true) }
            let parents = (bench.results + bench.shelf.entries).compactMap { ShelfEntry($0.url.deletingLastPathComponent()) }
            rows += (recentFolders + parents).map { UploadItem($0,"最近使用",folder:true) }
        }
        var seen = Set<String>()
        return rows.filter { seen.insert($0.id).inserted && (query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) || $0.context.localizedCaseInsensitiveContains(query)) }
    }
    func resolve(_ row:UploadItem,bench:Workbench) throws -> URL {
        let url:URL
        if let shot = row.shot {
            guard bench.shots.recent.contains(where:{$0.id == shot.id}) else { throw CocoaError(.fileNoSuchFile) }
            if temporary == nil {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Glide-Upload-"+UUID().uuidString,isDirectory:true)
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                temporary = dir
            }
            // Only the flattened screenshot is shared. Do not use an edited disk copy.
            let item = temporary!.appendingPathComponent("截图-"+UUID().uuidString+".png")
            try shot.png.write(to:item,options:.withoutOverwriting)
            url = item
        } else if let file = row.file, file.stillAtPath, !file.cloudPlaceholder {
            url = file.url
            let directory = row.folder ? url : url.deletingLastPathComponent()
            if let entry = ShelfEntry(directory) {
                recentFolders.removeAll { $0 == entry }
                recentFolders.insert(entry,at:0); recentFolders = Array(recentFolders.prefix(12))
            }
        } else { throw CocoaError(.fileNoSuchFile) }
        return url
    }
    func drag(_ row:UploadItem,bench:Workbench) -> NSItemProvider {
        do {
            let url = try resolve(row,bench:bench)
            let provider = NSItemProvider(object:url as NSURL)
            provider.suggestedName = url.lastPathComponent
            return provider
        } catch { message = "文件不可用，请刷新或先下载原件。"; return NSItemProvider() }
    }
    func copy(_ row:UploadItem,bench:Workbench,path:Bool) {
        do {
            let url = try resolve(row,bench:bench)
            bench.board.clearContents()
            let ok = path ? bench.board.setString(url.path,forType:.string) : bench.board.writeObjects([url as NSURL])
            message = ok ? (path ? "路径已复制，在选取窗口按 ⇧⌘G 后粘贴。" : "已复制文件，可粘贴到支持附件的应用。") : "复制失败。"
        } catch { message = "原件已移动、替换或未下载。" }
    }
    func cleanUp() { if let notes { try? FileManager.default.removeItem(at:notes); self.notes = nil }; if let temporary { try? FileManager.default.removeItem(at:temporary); self.temporary = nil } }
    deinit { cleanUp() }
}
struct UploadDockView:View {
    @ObservedObject var dock: UploadDock
    @ObservedObject var bench: Workbench
    @ObservedObject var shots: ScreenshotSession
    @ObservedObject var shelf: FileShelfModel
    var body: some View {
        let rows = dock.rows(bench)
        return VStack(spacing:12) {
            Picker("范围",selection:$dock.source) {
                ForEach(UploadDock.Source.allCases,id:\.self) { item in Text(item.rawValue).tag(item) }
            }.labelsHidden().pickerStyle(.segmented)
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("查找附件",text:$dock.query).textFieldStyle(.plain)
                if dock.source == .folders {
                    Button { dock.chooseFolder() } label:{ Image(systemName:"folder.badge.plus") }.help("收藏文件夹")
                }
                Button { dock.update() } label: { Image(systemName:"arrow.clockwise") }.help("刷新")
            }.buttonStyle(.borderless)
            Divider()
            if dock.scanning { ProgressView().controlSize(.small) }
            ScrollView {
                LazyVStack(spacing:2) {
                    if rows.isEmpty && !dock.scanning { Text("暂无可用项目").foregroundStyle(.secondary).padding(.top,34) }
                    ForEach(rows) { row in
                        HStack(spacing:7) {
                            if let thumb = row.shot?.thumbnail {
                                Image(nsImage:thumb).resizable().scaledToFit().frame(width:46,height:37)
                            } else { Image(systemName:row.folder ? "folder" : "doc").frame(width:46) }
                            VStack(alignment:.leading,spacing:3) {
                                Text(row.label).lineLimit(1).truncationMode(.middle)
                                Text(row.context).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Button { dock.copy(row,bench:bench,path:true) } label:{ Image(systemName:"link") }.help("复制路径")
                            Menu {
                                Button("复制为文件") { dock.copy(row,bench:bench,path:false) }
                                if let file = row.file {
                                    Button("在 Finder 中显示") { if file.stillAtPath { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } }
                                    if row.folder {
                                        if dock.pinned.contains(file) { Button("取消收藏") { dock.unpin(file) } }
                                        else { Button("收藏文件夹") { dock.pin(file) } }
                                    }
                                }
                            } label:{ Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden)
                        }.padding(.horizontal,3).frame(height:49).contentShape(Rectangle()).buttonStyle(.borderless)
                            .onDrag { dock.drag(row,bench:bench) }
                        Divider()
                    }
                }
            }
            Text(dock.message.isEmpty ? "拖到文件选取窗口或网页。截图副本在退出时清理。" : dock.message)
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
        }.padding(14).frame(minWidth:328,minHeight:310).background(GlideStyle.surface)
        .onChange(of:dock.source) { _,_ in dock.update() }
        .onExitCommand { dock.close() }
    }
}
