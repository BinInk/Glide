import SwiftUI

struct AIPromptTemplate: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var body = ""
    func expand(_ text: String) -> String {
        if body.contains("{{文本}}") { return body.replacingOccurrences(of:"{{文本}}",with:text) }
        return text.isEmpty ? body : body + "\n\n" + text
    }
}

final class AIPromptLibrary: ObservableObject {
    private static let key = "Glide.AI.PromptLibrary"
    private let prefs: UserDefaults
    @Published private(set) var items: [AIPromptTemplate]
    @Published var draft = AIPromptTemplate()
    @Published var error = ""
    @Published var deleting = false
    init(preferences: UserDefaults) {
        prefs = preferences
        items = preferences.data(forKey:Self.key).flatMap { try? JSONDecoder().decode([AIPromptTemplate].self,from:$0) } ?? []
    }
    func edit(_ item: AIPromptTemplate?) {
        draft = item ?? AIPromptTemplate()
        error = ""
    }
    @discardableResult
    func save() -> Bool {
        var entry = draft
        entry.name = entry.name.trimmingCharacters(in:.whitespacesAndNewlines)
        entry.body = entry.body.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !entry.name.isEmpty, !entry.body.isEmpty, entry.name.count <= 48, entry.body.utf8.count <= 16000 else {
            error = "请输入名称和正文，名称最多 48 字，正文最多 16 KB。"; return false
        }
        guard entriesSafe(entry) else { error = "模板会明文保存在本机，请移除疑似敏感信息。"; return false }
        guard !items.contains(where:{ $0.id != entry.id && $0.name == entry.name }) else {
            error = "已有同名模板。"; return false
        }
        if let index = items.firstIndex(where:{ $0.id == entry.id }) { items[index] = entry }
        else {
            guard items.count < 40 else { error = "最多保留 40 个模板。"; return false }
            items.append(entry)
        }
        persist()
        edit(nil)
        return true
    }
    private func entriesSafe(_ item: AIPromptTemplate) -> Bool {
        GlidePrivacy.scrub(item.name + "\n" + item.body).count == 0
    }
    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
        edit(nil)
    }
    private func persist() { prefs.set(try? JSONEncoder().encode(items),forKey:Self.key) }
}

struct AIPromptMenu: View {
    @ObservedObject var model: AIChannelsModel
    @ObservedObject var library: AIPromptLibrary
    var body: some View {
        Menu("提示词") {
            ForEach(library.items) { item in Button(item.name) { model.usePrompt(item) } }
            Divider()
            Button("管理提示词…") { library.edit(nil); model.promptEditor = true }
        }.fixedSize().controlSize(.small).disabled(model.working)
            .sheet(isPresented:$model.promptEditor) { editor }
    }
    private var editor: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("我的提示词").font(.headline)
                Spacer()
                Menu("编辑已有模板") {
                    ForEach(library.items) { item in Button(item.name) { library.edit(item) } }
                }.fixedSize().disabled(library.items.isEmpty)
                Button("新建") { library.edit(nil) }
            }
            TextField("名称",text:$library.draft.name)
            TextEditor(text:$library.draft.body).font(.system(size:13)).scrollContentBackground(.hidden)
                .frame(height:145).padding(7).background(GlideStyle.field,in:RoundedRectangle(cornerRadius:5))
            Text("用 {{文本}} 标记插入位置，省略时会把输入接到末尾。模板保存在本机，请勿填写隐私信息。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if !library.error.isEmpty { Text(library.error).font(.caption) }
            HStack {
                if library.items.contains(where:{ $0.id == library.draft.id }) {
                    Button("删除…") { library.deleting = true }
                }
                Spacer()
                Button("取消") { library.edit(nil); model.promptEditor = false }.keyboardShortcut(.cancelAction)
                Button("保存") { if library.save() { model.promptEditor = false } }.buttonStyle(GlidePrimaryStyle())
            }
        }.padding(20).frame(width:450)
        .alert("删除当前模板？",isPresented:$library.deleting) {
            Button("取消",role:.cancel) {}
            Button("删除",role:.destructive) { library.remove(library.draft.id) }
        }
    }
}
