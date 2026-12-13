import Foundation

enum Template: String, CaseIterable {
    case txt, md, csv, json, html, yaml
    var name: String {
        switch self {
        case .txt: return "纯文本"
        case .md: return "Markdown"
        case .csv: return "CSV 表格"
        case .json: return "JSON"
        case .html: return "HTML 页面"
        case .yaml: return "YAML 配置"
        }
    }
    var contents: Data {
        let text: String
        switch self {
        case .txt: text = ""
        case .md: text = "# 标题\n\n"
        case .csv: text = "\u{FEFF}名称,备注\r\n"
        case .json: text = "{}\n"
        case .html: text = "<!doctype html>\n<html lang=\"zh-CN\">\n<head>\n  <meta charset=\"utf-8\">\n  <title>未命名页面</title>\n</head>\n<body>\n</body>\n</html>\n"
        case .yaml: text = "# 配置\n"
        }
        return Data(text.utf8)
    }
    func suggestedName(in directory: URL?) -> String {
        var name = "未命名." + rawValue
        guard let directory else { return name }
        var index = 2
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
            name = "未命名 \(index)." + rawValue
            index += 1
        }
        return name
    }
    func write(to url: URL) throws {
        try contents.write(to: url, options: .withoutOverwriting)
    }
}
