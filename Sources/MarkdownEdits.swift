import AppKit
import SwiftUI
import CryptoKit

final class MarkdownEdits: ObservableObject {
    private struct Draft: Codable {
        let path: String
        let base: String
        var text: String
    }
    @Published private(set) var text = ""
    @Published private(set) var dirty = false
    @Published private(set) var preview: MarkdownDocument?
    @Published private(set) var message = ""
    private var current: MarkdownDocument?
    private var draft: Draft?
    private var renderRequest = UUID()
    private let folder: URL
    private let queue = DispatchQueue(label:"MacKit.markdownDrafts",qos:.utility)
    private var pending: DispatchWorkItem?

    init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("MacKit/MarkdownDrafts")
    }
    private func recoveryURL(_ path: String) -> URL {
        let id = SHA256.hash(data:Data(path.utf8)).map { String(format:"%02x",$0) }.joined()
        return folder.appendingPathComponent(id+".plist")
    }

    func bind(_ document: MarkdownDocument) {
        guard document.id != current?.id else { return }
        flush()
        current = document
        let path = document.url.standardizedFileURL.path
        var recovered: Draft?
        do {
            let file = recoveryURL(path)
            if FileManager.default.fileExists(atPath:file.path) {
                let saved = try PropertyListDecoder().decode(Draft.self,from:Data(contentsOf:file))
                guard saved.path == path else { throw CocoaError(.fileReadCorruptFile) }
                recovered = saved
            }
            message = recovered == nil ? "" : "已恢复未保存的编辑。"
        } catch { message = "恢复草稿失败。" + error.localizedDescription }
        draft = recovered
        dirty = recovered != nil
        text = recovered?.text ?? document.source
        preview = document
        if recovered != nil { render() }
    }

    private func persist() {
        guard let draft else { return }
        let url = recoveryURL(draft.path)
        let folder = self.folder
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            do {
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                try PropertyListEncoder().encode(draft).write(to:url,options:.atomic)
                try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
            } catch {
                DispatchQueue.main.async { self?.message = "恢复草稿写入失败，请另存文件。" + error.localizedDescription }
            }
        }
        pending = work
        queue.asyncAfter(deadline:.now()+0.3,execute:work)
    }

    func flush() {
        guard let pending else { return }
        self.pending = nil
        // A scheduled write may already have started. Wait for it before switching documents.
        pending.cancel()
        queue.sync {}
        guard let draft else { return }
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let file = recoveryURL(draft.path)
            try PropertyListEncoder().encode(draft).write(to:file,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        } catch { message = "恢复草稿写入失败。" + error.localizedDescription }
    }

    func update(_ value: String) {
        guard let current, text != value else { return }
        text = value
        let base = draft?.base ?? current.source
        if value == base {
            discard()
            return
        }
        draft = .init(path:current.url.standardizedFileURL.path,base:base,text:value)
        dirty = true
        message = "有未保存的修改，草稿保存在本机。"
        persist()
        render()
    }

    private func render() {
        guard let current else { return }
        let token = UUID()
        renderRequest = token
        let value = text
        DispatchQueue.main.asyncAfter(deadline:.now()+0.38) { [weak self] in
            guard let self, renderRequest == token else { return }
            DispatchQueue.global(qos:.userInitiated).async {
                let result = Result { try MarkdownDocument.parse(value,url:current.url) }
                DispatchQueue.main.async {
                    guard self.renderRequest == token, self.current?.url == current.url else { return }
                    switch result {
                    case .success(let doc): self.preview = doc
                    case .failure(let e): self.message = e.localizedDescription
                    }
                }
            }
        }
    }

    func discard() {
        pending?.cancel(); pending = nil
        queue.sync {}
        if let draft {
            do {
                let file = recoveryURL(draft.path)
                if FileManager.default.fileExists(atPath:file.path) { try FileManager.default.removeItem(at:file) }
            } catch { message = "无法移除恢复草稿。" + error.localizedDescription; return }
        }
        renderRequest = UUID(); draft = nil; dirty = false
        text = current?.source ?? ""
        preview = current
        message = ""
    }

    func write(to destination: URL) throws {
        guard let current, let draft else { return }
        let same = destination.standardizedFileURL.resolvingSymlinksInPath() == current.url.standardizedFileURL.resolvingSymlinksInPath()
        var coordinateError: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt:destination,options:.forReplacing,error:&coordinateError) { file in
            do {
                var data = Data(draft.text.utf8)
                if same {
                    let bytes = try Data(contentsOf:file)
                    let originalText: String?
                    if bytes.starts(with:[0xFF,0xFE]) || bytes.starts(with:[0xFE,0xFF]) {
                        originalText = String(data:bytes,encoding:.utf16)
                        let encoding: String.Encoding = bytes.first == 0xFF ? .utf16LittleEndian : .utf16BigEndian
                        guard let encoded = draft.text.data(using:encoding) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
                        data = Data(bytes.prefix(2)) + encoded
                    } else {
                        let prefix = bytes.starts(with:[0xEF,0xBB,0xBF]) ? 3 : 0
                        originalText = String(data:bytes.dropFirst(prefix),encoding:.utf8)
                        if prefix > 0 { data = Data(bytes.prefix(prefix)) + data }
                    }
                    guard originalText == draft.base else { throw DocumentToolError.message("磁盘文件已修改，草稿仍保留。请另存副本后比较。") }
                }
                try data.write(to:file,options:.atomic)
            } catch { failure = error }
        }
        if let error = failure ?? coordinateError { throw error }
        discard()
    }
    func save(copy: Bool, reader: MarkdownToolsModel) {
        guard let current else { return }
        var url = current.url
        if copy {
            let p = NSSavePanel()
            p.nameFieldStringValue = current.url.deletingPathExtension().lastPathComponent + " 副本.md"
            guard p.runModal() == .OK, let target = p.url else { return }
            url = target
        }
        do { try write(to:url); reader.open(url,resettingMode:false) }
        catch { message = error.localizedDescription }
    }
    deinit { flush() }
}

struct MarkdownEditPanel: View {
    @ObservedObject var edits: MarkdownEdits
    let reader: MarkdownToolsModel
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(edits.message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("另存副本…") { edits.save(copy:true,reader:reader) }.disabled(!edits.dirty)
                Button("保存") { edits.save(copy:false,reader:reader) }.keyboardShortcut("s").disabled(!edits.dirty)
            }
            HSplitView {
                TextEditor(text:Binding(get:{ edits.text },set:edits.update))
                    .font(.system(size:13,design:.monospaced)).frame(minWidth:140)
                if let doc = edits.preview { MarkdownRenderedView(document:doc).frame(minWidth:140) }
            }
        }
        .onDisappear { edits.flush() }
    }
}
