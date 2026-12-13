import AppKit
import SwiftUI

final class RoutineOrganizer: ObservableObject {
    @Published private(set) var folder: RoutineFolder?
    @Published var rule = RoutineSortRule.type { didSet { if rule != oldValue { reset() } } }
    @Published private(set) var scan: RoutineScan?
    @Published private(set) var message = ""
    @Published private(set) var issues: [String] = []
    @Published private(set) var moving = false
    @Published private(set) var scanning = false
    @Published private(set) var watching = false
    @Published private(set) var last: RoutineJournal?
    @Published var excluded = Set<String>()
    @Published var confirming = false
    @Published var enabling = false
    private var history = [RoutineJournal]()
    private var observer: Timer?
    private var filter: RoutineArrivalFilter?
    private var ticket = UUID()
    private var cancellation: BatchCancellation?
    var selected: [RoutineMove] { scan?.ready.filter { !excluded.contains($0.id) } ?? [] }

    deinit { observer?.invalidate() }
    private func reset() {
        stop()
        scan = nil; excluded = []; message = ""; issues = []
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.prompt = "选择待整理目录"
        panel.directoryURL = FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { let selected = try RoutineFolder(url); reset(); folder = selected; preview() }
        catch { message = error.localizedDescription }
    }
    func preview() {
        guard let folder, !scanning, !moving, !watching else { return }
        scanning = true; message = "正在检查文件…"; issues = []; scan = nil; excluded = []
        let rule = self.rule, id = UUID()
        ticket = id
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try RoutineSort.scan(folder,rule:rule) }
            DispatchQueue.main.async {
                guard self.ticket == id else { return }
                self.scanning = false
                switch result {
                case .success(let scan):
                    self.scan = scan
                    self.message = "可整理 \(scan.ready.count) 项 · 冲突 \(scan.pending.count - scan.ready.count) 项 · 跳过 \(scan.skipped) 项"
                case .failure(let error): self.message = error.localizedDescription
                }
            }
        }
    }
    func stop() {
        ticket = UUID()
        observer?.invalidate(); observer = nil
        scanning = false; watching = false; filter = nil
        cancellation?.cancel()
        message = moving ? "正在停止，保留已完成的移动。" : "已停止自动整理。"
    }
    func enable() {
        guard folder != nil, !moving, !scanning, !watching else { return }
        watching = true
        scan = nil; issues = []; excluded = []
        tick()
        let timer = Timer(timeInterval:15,repeats:true) { [weak self] _ in self?.tick() }
        observer = timer
        RunLoop.main.add(timer,forMode:.common)
    }
    private func tick() {
        guard let folder, watching, !scanning, !moving else { return }
        scanning = true
        let id = ticket, rule = self.rule
        DispatchQueue.global(qos:.utility).async {
            let result = Result { try RoutineSort.scan(folder,rule:rule,automatic:true) }
            DispatchQueue.main.async {
                guard self.ticket == id, self.watching else { return }
                self.scanning = false
                switch result {
                case .success(let scan):
                    guard self.filter != nil else {
                        self.filter = RoutineArrivalFilter(scan)
                        self.message = "正在监听新增文件，当前目录里的旧文件保持原位。"; return
                    }
                    if let files = self.filter?.admitted(scan), !files.isEmpty {
                        self.apply(folder,files:files,undo:false,automatic:true)
                    } else if !scan.pending.isEmpty && scan.pending.count > scan.ready.count {
                        self.message = "监听中 · 跳过 \(scan.pending.count - scan.ready.count) 项冲突或受隔离的文件。"
                    }
                case .failure(let error): self.stop(); self.message = "已停止。" + error.localizedDescription
                }
            }
        }
    }
    func run() {
        guard let scan, !watching else { return }
        apply(scan.root,files:selected,undo:false,automatic:false)
    }
    func undo() {
        guard let last, !moving else { return }
        stop()
        apply(last.root,files:last.moves,undo:true,automatic:false)
    }
    private func apply(_ root: RoutineFolder, files: [RoutineMove], undo: Bool, automatic: Bool) {
        guard !files.isEmpty, !moving, !scanning else { return }
        let token = BatchCancellation()
        moving = true; cancellation = token; issues = []
        message = undo ? "正在撤销…" : "正在整理…"
        BatchScheduler.shared.submit(undo ? "撤销目录整理" : "整理目录") {
            let result = Result { try RoutineSort.change(root,files:files,undo:undo,automatic:automatic,cancellation:token) }
            DispatchQueue.main.async {
                self.moving = false; self.cancellation = nil; self.scan = nil
                switch result {
                case .failure(let error): self.stop(); self.message = error.localizedDescription
                case .success(let receipt):
                    self.issues = receipt.issues
                    if undo {
                        let completed = Set(receipt.moves.map(\.name))
                        if var journal = self.history.popLast() {
                            journal.moves.removeAll { completed.contains($0.name) }
                            if !journal.moves.isEmpty { self.history.append(journal) }
                        }
                    } else if !receipt.moves.isEmpty {
                        self.history.append(receipt)
                        self.history = Array(self.history.suffix(20))
                    }
                    self.last = self.history.last
                    if automatic && !receipt.issues.isEmpty { self.stop() }
                    self.message = (undo ? "已撤销 " : "已移动 ") + "\(receipt.moves.count) 项 · 未处理 \(files.count - receipt.moves.count) 项"
                }
            }
        }
    }
}

struct RoutineOrganizerPanel: View {
    @ObservedObject var model: RoutineOrganizer
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Label(model.folder?.url.lastPathComponent ?? "下载文件夹或其他目录",systemImage:"folder")
                    .lineLimit(1).help(model.folder?.url.path ?? "只处理直接位于此目录中的文件")
                Spacer()
                Button("选择目录…") { model.choose() }.disabled(model.moving || model.watching)
            }
            HStack {
                Picker("分类",selection:$model.rule) {
                    ForEach(RoutineSortRule.allCases,id:\.self) { rule in Text(rule.rawValue).tag(rule) }
                }.pickerStyle(.segmented).fixedSize().disabled(model.moving || model.watching)
                Spacer()
                if model.scanning || model.moving {
                    ProgressView().controlSize(.small)
                    Button("停止") { model.stop() }
                } else if model.watching {
                    Button("停止自动整理") { model.stop() }
                } else {
                    Button("预览") { model.preview() }.disabled(model.folder == nil)
                    Button("整理所选 \(model.selected.count) 项") { model.confirming = true }
                        .buttonStyle(GlidePrimaryStyle()).disabled(model.selected.isEmpty)
                }
            }
            if let folder = model.folder {
                Text(folder.url.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack {
                if model.watching { Label("正在监听",systemImage:"clock.arrow.circlepath").font(.callout) }
                else {
                    Button("自动整理新文件…") { model.enabling = true }
                        .disabled(model.scan == nil || model.moving || model.scanning)
                }
                Text("仅本次运行 · 每 15 秒检查").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let last = model.last {
                    Button("撤销上批 \(last.moves.count) 项…") {
                        let alert = NSAlert()
                        alert.messageText = "撤销上一次目录整理？"
                        alert.informativeText = "移回 \(last.root.url.path)。同名或有改动的文件会留在原位，同时停止自动整理。"
                        alert.addButton(withTitle:"撤销"); alert.addButton(withTitle:"取消")
                        if alert.runModal() == .alertFirstButtonReturn { model.undo() }
                    }.disabled(model.moving)
                }
            }
            Text("仅移动当前目录内可识别的普通文件。同名、链接、可执行文件及未完成的下载会跳过。来源按下载元数据中的域名归类。")
                .font(.caption).foregroundStyle(.secondary)
            if !model.message.isEmpty { Text(model.message).font(.callout).textSelection(.enabled) }
            if !model.issues.isEmpty { Text(model.issues.prefix(20).joined(separator:"\n")).font(.caption).textSelection(.enabled) }
            if let scan = model.scan, !scan.pending.isEmpty {
                Divider()
                HStack {
                    Text("移动预览").font(.system(size:13,weight:.medium))
                    Spacer()
                    Button(model.excluded.isEmpty ? "全不选" : "选中可移项") {
                        model.excluded = model.excluded.isEmpty ? Set(scan.ready.map(\.id)) : []
                    }.buttonStyle(.borderless)
                }
                LazyVStack(spacing:0) {
                    ForEach(scan.pending) { item in
                        HStack {
                            Toggle(isOn:Binding(get:{ item.issue == nil && !model.excluded.contains(item.id) },set:{ checked in
                                if checked { model.excluded.remove(item.id) } else { model.excluded.insert(item.id) }
                            })) { Text(item.name).lineLimit(1).truncationMode(.middle) }.toggleStyle(.checkbox)
                            Spacer()
                            Text(item.issue ?? "→  " + item.group).lineLimit(1).foregroundStyle(.secondary)
                        }.frame(height:32).help(item.name + " → " + item.group).disabled(item.issue != nil || model.moving)
                    }
                }
            }
            if let last = model.last {
                DisclosureGroup("上次移动 · " + last.root.url.lastPathComponent) {
                    Text(last.moves.map { $0.name + " → " + $0.group }.joined(separator:"\n"))
                        .font(.caption).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }
        .alert("按预览移动所选文件？", isPresented:$model.confirming) {
            Button("取消",role:.cancel) {}
            Button("移动 \(model.selected.count) 项") { model.run() }
        } message: { Text("会在所选目录创建分类文件夹。本次运行可撤销最近 20 批，空分类目录会保留。") }
        .alert("自动整理新文件？", isPresented:$model.enabling) {
            Button("取消",role:.cancel) {}
            Button("开始监听") { model.enable() }
        } message: {
            Text("只处理开启后加入「\(model.folder?.url.lastPathComponent ?? "")」且连续两次检查未变化的文件，不再逐批询问。按\(model.rule.rawValue)移动，跳过系统隔离项。退出 Glide 后停止。")
        }
    }
}
