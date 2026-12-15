import SwiftUI
import AppKit
import Carbon

let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let previewURL = CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2]) : nil
let app = NSApplication.shared
app.appearance = NSAppearance(named: .aqua)
let prefsName = "MacKitChecks." + UUID().uuidString
let prefs = UserDefaults(suiteName: prefsName)!
let board = NSPasteboard.withUniqueName()
defer { board.releaseGlobally(); prefs.removePersistentDomain(forName: prefsName) }
let model = Workbench(board: board, preferences: prefs, recorder: ScreenRecorder(draftFolder: scratch.appendingPathComponent("录屏测试")))
func drain(_ time: Double = 0.08) { RunLoop.main.run(until: Date().addingTimeInterval(time)) }
model.start()
model.recording = true
for value in ["sample one", "sample two"] {
    board.clearContents()
    board.setString(value, forType: .string)
    drain(0.55)
}
precondition(model.history.entries == ["sample two", "sample one"])
model.toggleFavorite("sample one")
let fresh = Workbench(board: board, preferences: prefs, recorder: ScreenRecorder(draftFolder: scratch.appendingPathComponent("录屏测试")))
precondition(fresh.favorites == ["sample one"] && fresh.history.entries.isEmpty)
model.toggleFavorite("sample one")
precondition(prefs.stringArray(forKey: "savedClips") == [])
model.recording = false
precondition(model.needsGuide && model.annotateByDefault && model.autoPaste)
model.show = { model.page = $0 }
model.guideStep = 2
model.openPractice()
precondition(model.page == .shots && model.annotation.image != nil)
let mark = ImageMark(tool: .box, color: .red, start: CGPoint(x: 60, y: 215), end: CGPoint(x: 330,y: 280), width: 4)
model.annotation.add(mark)
model.annotation.undo()
precondition(model.annotation.marks.isEmpty)
model.annotation.redo()
precondition(model.annotation.copy(to: board) && board.data(forType: .png) != nil)
model.finishGuide()
precondition(!model.needsGuide && model.page == .home && model.guideStep == nil)
let alternate = KeyChord(code: UInt32(kVK_F16), mods: UInt32(controlKey | optionKey | shiftKey))
precondition(model.shortcuts.assign(alternate, to: .screenshot))
precondition(!model.shortcuts.assign(alternate, to: .history))
precondition(ShortcutSettings(preferences: prefs).keys[.screenshot] == alternate)
precondition(!model.shortcuts.assign(KeyChord(code: 0, mods: 0), to: .screenshot))
model.shortcuts.assign(ShortcutAction.screenshot.original, to: .screenshot)
var picked = ClipPickerList()
picked.filter(["项目 A", "项目 B"], query: "项目", keepSelection: false)
picked.move(by: 1)
picked.filter(["新项目", "项目 B"], query: "项目", keepSelection: true)
precondition(picked.selected == "项目 B")
for wire in AIWire.allCases {
    var channel = AIChannel()
    channel.wire = wire
    channel.base = "http://localhost:8888/v1"
    channel.model = "example"
    let request = try channel.request(text: "test", key: nil)
    precondition(request.url?.path == "/v1/" + wire.route)
}
let routes: [(String, ToolCommand)] = [("录屏", .record), ("jpg", .convert), ("Md", .read), ("OCR", .ocr), ("去重", .tidy), ("收集", .shelf), ("ccswitch", .channels), ("快捷键", .setup), ("标注", .annotate)]
for (q, cmd) in routes { precondition(ToolCommand.matching(q).contains(cmd)) }
precondition(Set(ToolCommand.allCases.map(\.page)) == Set(Page.allCases))
model.show = { model.page = $0 }
var pickedFromSearch = false
model.pickHistory = { _ in pickedFromSearch = true }
model.openCommands()
ToolCommand.history.run(in: model)
precondition(pickedFromSearch && !model.commandOpen)
for command in [ToolCommand.record, .read, .tidy, .createFile, .shelf, .convert] {
    model.openCommands()
    command.run(in: model)
    precondition(!model.commandOpen && model.page == command.page)
}
let unique = try TextOperation.unique.apply(to: "一\r\n二\r\n一")
let tidy = try TextOperation.trim.apply(to: " A  \n\n B ")
let json = try TextOperation.json.apply(to: "{\"b\":1,\"a\":2}")
precondition(unique == "一\n二" && tidy == " A  \n B " && json.contains("\"a\""))
model.textTools.source = "{"
model.textTools.mode = .json
model.textTools.process()
precondition(model.textTools.error != nil && model.textTools.result == nil)
for type in Template.allCases {
    let file = scratch.appendingPathComponent("文 档." + type.rawValue)
    try type.write(to: file)
    do { try type.write(to: file); fatalError("overwritten") } catch {}
}
let md = scratch.appendingPathComponent("文 档.md")
model.reader.open(md)
for _ in 0..<100 where model.reader.working { drain(0.04) }
precondition(model.reader.document?.headings.first?.name == "标题")
model.shelf.add([md, scratch, md])
model.shelf.copyFiles(to: board)
precondition(model.shelf.entries.count == 2 && board.pasteboardItems?.count == 2)
model.shelf.clear()
precondition(FileManager.default.fileExists(atPath: md.path))
model.history = History()
model.page = .home
let screen = NSWindow(contentRect: CGRect(x: -2000, y: -2000, width: 940, height: 618), styleMask: .borderless, backing: .buffered, defer: false)
let view = NSHostingView(rootView: Panel(model: model))
screen.contentView = view
view.frame = CGRect(x: 0, y: 0, width: 940, height: 618)
screen.orderBack(nil)
for page in Page.allCases {
    model.page = page; drain()
    view.layoutSubtreeIfNeeded()
    precondition(view.fittingSize.width <= 940.5, "layout width: \(page)")
    precondition(view.fittingSize.height <= 619, "layout height: \(page) \(view.fittingSize.height)")
}
view.frame = CGRect(x: 0, y: 0, width: 810, height: 555)
app.appearance = NSAppearance(named: .darkAqua)
for page in Page.allCases {
    model.page = page
    drain()
    view.layoutSubtreeIfNeeded()
    precondition(view.fittingSize.width <= 811, "compact layout width: \(page)")
}
model.openCommands()
drain()
model.commandOpen = false
app.appearance = NSAppearance(named: .aqua)
view.frame = CGRect(x: 0, y: 0, width: 940, height: 618)
model.page = .home
drain()
view.layoutSubtreeIfNeeded()
if let previewURL {
    let rect = view.bounds
    let rep = view.bitmapImageRepForCachingDisplay(in: rect)!
    view.cacheDisplay(in: rect, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: previewURL)
    model.page = .shots
    guard let img = model.annotation.image else { fatalError("Missing practice image") }
    model.annotation.undo()
    let scale = CGFloat(img.width) / 760
    model.annotation.add(ImageMark(tool: .cover, color: .red, start: CGPoint(x: 126*scale, y: 114*scale), end: CGPoint(x: 370*scale, y: 145*scale), width: 4))
    model.annotation.add(ImageMark(tool: .arrow, color: .red, start: CGPoint(x: 424*scale,y: 210*scale), end: CGPoint(x: 314*scale,y: 240*scale), width: 5*scale))
    drain()
    view.layoutSubtreeIfNeeded()
    view.cacheDisplay(in: rect, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: previewURL.deletingLastPathComponent().appendingPathComponent("标注预览.png"))

}
screen.orderOut(nil)
try checkTypedClipboard(in: scratch)
try checkClipboardPolish(in: scratch)
try checkRecentCaptures(in: scratch)
try checkClipPreview(in: scratch)
try dualExportChecks(scratch: scratch)
try checkShelfCollections(in: scratch)
try checkShelfOCRRetry(in: scratch)
try checkBatchScheduling(in: scratch)
try checkFileOrganizer(in: scratch)
try checkAIResources(in: scratch)
try checkCLIProfileExport(in: scratch)
try checkCaptureInteractions(model)
try checkAIChannelFlows(in: scratch)
try checkAIModelDiscovery()
try checkAIWorkspace(in: scratch)
try checkAIUsage(in: scratch)
try checkLocalTextTools()
checkQuickCalculation(model)
try checkFileWorkflows(in: scratch)
try checkQuickCapture(in: scratch)
try checkCaptureToolbar(scratch)
checkCaptureTargets()
try checkLiveScrolling()
try checkShortcutPlan()
try checkToday(scratch)
try checkFinderAndFrozenCapture()
try checkNavigationAndText(in: scratch)
try checkGuideAndTemplates(in: scratch)
try checkUtilityFlows(model)
try checkSmartTools(in:scratch)
try checkClipImageBatch(in:scratch)
try checkRoutines(in:scratch)
try checkAIExpansion(in:scratch)
try checkMeetingTools(in:scratch)
print("PASS: \(Page.allCases.count) screens, onboarding and search, hotkey recovery, clipboard and annotation interactions, OCR, AI channels, file workflows, PDF links and lossless JSON formatting")
