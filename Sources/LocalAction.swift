import Foundation

enum LocalAction: String, CaseIterable {
    case screenshot, history, markdown, convert, shelf, text, search
    var name: String {
        switch self {
        case .screenshot: return "截图标注"
        case .history: return "剪贴板历史"
        case .markdown: return "Markdown 阅读"
        case .convert: return "图片转换"
        case .shelf: return "文件暂存架"
        case .text: return "文本整理"
        case .search: return "搜索工具"
        }
    }
}

struct LocalActionRequest {
    let action: LocalAction
    let files: [URL]

    struct Invalid: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }
    init(action: LocalAction, paths: [String]) throws {
        guard paths.count <= 32 else { throw Invalid(reason:"一次最多传入 32 个本地文件。") }
        guard paths.isEmpty || [.markdown,.convert,.shelf].contains(action) else { throw Invalid(reason:"该工具不接受文件参数。") }
        guard action != .markdown || paths.count <= 1 else { throw Invalid(reason:"Markdown 每次打开一个文档。") }
        let urls = try paths.map { path -> URL in
            guard path.hasPrefix("/"), path.utf8.count <= 4096, !path.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else {
                throw Invalid(reason:"请提供有效的本地绝对路径。")
            }
            return URL(fileURLWithPath:path).standardizedFileURL
        }
        if action == .markdown, let file = urls.first, !["md","markdown","mdown","mkd","txt"].contains(file.pathExtension.lowercased()) {
            throw Invalid(reason:"此动作接受 Markdown 或文本文件。")
        }
        self.action = action
        files = urls
    }

    init(_ url: URL) throws {
        guard url.absoluteString.utf8.count <= 160_000,
              let c = URLComponents(url:url,resolvingAgainstBaseURL:false),
              c.scheme == "mackit-local", c.host == "action", c.path.isEmpty, c.port == nil,
              c.user == nil, c.password == nil, c.fragment == nil, let q = c.queryItems,
              q.allSatisfy({ ["tool","file"].contains($0.name) && $0.value != nil }),
              q.filter({ $0.name == "tool" }).count == 1,
              let value = q.first(where:{ $0.name == "tool" })?.value, let tool = LocalAction(rawValue:value) else {
            throw Invalid(reason:"动作地址或参数无效。")
        }
        try self.init(action:tool,paths:q.filter { $0.name == "file" }.compactMap(\.value))
    }
    var url: URL {
        var c = URLComponents()
        c.scheme = "mackit-local"; c.host = "action"
        c.queryItems = [URLQueryItem(name:"tool",value:action.rawValue)] + files.map { URLQueryItem(name:"file",value:$0.path) }
        return c.url!
    }
}
