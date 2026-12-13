import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ImageIO

enum SmartTextKind:String {
    case link = "网页链接", json = "JSON", markdown = "Markdown", timestamp = "时间戳", path = "本机路径", text = "文本", log = "日志片段"
}

struct SmartText {
    let kind: SmartTextKind
    let suggestions: [(String,String)]
    let suffix: String
    let name: String
    let warning: String
    static let parameters = Set(["utm_source","utm_medium","utm_campaign","utm_term","utm_content","utm_id","utm_source_platform","utm_creative_format","utm_marketing_tactic","fbclid","msclkid","gclid","dclid","igshid"])
    static func clean(_ raw:String) -> (String,Bool) {
        guard let parsed = URLComponents(string:raw), ["http","https"].contains(parsed.scheme?.lowercased() ?? ""),
              parsed.host?.isEmpty == false, parsed.user == nil, parsed.password == nil else { return (raw,true) }
        let anchor = raw.firstIndex(of:"#") ?? raw.endIndex
        let front = raw[..<anchor]
        guard let start = front.firstIndex(of:"?") else { return (raw,false) }
        var keep = [String]()
        for item in front[front.index(after:start)...].split(separator:"&",omittingEmptySubsequences:false) {
            let k = String(item.prefix { $0 != "=" })
            let key = (k.removingPercentEncoding ?? k).lowercased()
            if key.hasPrefix("x-amz-") || key.hasPrefix("x-goog-") || key.contains("token") ||
                ["signature","sig","key","secret","access_key","expires","auth","api_key","code","password","key-pair-id"].contains(key) { return (raw,true) }
            if !parameters.contains(key) { keep.append(String(item)) }
        }
        return (String(front[..<start]) + (keep.isEmpty ? "" : "?" + keep.joined(separator:"&")) + String(raw[anchor...]),false)
    }
    init(_ raw:String) {
        let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let hidden = GlidePrivacy.scrub(raw)
        var options = [(String,String)](), caution = "", ext = "txt", title = "剪贴板文本"
        if hidden.count > 0 {
            options.append(("遮挡版",hidden.text))
            caution = "已遮挡 \(hidden.count) 处可疑信息。请检查遗漏后再分享。"
        }
        if value.range(of:#"(?i)^https?://[^\s]+$"#,options:.regularExpression) != nil {
            kind = .link
            let (url,locked) = Self.clean(value)
            if locked { caution = "该链接可能含授权或签名，未自动清理，请谨慎分享。" }
            else if hidden.count == 0 {
                if url != value { options.append(("去追踪参数",url)) }
                let host = URLComponents(string:url)?.host ?? "链接"
                let escaped = url.replacingOccurrences(of:"(",with:"%28").replacingOccurrences(of:")",with:"%29")
                options.append(("Markdown 链接","["+host+"]("+escaped+")"))
            }
            title = "网页链接"
        } else if (value.hasPrefix("{") || value.hasPrefix("[")), let pretty = try? TextOperation.json.apply(to:raw) {
            kind = .json; ext = hidden.count == 0 ? "json" : "txt"; title = "数据"
            if hidden.count == 0 {
                options.append(("格式化",pretty))
                if let compact = try? TextOperation.compactJSON.apply(to:raw) { options.append(("压成一行",compact)) }
            }
        } else if value.range(of:#"^-?\d{9,13}(\.\d{1,3})?$"#,options:.regularExpression) != nil, hidden.count == 0,
                  let time = try? LocalTextTime(value) {
            kind = .timestamp; title = "时间"
            if time.localAvailable { options.append(("本地时间",time.local)) }
            options.append(("UTC",time.utc)); options.append(("毫秒",String(time.milliseconds)))
        } else if (value.hasPrefix("/") || value.hasPrefix("~/")), !value.contains("\n"), value.utf8.count < 4096 {
            kind = .path; title = "路径"
        } else if value.range(of:#"(?m)^(?:#{1,6} |[-*] |\d+\. |~~~|\x60{3})"#,options:.regularExpression) != nil {
            kind = .markdown; ext = "md"
            title = value.components(separatedBy:.newlines).first(where:{$0.hasPrefix("# ") }).map { String($0.dropFirst(2)) } ?? "笔记"
        } else if hidden.count > 0 || value.range(of:#"(?i)(?:Exception:|Traceback|error:|error\s+\d+)"#,options:.regularExpression) != nil {
            kind = .log; title = "问题记录"
            let code = hidden.text.replacingOccurrences(of:"~~~",with:"~ ~ ~")
            options.append(("问题报告","## 问题描述\n\n\n## 复现步骤\n\n1. \n\n## 日志\n\n~~~text\n"+code+"\n~~~\n"))
        } else {
            kind = .text
            if value.contains("\n"), let tidy = try? TextOperation.unique.apply(to:raw), tidy != raw { options.append(("逐行去重",tidy)) }
        }
        if hidden.count > 0 { title = "分享副本" }
        options.append(("原文",raw))
        name = ContentFile.stem(title); suffix = ext; suggestions = options; warning = caution
    }
}

enum ContentFile {
    static func stem(_ raw:String) -> String {
        let forbidden = CharacterSet.controlCharacters.union(.init(charactersIn:"/\\:*?\"<>|"))
        let parts = raw.components(separatedBy:forbidden).joined(separator:"-")
        let clean = parts.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn:".")))
        var short = String(clean.prefix(76))
        while short.utf8.count > 175 { short.removeLast() }
        return short.isEmpty ? "剪贴板" : short
    }
    static func png(_ input:Data) throws -> Data {
        let image = try AnnotationModel.decode(input)
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dst,image,nil)
        guard CGImageDestinationFinalize(dst) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
    static func publish(_ data: Data, stem name:String, suffix:String, in folder:CaptureSaveFolder) throws -> URL {
        guard ["txt","json","md","png","csv","swift","js","py","html","css","xml","yaml","log"].contains(suffix),
              !data.isEmpty else { throw DocumentToolError.message("请选择有效的文件格式和内容。") }
        let title = stem(name)
        let hint = folder.url.appendingPathComponent(title+"."+suffix)
        let prepared = try PreparedAnnotationFile(png:data,near:hint,progress:Progress(totalUnitCount:1))
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:prepared.file.path)
        return try folder.withDirectory { dir in
            for index in 1...500 {
                let dest = title + (index == 1 ? "" : " (\(index))") + "." + suffix
                if renameatx_np(AT_FDCWD,prepared.file.path,dir,dest,UInt32(RENAME_EXCL)) == 0 {
                    return folder.url.appendingPathComponent(dest)
                }
                guard errno == EEXIST else { throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno)) }
            }
            throw CocoaError(.fileWriteFileExists)
        }
    }
}

final class ContentDesk: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var entry: ClipRecord?
    @Published private(set) var text: SmartText?
    @Published var choice = 0
    @Published var name = ""
    @Published var suffix = "txt"
    @Published var folder: CaptureSaveFolder?
    @Published var notice = ""
    @Published var pending = false
    private var saving = false
    @Published var ready: URL?
    private weak var bench: Workbench?
    private var token = UUID()
    private var panel: NSPanel?
    private var valid: () -> Bool = { false }
    var output: String { guard let text, text.suggestions.indices.contains(choice) else { return "" }; return text.suggestions[choice].1 }
    func present(_ entry:ClipRecord, model:Workbench, directory:URL? = nil, fileMode:Bool = false, valid:@escaping ()->Bool) {
        guard !pending else { panel?.makeKeyAndOrderFront(nil); return }
        if let directory {
            guard let target = try? CaptureSaveFolder(directory) else { model.notify("无法读取目标文件夹。"); return }
            folder = target
        } else { folder = nil }
        bench = model; self.valid = valid; self.entry = entry; ready = nil; notice = ""; choice = 0
        let id = UUID(); token = id
        text = nil; name = "剪贴板图片"; suffix = "png"
        if let raw = entry.plain, entry.kind != .image {
            pending = true
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                let analysis = SmartText(raw)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.token == id else { return }
                    self.pending = false
                    self.text = analysis; self.name = analysis.name; self.suffix = analysis.suffix
                    if fileMode && analysis.warning.isEmpty { self.choice = analysis.suggestions.count-1 }
                }
            }
        }
        let p = panel ?? NSPanel(contentRect:.init(x:0,y:0,width:594,height:440),styleMask:[.titled,.closable,.resizable,.utilityWindow],backing:.buffered,defer:false)
        p.isReleasedWhenClosed = false; p.title = fileMode ? "粘贴为文件" : "内容快选"
        p.level = .floating; p.hidesOnDeactivate = false; p.delegate = self
        p.contentView = NSHostingView(rootView:ContentDeskView(desk:self).tint(GlideStyle.accent))
        p.center(); panel = p; NSApp.activate(); p.makeKeyAndOrderFront(nil)
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool { !saving }
    func windowWillClose(_ notification:Notification) {
        token = UUID(); entry = nil; text = nil; ready = nil; name = ""; notice = ""; valid = { false }; pending = false
        panel?.contentView = nil; panel = nil; folder = nil
    }
    func close() { if !saving { panel?.close() } }
    private func live() -> Bool {
        guard valid() else { notice = "原内容已更改或移除，请重新打开。"; return false }
        return true
    }
    func save() {
        guard !pending, live(), let entry, let bench else { return }
        if folder == nil { choose() }
        guard let folder, live() else { return }
        let id = token, title = name, ext = suffix, value = output
        saving = true; pending = true; notice = "正在保存…"
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = Result { () -> URL in
                let data = try entry.kind == .image ? ContentFile.png(entry.formats.values.first ?? Data()) : Data(value.utf8)
                return try ContentFile.publish(data,stem:title,suffix:ext,in:folder)
            }
            DispatchQueue.main.async { [weak self] in
                if let file = try? result.get() { bench.noteResult(file) }
                guard let self, self.token == id else { return }
                self.saving = false; self.pending = false
                do { let url = try result.get(); self.ready = url; self.notice = "已保存 " + url.lastPathComponent }
                catch { self.notice = "无法保存，请重新选择文件夹。" }
            }
        }
    }
    func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "选择文件夹"; p.directoryURL = folder?.url
        if p.runModal() == .OK, let url = p.url {
            do { folder = try CaptureSaveFolder(url) } catch { folder = nil; notice = error.localizedDescription }
        }
    }
    func copy() {
        guard live(), let bench, let entry else { return }
        if entry.kind == .image || entry.kind == .files { bench.restoreClip(entry) }
        else { bench.copy(output,returnToApp:false) }
        close(); bench.notify(bench.status)
    }
    func handoff(_ action: (Workbench,ClipRecord,String)->Void) {
        guard live(), let bench, let entry else { return }
        let value = output
        close()
        action(bench,entry,value)
    }
}
extension Workbench {
    func openQuickContent(_ selected: ClipRecord? = nil, directory:URL? = nil, fileMode:Bool = false,
                          valid:(()->Bool)? = nil) {
        let count = board.changeCount
        let record = selected ?? ClipRecord.read(board,source:"",rich:true)
        guard let record, selected != nil || count == board.changeCount,
              record.plain != nil || record.kind == .files || record.kind == .image,
              !fileMode || record.kind != .files else {
            notify(fileMode ? "请复制文字或图片，文件可在 Finder 中直接粘贴。" : "未读取到可处理的内容，已跳过保密或超限项目。"); return
        }
        content.present(record,model:self,directory:directory,fileMode:fileMode,valid:valid ?? { [weak self] in
            selected != nil || self?.board.changeCount == count
        })
    }
    func quickHistory(_ entry:ClipRecord,original:ClipRecord) {
        openQuickContent(entry,valid:{ [weak self] in
            guard let self else { return false }
            return history.records.contains { $0.id == original.id && $0.created == original.created } ||
              ((original.kind == .text || original.kind == .link) && original.plain.map(favorites.contains) == true)
        })
    }
    func pasteToFile(directory:URL?) { openQuickContent(directory:directory,fileMode:true) }
}

extension Workbench {
    func showFinderActions(_ files:[URL]) {
        guard !fileOrganizer.busy else { notify("请等当前任务完成。"); return }
        let selection = FileOrganizer()
        selection.load(files)
        guard selection.inputs.count == files.count else { notify("这些文件已发生变化，请重新选择。"); return }
        let dialog = NSAlert()
        dialog.messageText = files.count == 1 ? files[0].lastPathComponent : "已选 \(files.count) 项"
        dialog.informativeText = files.prefix(3).map(\.path).joined(separator:"\n") + (files.count > 3 ? "\n…" : "")
        let picker = NSPopUpButton(frame:NSRect(x:0,y:0,width:260,height:30))
        picker.addItems(withTitles:["复制完整路径","复制相对路径（选择起点）","复制 Shell 参数","在终端打开文件夹","用 VS Code 打开","选择编辑器…","加入文件暂存架"])
        dialog.accessoryView = picker
        dialog.addButton(withTitle:"继续")
        dialog.addButton(withTitle:"取消")
        guard dialog.runModal() == .alertFirstButtonReturn, selection.inputs.allSatisfy(\.stillAtPath) else { return }
        switch picker.indexOfSelectedItem {
        case 0...2:
            if picker.indexOfSelectedItem == 1 {
                let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "使用此起点"
                guard p.runModal() == .OK, let base = p.url else { return }
                selection.base = base; selection.pathFormat = .relative
            } else { selection.pathFormat = picker.indexOfSelectedItem == 0 ? .absolute : .shell }
            selection.copyPath(to:board); notify(selection.feedback)
        case 3: selection.terminal()
        case 4:
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.microsoft.VSCode") else {
                notify("未找到 VS Code，可使用「选择编辑器」。"); return
            }
            selection.openIn(app,directoryOnly:false)
        case 5: selection.editor()
        case 6: shelf.add(files); shelf.showFloating()
        default: break
        }
    }
}

extension Workbench {
    func processHistoryImages(_ entries:[ClipRecord]) {
        let items = entries.map { ($0.id,$0.created) }
        clipBatch.present(entries,live:{ [weak self] in
            guard let self else { return false }
            return items.allSatisfy { id,date in self.history.records.contains { $0.id == id && $0.created == date } }
        })
    }
    func previewClipboardMarkdown(_ text:String) {
        do {
            let url = try uploads.stagedNote(text)
            show(.reader)
            reader.open(url)
            status = "临时预览，退出时清理。可导出 PDF 或另存正文。"
        } catch { notify("无法准备临时文档，请先存为文件。") }
    }
}
