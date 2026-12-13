import AppKit
import WebKit

func checkMarkdownEdits(in folder: URL) throws {
    let file = folder.appendingPathComponent("图文.md")
    let md = """
    # 规格

    ```mermaid
    flowchart LR
        A[输入] --> B[结果]
    ```

    ```math
    \\frac{1}{2}
    ```

    公式 $x^2+y^2$。

    <script>window.foreignMarker=true</script>

    ```mermaid
    %%{init: {}}%%
    graph TD
    A-->B
    ```
    """
    try md.write(to:file,atomically:true,encoding:.utf8)
    let doc = try MarkdownDocument.read(file)
    let library = folder.appendingPathComponent("编辑恢复")
    let edits = MarkdownEdits(folder:library)
    edits.bind(doc)
    edits.update(md+"\n第一次修改")
    edits.flush()
    let recovered = MarkdownEdits(folder:library)
    recovered.bind(doc)
    precondition(recovered.dirty && recovered.text.hasSuffix("第一次修改"))
    try (md+"\n其他应用保存").write(to:file,atomically:true,encoding:.utf8)
    do { try recovered.write(to:file); preconditionFailure("外部修改被覆盖") }
    catch { precondition(recovered.dirty) }
    let copy = folder.appendingPathComponent("草稿副本.md")
    try recovered.write(to:copy)
    let saved = try String(contentsOf:copy,encoding:.utf8)
    precondition(!recovered.dirty && saved.hasSuffix("第一次修改"))
    let reopened = MarkdownEdits(folder:library)
    reopened.bind(try MarkdownDocument.read(file))
    precondition(!reopened.dirty && reopened.text.hasSuffix("其他应用保存"))

    let resources = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Bundle/MarkdownRenderers")
    let web = OfflineMarkdownPage(resources:resources)
    let window = NSWindow(contentRect:CGRect(x:-1600,y:-1200,width:580,height:470),styleMask:.titled,backing:.buffered,defer:false)
    window.contentView = web.view
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    web.load(doc)
    var report = [String:Any]()
    let deadline = Date().addingTimeInterval(15)
    while Date() < deadline, report["done"] as? String != "yes" {
        var received = false
        web.view.evaluateJavaScript("""
        ({
          done: document.querySelector('main')?.dataset.completed ?? '',
          diagrams: document.querySelectorAll('img[data-rendered=mermaid]').length,
          formulas: document.querySelectorAll('math').length,
          warnings: document.querySelectorAll('small').length,
          scripts: document.querySelectorAll('script').length,
          detail: document.querySelector('small')?.textContent ?? ''
        })
        """,in:nil,in:.defaultClient) { result in
            if case .success(let value) = result { report = value as? [String:Any] ?? [:] }
            received = true
        }
        while !received && Date()<deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.035)) }
        RunLoop.main.run(until:Date().addingTimeInterval(0.08))
    }
    precondition(report["done"] as? String == "yes" && report["diagrams"] as? Int == 1 && report["formulas"] as? Int == 2,
                 "离线图文渲染失败：\(report)")
    precondition(report["warnings"] as? Int == 1 && report["scripts"] as? Int == 0,"文档须显示降级并隔离脚本")
}
