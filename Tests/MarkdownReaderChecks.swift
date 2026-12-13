import AppKit
import PDFKit

func checkMarkdownReading(in directory: URL) throws {
    let folder = directory.appendingPathComponent("带图的中文 README")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    try checkMarkdownEdits(in:folder)
    let readme = folder.appendingPathComponent("README.md")
    let second = folder.appendingPathComponent("发行说明.md")
    let image = AnnotationPractice.image()!
    try image.write(to:folder.appendingPathComponent("流程.png"))
    let code = "let 演示 = \"<script>alert(1)</script>\"\nprint(演示)\n"
    let table = (1...140).map { "| 第\($0)行 | 完成 |" }.joined(separator:"\n")
    let md = """
    # 产品手册

    [查看安装步骤](#安装步骤)

    ## 安装步骤
    - [x] 下载
    - [ ] 验收

    ~~~swift
    \(code)~~~

    ![本地流程](流程.png)
    ![缺失](missing.png)

    | 项目 | 状态 |
    | --- | --- |
    \(table)
    """
    try md.write(to:readme,atomically:true,encoding:.utf8)
    try "# 第二份文档".write(to:second,atomically:true,encoding:.utf8)
    let doc = try MarkdownDocument.read(readme)
    precondition(doc.headings.map(\.anchor) == ["产品手册","安装步骤"] && doc.codeBlocks.first?.source == code)
    precondition(doc.preview.string.contains("☑\t下载") && doc.preview.string.contains("☐\t验收"))
    precondition(doc.missingImages == ["missing.png"])
    let html = folder.appendingPathComponent("手册.html")
    try MarkdownHTML.write(doc,to:html)
    let exported = try String(contentsOf:html,encoding:.utf8)
    precondition(exported.contains("<table>") && exported.contains("<th>项目</th>") && exported.contains("第140行"))
    precondition(exported.contains("id=\"安装步骤\"") && exported.contains("data:image/png;base64,") && exported.contains("missing.png"))
    precondition(exported.contains("&lt;script&gt;") && !exported.contains("<script>"))
    let pdfURL = folder.appendingPathComponent("手册.pdf")
    let pages = try MarkdownPDF.write(doc,to:pdfURL)
    let pdf = PDFDocument(url:pdfURL)!
    precondition(pages > 1 && pdf.pageCount == pages && pdf.string?.contains("140") == true)
    precondition((pdf.page(at:0)?.annotations ?? []).contains { $0.destination != nil || $0.action is PDFActionGoTo }, "导出 PDF 应保留目录锚点")

    func wait(_ condition: () -> Bool, _ message: String) {
        let deadline = Date().addingTimeInterval(8)
        while !condition() && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.035)) }
        precondition(condition(),message)
    }
    let name = "MacKit.MarkdownTest." + UUID().uuidString
    let prefs = UserDefaults(suiteName:name)!
    defer { prefs.removePersistentDomain(forName:name) }
    let reader = MarkdownToolsModel(preferences:prefs)
    reader.open(readme)
    wait({ reader.document?.url == readme },"未能打开 README")
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    reader.copyCode(reader.document!.codeBlocks[0],to:board)
    precondition(board.string(forType:.string) == code)
    reader.rememberPosition(420,url:readme,mode:.preview)
    reader.open(second)
    wait({ reader.tabs.count == 2 },"多文档标签未建立")
    reader.activate(reader.tabs.first!)
    wait({ !reader.working && reader.document?.url == readme },"无法切回标签")
    precondition(reader.position(readme,mode:.preview) == 420)
    try (md + "\n\n外部保存。").write(to:readme,atomically:true,encoding:.utf8)
    wait({ reader.document?.source.contains("外部保存") == true },"编辑器原子替换文件后预览未刷新")
    let handle = try FileHandle(forWritingTo:readme)
    try handle.seekToEnd()
    try handle.write(contentsOf:Data("\n追加变动。".utf8))
    try handle.close()
    wait({ reader.document?.source.contains("追加变动") == true },"文件原位写入未刷新")
    try FileManager.default.removeItem(at:readme)
    wait({ reader.error.contains("移走") && reader.document?.source.contains("外部保存") == true },"文档消失时需保留预览")
    reader.closeTab()
    wait({ reader.tabs.count == 1 && reader.document?.url == second && !reader.working },"关闭标签未返回其他文档")
}
