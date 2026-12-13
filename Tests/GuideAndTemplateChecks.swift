import AppKit
import Carbon
func checkGuideAndTemplates(in folder: URL) throws {
    let suite = "MacKit.GuideTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    defer { prefs.removePersistentDomain(forName: suite); board.releaseGlobally() }
    let bench = Workbench(board: board, preferences: prefs, recorder: ScreenRecorder(draftFolder: folder.appendingPathComponent("capture-drafts")))
    bench.show = { bench.page = $0 }
    bench.beginGuide(resuming: false)
    bench.guideStep = 1
    bench.copy("周五的工作坊", returnToApp: false)
    precondition(bench.guideEvidence.isEmpty)
    bench.noteHistoryPractice(text: "周五的工作坊")
    precondition(bench.guideEvidence == [1])
    bench.guideStep = 2
    bench.openPractice()
    bench.returnAfterAnnotation()
    precondition(!bench.guideEvidence.contains(2))
    bench.openPractice()
    bench.annotation.add(ImageMark(tool: .box, color: .red, start: CGPoint(x: 10,y: 12), end: CGPoint(x: 60,y: 45), width: 3))
    precondition(bench.annotation.copy(to: board))
    bench.returnAfterAnnotation()
    precondition(bench.guideEvidence.contains(2))
    bench.guideStep = 3
    bench.beginGuide(resuming: true)
    precondition(bench.guideStep == 3 && !bench.guideEvidence.contains(3))
    let templates = bench.templateLibrary
    templates.edit(nil)
    templates.title = "会议纪要"; templates.ext = "md"; templates.body = "# {{name}}\n日期 {{date}}\n"
    templates.save()
    let template = TemplateLibrary(prefs).templates.first!
    let file = folder.appendingPathComponent(template.suggestedName(in: folder))
    let body = template.expand(filename: "中文 {{date}}")
    precondition(String(decoding:body,as:UTF8.self).hasPrefix("# 中文 {{date}}\n日期 20"))
    try body.write(to:file,options:.withoutOverwriting)
    precondition(template.suggestedName(in:folder) == "会议纪要 2.md")
    bench.noteResult(file)
    try FileManager.default.moveItem(at:file,to:folder.appendingPathComponent("会议备份.md"))
    try Data().write(to:file)
    precondition(bench.results.first?.stillAtPath == false)
    let shortcut = bench.shortcuts
    let keys = shortcut.keys
    shortcut.setPause(app: "local.test", action: .screenshot, enabled: true)
    precondition(ShortcutSettings(preferences:prefs).pausedApps["local.test"] == [ShortcutAction.screenshot.rawValue] && keys == shortcut.keys)
    precondition(ToolCommand.targetKB("压到 2 MB") == 2000 && ToolCommand.matching("压到0.5mb") == [.compress])
}
