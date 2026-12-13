import SwiftUI

struct UserTemplate: Codable, Identifiable {
    let id: UUID
    let title: String
    let ext: String
    let body: String
    func expand(filename: String, date: Date = Date()) -> Data {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return Data(body.components(separatedBy: "{{name}}").map {
            $0.replacingOccurrences(of: "{{date}}", with: format.string(from: date))
        }.joined(separator: filename).utf8)
    }
    func suggestedName(in directory: URL?) -> String {
        var suffix = 1
        while true {
            let name = title + (suffix == 1 ? "" : " \(suffix)") + "." + ext
            if directory.map({ FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) }) != true { return name }
            suffix += 1
        }
    }
}

final class TemplateLibrary: ObservableObject {
    private let prefs: UserDefaults
    @Published private(set) var templates: [UserTemplate]
    @Published var editing = false
    @Published var title = ""
    @Published var ext = "md"
    @Published var body = ""
    @Published var notice = ""
    private var editedID: UUID?
    init(_ prefs: UserDefaults) {
        self.prefs = prefs
        templates = prefs.data(forKey: "userTemplates").flatMap { try? JSONDecoder().decode([UserTemplate].self, from: $0) } ?? []
    }
    func edit(_ template: UserTemplate?) {
        editedID = template?.id
        title = template?.title ?? ""
        ext = template?.ext ?? "md"
        body = template?.body ?? "# {{name}}\n\n{{date}}\n"
        notice = ""
        editing = true
    }
    func save() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty, name.count <= 80, !name.contains("/"), !name.contains(":"), !name.hasPrefix("."),
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              suffix.range(of: "^[a-z0-9]{1,12}$", options: .regularExpression) != nil, body.utf8.count <= 262144 else {
            notice = "请填写有效名称和 1–12 位字母或数字的扩展名。正文上限为 256 KiB。"; return
        }
        let template = UserTemplate(id: editedID ?? UUID(), title: name, ext: suffix, body: body)
        if let index = templates.firstIndex(where: { $0.id == template.id }) { templates[index] = template }
        else { templates.append(template) }
        persist()
        editing = false
    }
    func remove(_ template: UserTemplate) { templates.removeAll { $0.id == template.id }; persist() }
    private func persist() { prefs.set(try? JSONEncoder().encode(templates), forKey: "userTemplates") }
}
struct CustomTemplatePanel: View {
    @ObservedObject var library: TemplateLibrary
    let create: (UserTemplate) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("我的模板").font(.headline); Spacer(); Button("添加模板…") { library.edit(nil) } }
            ForEach(library.templates) { template in
                HStack {
                    Button(template.title + " (." + template.ext + ")") { create(template) }
                    Spacer()
                    Button("编辑") { library.edit(template) }
                    Menu { Button("移除模板", role: .destructive) { library.remove(template) } } label: { Image(systemName: "ellipsis") }.fixedSize()
                }
            }
        }.sheet(isPresented: $library.editing) {
            VStack(alignment: .leading, spacing: 12) {
                Text("文件模板").font(.title3.bold())
                HStack { TextField("模板名称，例如会议纪要", text: $library.title); TextField("扩展名", text: $library.ext).frame(width: 85) }
                TextEditor(text: $library.body).font(.body.monospaced()).frame(height: 150)
                Text("{{date}} 填入当天日期，{{name}} 填入文件名（不含扩展名）。").font(.caption)
                if !library.notice.isEmpty { Text(library.notice).foregroundStyle(.orange) }
                HStack { Spacer(); Button("取消") { library.editing = false }; Button("保存模板") { library.save() }.keyboardShortcut(.defaultAction) }
            }.padding(20).frame(width: 460)
        }
    }
}
