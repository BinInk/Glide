import SwiftUI
import AppKit
import ApplicationServices
import UniformTypeIdentifiers
import ImageIO

enum RoutineSection: String, CaseIterable { case workspace = "工作空间", organize = "目录整理", recipes = "快捷指令" }
struct RoutineAction: Identifiable, Equatable {
    let id: UUID
    let name: String
    let section: RoutineSection
    var title: String { section.rawValue + " · " + name }
}

final class RoutineCenter: ObservableObject {
    @Published var section = RoutineSection.workspace
    @Published private(set) var spaces: [RoutineWorkspace]
    @Published private(set) var recipes: [RoutineRecipe]
    @Published var workspace = RoutineWorkspace()
    @Published var recipe = RoutineRecipe() { didSet {
        if recipe.id != oldValue.id || recipe.input != oldValue.input || recipe.steps != oldValue.steps { invalidate() }
    } }
    @Published var web = ""
    @Published var preview: RoutineWorkspace?
    @Published var spaceMessage = ""
    @Published var recipeMessage = ""
    @Published var spaceBusy = false
    @Published var text = "" { didSet { invalidate() } }
    @Published private(set) var files = [ShelfEntry]()
    @Published private(set) var running = false
    @Published private(set) var output: RoutineOutput?
    @Published private(set) var previewImage: NSImage?
    @Published private(set) var outputText = ""
    @Published var deletion: RoutineAction?
    var availableModels: () -> [(UUID,String)] = { [] }
    var activateModel: (UUID) -> Bool = { _ in false }
    private var hasTimer = false
    var focusMinutes: (Int) -> Void = { _ in } { didSet { hasTimer = true } }
    let organizer = RoutineOrganizer()
    private let preferences: UserDefaults
    private let board: NSPasteboard
    private var runToken: BatchCancellation?
    private static let spacesKey = "Glide.Routine.Spaces.v1"
    private static let recipesKey = "Glide.Routine.Recipes.v1"

    init(preferences: UserDefaults, board: NSPasteboard) {
        self.preferences = preferences; self.board = board
        spaces = preferences.data(forKey:Self.spacesKey).flatMap { try? JSONDecoder().decode([RoutineWorkspace].self,from:$0) } ?? []
        recipes = preferences.data(forKey:Self.recipesKey).flatMap { try? JSONDecoder().decode([RoutineRecipe].self,from:$0) } ?? []
        if let first = spaces.first { workspace = first }
        if let first = recipes.first { recipe = first }
    }
    var actions: [RoutineAction] {
        spaces.map { RoutineAction(id:$0.id,name:$0.name,section:.workspace) } +
        recipes.map { RoutineAction(id:$0.id,name:$0.name,section:.recipes) }
    }
    func prepare(_ id: UUID) {
        if let value = spaces.first(where:{ $0.id == id }) {
            section = .workspace
            guard !spaceBusy else { spaceMessage = "请等待本次工作空间操作完成。"; return }
            workspace = value; web = ""; spaceMessage = ""
        } else if let value = recipes.first(where:{ $0.id == id }) {
            section = .recipes
            guard !running else { recipeMessage = "请等待正在运行的指令完成。"; return }
            loadRecipe(value)
        }
    }
    func loadRecipe(_ value:RoutineRecipe) {
        recipe = value; files = []; text = ""
    }
    func save() {
        switch section {
        case .workspace:
            var value = workspace
            value.name = value.name.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !value.name.isEmpty, value.hasActions else { spaceMessage = "请命名并添加至少一项操作。"; return }
            if let error = bindingIssue(value) { spaceMessage = error; return }
            guard !spaces.contains(where:{ $0.id != value.id && $0.name == value.name }) else { spaceMessage = "已有同名工作空间，请更换名称。"; return }
            spaces.removeAll { $0.id == value.id }
            spaces.insert(value,at:0)
            workspace = value
            preferences.set(try? JSONEncoder().encode(spaces),forKey:Self.spacesKey)
            spaceMessage = "已保存「" + value.name + "」。可在工具搜索中按名称找回。"
        case .recipes:
            var value = recipe
            value.name = value.name.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !value.name.isEmpty, value.valid else { recipeMessage = "请填写名称并添加有效步骤。"; return }
            guard !recipes.contains(where:{ $0.id != value.id && $0.name == value.name }) else { recipeMessage = "已有同名指令，请更换名称。"; return }
            recipes.removeAll { $0.id == value.id }
            recipes.insert(value,at:0)
            recipe = value
            preferences.set(try? JSONEncoder().encode(recipes),forKey:Self.recipesKey)
            recipeMessage = "已保存步骤。输入与结果仅在本次使用。"
        case .organize: break
        }
    }
    func delete(_ action:RoutineAction) {
        if action.section == .workspace {
            spaces.removeAll { $0.id == action.id }
            preferences.set(try? JSONEncoder().encode(spaces),forKey:Self.spacesKey)
            if workspace.id == action.id { workspace = RoutineWorkspace(); web = ""; spaceMessage = "" }
        } else if action.section == .recipes {
            recipes.removeAll { $0.id == action.id }
            preferences.set(try? JSONEncoder().encode(recipes),forKey:Self.recipesKey)
            if recipe.id == action.id { loadRecipe(RoutineRecipe()) }
        }
    }

    func choose(_ kind: RoutineTarget.Kind) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        if kind == .application {
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath:"/Applications")
            panel.prompt = "添加应用"
        } else if kind == .document {
            panel.allowedContentTypes = RoutineTarget.documentTypes.compactMap { UTType(filenameExtension:$0) }
            panel.resolvesAliases = false
            panel.prompt = "添加文档"
            panel.message = "支持 TXT、Markdown、JSON、CSV 和 PDF，使用系统文本编辑或预览打开。"
        } else { panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.prompt = "添加项目目录" }
        guard panel.runModal() == .OK else { return }
        spaceMessage = ""
        for url in panel.urls {
            do { workspace.add(try RoutineTarget.local(url,kind:kind)) }
            catch { spaceMessage = error.localizedDescription }
        }
    }
    func addRunningApplication(_ url: URL) {
        do { workspace.add(try RoutineTarget.local(url,kind:.application)); spaceMessage = "" }
        catch { spaceMessage = error.localizedDescription }
    }
    func addWebsite() {
        do { workspace.add(try RoutineTarget.web(web)); web = ""; spaceMessage = "" }
        catch { spaceMessage = error.localizedDescription }
    }
    func capture() {
        guard !spaceBusy else { return }
        guard AXIsProcessTrusted() else {
            spaceMessage = "请先在系统设置中允许 Glide 使用辅助功能，再记录布局。"
            return
        }
        let instances: [RoutineAX.Instance] = workspace.applications.compactMap { target in
            guard let id = target.bundleID, target.valid, let app = NSRunningApplication.runningApplications(withBundleIdentifier:id)
                .first(where:{ $0.bundleURL?.standardizedFileURL == target.url && !$0.isTerminated }) else { return nil }
            return RoutineAX.Instance(target:target.id,pid:app.processIdentifier)
        }
        guard !instances.isEmpty else { spaceMessage = "请先打开已选应用中的窗口。"; return }
        spaceBusy = true
        let screens = RoutineScreen.current()
        DispatchQueue.global(qos:.userInitiated).async {
            let windows = RoutineAX.snapshot(instances:instances,screens:screens)
            DispatchQueue.main.async {
                self.spaceBusy = false
                guard !windows.isEmpty else { self.spaceMessage = "未发现可访问的普通窗口，保留之前的位置。"; return }
                self.workspace.windows = windows
                self.spaceMessage = "已记录 \(windows.count) 个窗口，请保存工作空间。"
            }
        }
    }

    func modelName(_ id:UUID) -> String? {
        let matches = availableModels().filter { $0.0 == id }
        return matches.count == 1 ? matches.first?.1 : nil
    }
    func bindingIssue(_ value:RoutineWorkspace) -> String? {
        if let id = value.aiModel, modelName(id) == nil { return "关联的 AI 模型不可用，请重新选择或取消关联。" }
        if let minutes = value.focusMinutes, !hasTimer || !(1...360).contains(minutes) {
            return "专注计时不可用，请重新设置时长或关闭计时。"
        }
        return nil
    }
    func restore(_ value: RoutineWorkspace) {
        guard !spaceBusy, preview == value else { return }
        preview = nil
        if let error = bindingIssue(value) { spaceMessage = error; return }
        guard value.restorable else { spaceMessage = "有项目已失效，请移除或重新选择。"; return }
        if let id = value.aiModel, !activateModel(id) {
            spaceMessage = "AI 模型切换失败，未继续恢复工作空间。"; return
        }
        if let minutes = value.focusMinutes { focusMinutes(minutes) }
        spaceBusy = true; spaceMessage = "正在打开工作空间…"
        Task { @MainActor in
            var instances = [RoutineAX.Instance](), failed = [String]()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            for target in value.targets {
                guard target.valid else { failed.append(target.label); continue }
                do {
                    switch target.kind {
                    case .application:
                        let app = try await NSWorkspace.shared.openApplication(at:target.url,configuration:config)
                        guard app.bundleIdentifier == target.bundleID, app.bundleURL?.standardizedFileURL == target.url else {
                            failed.append(target.label); continue
                        }
                        instances.append(.init(target:target.id,pid:app.processIdentifier))
                    case .website:
                        if !NSWorkspace.shared.open(target.url) { failed.append(target.label) }
                    case .document:
                        guard let app = target.documentReader else { failed.append(target.label); continue }
                        _ = try await NSWorkspace.shared.open([target.url],withApplicationAt:app,configuration:config)
                    case .directory:
                        guard let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.finder") else {
                            failed.append(target.label); continue
                        }
                        _ = try await NSWorkspace.shared.open([target.url],withApplicationAt:finder,configuration:config)
                    }
                } catch { failed.append(target.label) }
            }
            var moved = 0
            if !value.windows.isEmpty && AXIsProcessTrusted() {
                try? await Task.sleep(nanoseconds:800_000_000)
                let screens = RoutineScreen.current(), running = instances
                moved = await Task.detached(priority:.userInitiated) {
                    RoutineAX.apply(value.windows,to:running,screens:screens)
                }.value
            }
            spaceBusy = false
            var updates = [String]()
            if !value.targets.isEmpty { updates.append("已打开 \(value.targets.count - failed.count) 项") }
            if value.aiModel != nil { updates.append("已切换 Glide 模型") }
            if let minutes = value.focusMinutes { updates.append("专注 \(minutes) 分钟") }
            spaceMessage = updates.joined(separator:" · ")
            if !value.windows.isEmpty { spaceMessage += " · 已调整 \(moved)/\(value.windows.count) 个窗口" }
            if moved < value.windows.count { spaceMessage += "。请检查辅助功能权限和窗口，应用就绪后可重试。" }
            if !failed.isEmpty { spaceMessage += "\n未打开 " + failed.joined(separator:"、") }
        }
    }

    func setInput(_ input:RoutineKind) {
        files = []
        recipe.input = input
        recipe.steps = []
    }
    func chooseInput() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = recipe.input == .files
        if recipe.input == .image { panel.allowedContentTypes = [.image] }
        guard panel.runModal() == .OK else { return }
        let picked = panel.urls.compactMap(ShelfEntry.init)
        guard picked.count == panel.urls.count else { recipeMessage = "部分项目不可访问，请重新选择。"; return }
        files = picked; invalidate()
    }
    func invalidate() {
        runToken?.cancel(); runToken = nil; running = false
        output = nil; previewImage = nil; outputText = ""; recipeMessage = ""
    }
    func run() {
        guard !running else { return }
        invalidate()
        let token = BatchCancellation(), text = self.text, files = self.files, value = recipe
        running = true; runToken = token
        BatchScheduler.shared.submit("运行快捷指令") {
            let result = Result { try RoutineEngine.run(value,text:text,files:files,token:token) }
            var thumbnail: CGImage?
            var snippet = ""
            switch result {
            case .success(.image(let data,_)):
                if let source = CGImageSourceCreateWithData(data as CFData,nil) {
                    let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:580] as CFDictionary
                    thumbnail = CGImageSourceCreateThumbnailAtIndex(source,0,options)
                }
            case .success(.text(let output)): snippet = String(output.prefix(4096))
            case .failure: break
            }
            DispatchQueue.main.async {
                guard self.runToken === token else { return }
                self.running = false; self.runToken = nil
                switch result {
                case .success(let output):
                    self.output = output
                    self.outputText = snippet
                    self.previewImage = thumbnail.map { NSImage(cgImage:$0,size:.zero) }
                    if case .text(let string) = output, string.utf8.count > snippet.utf8.count {
                        self.recipeMessage = "只预览前 4096 字，复制或另存可获取全部内容。"
                    } else { self.recipeMessage = "已完成 \(value.steps.count) 步。" }
                case .failure(let error): self.recipeMessage = error.localizedDescription
                }
            }
        }
    }
    func copyResult() {
        guard let output else { return }
        recipeMessage = output.copy(to:board) ? "已复制结果。" : "复制失败，请另存。"
    }
    func saveResult() {
        guard let output else { return }
        let dialog = NSSavePanel()
        dialog.nameFieldStringValue = "Glide." + (output.type.preferredFilenameExtension ?? "txt")
        dialog.allowedContentTypes = [output.type]
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        running = true
        BatchScheduler.shared.submit("另存指令结果") {
            let result = Result { try output.save(url) }
            DispatchQueue.main.async {
                self.running = false
                switch result {
                case .success: self.recipeMessage = "已保存到 " + url.path
                case .failure(let error): self.recipeMessage = "请使用新的文件名。" + error.localizedDescription
                }
            }
        }
    }
}
