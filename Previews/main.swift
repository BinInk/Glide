import AppKit
import SwiftUI
import ImageIO

let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let suite = "MacKit.Glide.Previews." + UUID().uuidString
let prefs = UserDefaults(suiteName: suite)!
let board = NSPasteboard.withUniqueName()
defer { prefs.removePersistentDomain(forName: suite); board.releaseGlobally() }

func settle(_ delay: Double = 0.18) { RunLoop.main.run(until: Date().addingTimeInterval(delay)) }
func requireLayout(_ window: NSWindow, _ label: String) {
    guard let view = window.contentView else { fatalError("Missing " + label + " content") }
    view.layoutSubtreeIfNeeded()
    precondition(view.fittingSize.width <= view.bounds.width + 1, "\(label): \(view.fittingSize.width) > \(view.bounds.width) pt")
}

struct RenderedStats { let average: Double; let contrastingSamples: Int }

func render(_ window: NSWindow, label: String, theme: String) throws -> RenderedStats {
    let view = window.contentView!
    settle()
    view.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    let bounds = view.bounds
    let rep = view.bitmapImageRepForCachingDisplay(in: bounds)!
    // Cache this window's own native view tree. The user's screen and windows are never read.
    view.cacheDisplay(in: bounds, to: rep)
    let input = rep.cgImage!
    let context = CGContext(data: nil, width: input.width, height: input.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let fill = theme == "深色" ? CGFloat(0.105) : CGFloat(0.97)
    context.setFillColor(red: fill, green: fill, blue: fill, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: input.width, height: input.height))
    context.draw(input, in: CGRect(x: 0, y: 0, width: input.width, height: input.height))
    let rgb = context.data!.assumingMemoryBound(to: UInt8.self)
    var luminances: [Double] = []
    for y in stride(from: 0, to: input.height, by: 5) {
        for x in stride(from: 0, to: input.width, by: 5) {
            let i = context.bytesPerRow * y + 4 * x
            luminances.append(0.2126 * Double(rgb[i]) + 0.7152 * Double(rgb[i + 1]) + 0.0722 * Double(rgb[i + 2]))
        }
    }
    let mean = luminances.reduce(0, +) / Double(luminances.count)
    let contrast = luminances.reduce(0) { $0 + (abs($1 - mean) > 45 ? 1 : 0) }
    precondition(contrast > luminances.count / 120, "Empty or nearly blank \(label) \(theme)")
    let file = output.appendingPathComponent("Glide-" + label + "-" + theme + ".png")
    let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: file, options: .atomic)
    print("PASS  \(file.lastPathComponent)  \(input.width) × \(input.height) px  mean \(Int(mean))  contrast \(contrast)")
    return RenderedStats(average: mean, contrastingSamples: contrast)
}

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let image = PreviewFixture.documentImage()
try checkBrandCompatibility(root: root, scratch: scratch, board: board, png: image)
let model = Workbench(board: board, preferences: prefs,
    recorder: ScreenRecorder(draftFolder: scratch.appendingPathComponent("演示录制草稿")),
    clipboardStore: scratch.appendingPathComponent("演示剪贴板.sqlite3"))
try PreviewFixture.load(model, image: image, scratch: scratch)
if ProcessInfo.processInfo.environment["GLIDE_CAPTURE_PREVIEWS"] == "1" {
    let sampleDate = TodayBook.parse("2026-12-13")!
    model.today.write("补充水和干粮",on:TodayBook.parse("2026-12-15")!,note:false)
    model.today.write("周末骑行，东岸码头集合。",on:sampleDate,note:true)
    model.today.write("核对山地路线的补给点",on:sampleDate,note:false)
    model.today.write("整理骑行照片",on:sampleDate,note:false)
    model.today.toggle(model.today.visible[0])
    let size = CGSize(width:850,height:616)
    let region = ScreenRegion(displayID:0,localRect:CGRect(x:65,y:152,width:720,height:400))
    let window = NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
    window.setFrameOrigin(CGPoint(x:-5000,y:-5000))
    func capture<V: View>(_ view: V, label: String, name: String, dimensions: CGSize) throws {
        window.contentView = NSHostingView(rootView:view.tint(GlideStyle.accent))
        window.setContentSize(dimensions)
        window.orderFront(nil)
        settle()
        requireLayout(window,label)
        _ = try render(window,label:label,theme:name)
        window.orderOut(nil)
    }
    for (name,theme) in [("浅色",NSAppearance.Name.aqua),("深色",NSAppearance.Name.darkAqua)] {
        window.appearance = NSAppearance(named:theme)
        app.appearance = window.appearance
        try capture(Panel(model:model),label:"工作台",name:name,dimensions:CGSize(width:940,height:618))
        try capture(Panel(model:model),label:"窄窗工作台",name:name,dimensions:CGSize(width:810,height:555))
        let tasks = TaskListState(model.today,now:{ sampleDate })
        try capture(TaskListView(state:tasks,book:model.today,close:{}).frame(width:510,height:340).background(GlideStyle.sidebar),label:"待办清单",name:name,dimensions:CGSize(width:510,height:340))
        try capture(SetupPanel(model:model,shortcuts:model.shortcuts),label:"全局快捷键",name:name,dimensions:CGSize(width:644,height:574))
        try capture(JotForm(draft:JotDraft(nil,on:sampleDate),book:model.today,close:{},saved:{}).frame(width:490,height:210).background(GlideStyle.sidebar),label:"随手记",name:name,dimensions:CGSize(width:490,height:210))
        try renderWindowSelection(window,png:image,theme:name)
        try capture(scrollDemo(image),label:"滚动预览",name:name,dimensions:CGSize(width:762,height:476))
        try capture(CaptureModeHeader(mode:.screenshot,choose:{_ in}).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color.gray.opacity(0.45)),label:"框选",name:name,dimensions:CGSize(width:530,height:88))
        try capture(QuickCaptureView(bench:model,model:model.annotation,region:region,size:size,close:{},change:{_ in}),label:"原位标注",name:name,dimensions:size)
        let editor = AnnotationPanel(model:model.annotation,capture:{},board:board)
        try capture(editor,label:"标注",name:name,dimensions:CGSize(width:844,height:594))
        try capture(editor,label:"窄窗标注",name:name,dimensions:CGSize(width:500,height:393))
    }
    prefs.removePersistentDomain(forName:suite)
    board.releaseGlobally()
    exit(0)
}
PreviewFixture.prepareAI(model)
let controller = AppDelegate(model: model)
model.meetings.text = "今天讨论了周末骑行的集合时间和路线。大家决定从东岸码头北门出发，沿滨江步道向南骑行。\n周六 07:30 集合，07:45 出发。经过木桥时请下车推行。\n待办：小林周五前把最终路线发到群里。\n待办：小周确认海湾公园的饮水点。"
model.meetings.display = .highlights
let routines = model.routines
routines.workspace.name = "写作与调研"
routines.workspace.aiModel = model.channels.activeOptionID
routines.workspace.focusMinutes = 25
routines.workspace.add(try RoutineTarget.web("https://example.org/notes"))
let notebook = scratch.appendingPathComponent("骑行笔记")
try FileManager.default.createDirectory(at:notebook,withIntermediateDirectories:true)
try model.meetings.text.write(to:notebook.appendingPathComponent("周末骑行.md"),atomically:true,encoding:.utf8)
routines.workspace.add(try RoutineTarget.local(notebook,kind:.directory))
routines.loadRecipe(RoutineRecipe.examples[0])
routines.text = "东岸码头\n  木桥\n木桥\n\n海湾公园"
routines.run()
model.channels.comparison.prompt = "请把周末的集合时间和路线整理成一条简短通知。"
model.channels.comparison.selection = Array(model.channels.links.prefix(2)).map(\.id)
model.channels.knowledge.select(notebook)
model.channels.knowledge.query = "骑行"
model.channels.knowledge.search()
let selectionBar = SelectionBar(bench:model,snapshot:try SelectionSnapshot("周末骑行的路线已经确认，请在东岸码头集合。"))

let empty = Workbench(board:board,preferences: UserDefaults(suiteName: suite + ".empty")!,
    recorder:ScreenRecorder(draftFolder:scratch.appendingPathComponent("empty-drafts")),
    clipboardStore:scratch.appendingPathComponent("empty.sqlite3"))
empty.page = .channels
let editorModel = AIChannelsModel(preferences:UserDefaults(suiteName:suite + ".editor")!,board:board)
editorModel.beginAdding(.ollama)
editorModel.draft.model = "qwen3:8b"
editorModel.extraModelIDs = ["gpt-oss:20b","gemma3:12b"]
editorModel.draftAlias = "本地写作"
let home = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
home.title = "Glide"
home.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
home.contentView = NSHostingView(rootView: Panel(model: model))
var pairs = [String: [RenderedStats]]()
for (name, appearanceName) in [("浅色", NSAppearance.Name.aqua), ("深色", NSAppearance.Name.darkAqua)] {
    let appearance = NSAppearance(named: appearanceName)!
    app.appearance = appearance
    home.appearance = appearance
    home.center()
    home.makeKeyAndOrderFront(nil)
    for size in [CGSize(width: 810, height: 555), CGSize(width: 1040, height: 700)] {
        home.setContentSize(size); settle(); requireLayout(home, "工作台 \(size.width) pt")
    }
    home.setContentSize(CGSize(width: 940, height: 618)); settle(); requireLayout(home, "工作台 940 pt")
    pairs["工作台", default: []].append(try render(home, label: "工作台", theme: name))
    for (label,query) in [("快速换算","1.5 GiB 转 MiB"),("切换模型","ai 本地"),("全局搜索","木桥")] {
        model.openCommands()
        model.commandQuery = query
        if label == "全局搜索" { settle(0.65) }
        settle()
        requireLayout(home,label)
        pairs[label,default:[]].append(try render(home,label:label,theme:name))
        model.commandOpen = false
        model.commandQuery = ""
        settle()
    }
    for (label,section) in [("模型管理",AISection.providers),("写作",.writing),("模型对比",.compare),("知识库",.knowledge),("用量",.usage),("客户端",.clients),("时间戳",.providers)] {
        model.channels.section = section
        model.page = label == "时间戳" ? .text : .channels
        home.setContentSize(CGSize(width:810,height:555)); settle(); requireLayout(home,label+" compact")
        home.setContentSize(CGSize(width:940,height:618)); settle(); requireLayout(home,label+" normal")
        pairs[label,default:[]].append(try render(home,label:label,theme:name))
    }
    for (label,section) in [("工作空间",RoutineSection.workspace),("目录整理",.organize),("快捷指令",.recipes),("会议记录",.workspace)] {
        routines.section = section; model.page = label == "会议记录" ? .meetings : .routines
        home.setContentSize(CGSize(width:810,height:555)); settle(); requireLayout(home,label+" compact")
        home.setContentSize(CGSize(width:940,height:618)); settle(); requireLayout(home,label+" normal")
        pairs[label,default:[]].append(try render(home,label:label,theme:name))
    }
    model.page = .home
    model.openQuickContent(ClipRecord.text("POST /v1/report    401 Unauthorized\n\nAuthorization: Bearer demo_test_4a92\nemail = lin@example.com\nphone = 13800000000\n\n错误信息：当前账号无导出权限。")!)
    settle(0.45)
    let deskWindow = app.windows.first { $0.title == "内容快选" && $0.isVisible }!
    deskWindow.appearance = appearance; requireLayout(deskWindow,"内容快选")
    pairs["内容快选",default:[]].append(try render(deskWindow,label:"内容快选",theme:name))
    model.content.close()
    model.uploads.present(model); settle()
    let uploads = app.windows.first { $0.title == "上传助手" && $0.isVisible }!
    uploads.appearance = appearance; requireLayout(uploads,"上传助手")
    pairs["上传助手",default:[]].append(try render(uploads,label:"上传助手",theme:name))
    model.uploads.close()
    let batchClips = [("周末路线",image),("工作坊日程",AnnotationPractice.image()!)].map {
        ClipRecord(kind:.image,plain:nil,formats:[NSPasteboard.PasteboardType.png.rawValue:$0.1],title:$0.0)
    }
    model.clipBatch.present(batchClips)
    let batchWindow = app.windows.first { $0.title == "多图处理" && $0.isVisible }!
    batchWindow.appearance = appearance
    settle(0.55); requireLayout(batchWindow,"多图处理")
    precondition(model.clipBatch.rows.count == 2)
    pairs["多图处理",default:[]].append(try render(batchWindow,label:"多图处理",theme:name))
    batchWindow.close()
    let bar = NSWindow(contentRect:CGRect(x:0,y:0,width:475,height:96),styleMask:[.borderless],backing:.buffered,defer:false)
    bar.appearance = appearance
    bar.contentView = NSHostingView(rootView:SelectionBarView(controller:selectionBar).frame(width:475,height:96).tint(GlideStyle.accent))
    bar.orderFront(nil); settle()
    pairs["划词工具栏",default:[]].append(try render(bar,label:"划词工具栏",theme:name))
    let local = SelectionBar(bench:model,snapshot:try SelectionSnapshot("Meet at the east pier at eight on Saturday morning."))
    var translated = LocalTranslation(local.snapshot!.text,from:.en,to:.zh)
    translated.step = .result("周六早上八点在东岸码头集合。")
    local.showTranslation(translated)
    bar.setContentSize(CGSize(width:475,height:translated.cardHeight+56))
    bar.contentView = NSHostingView(rootView:SelectionBarView(controller:local).frame(width:475,height:translated.cardHeight+56).tint(GlideStyle.accent))
    settle(); requireLayout(bar,"本机翻译")
    pairs["本机翻译",default:[]].append(try render(bar,label:"本机翻译",theme:name))
    bar.orderOut(nil)
    home.contentView = NSHostingView(rootView:Panel(model:model))
    home.makeKeyAndOrderFront(nil); settle()
    home.contentView = NSHostingView(rootView:Panel(model:empty))
    home.setContentSize(CGSize(width:810,height:555)); settle(); requireLayout(home,"服务商 compact")
    home.setContentSize(CGSize(width:940,height:618)); settle(); requireLayout(home,"服务商")
    pairs["选择服务商",default:[]].append(try render(home,label:"选择服务商",theme:name))
    home.contentView = NSHostingView(rootView:Panel(model:model))
    home.orderOut(nil)
    let setup = NSWindow(contentRect:CGRect(x:0,y:0,width:510,height:490),styleMask:[.titled],backing:.buffered,defer:false)
    setup.appearance = appearance
    let hosted = NSHostingView(rootView:AIChannelEditor(model:editorModel).tint(GlideStyle.accent))
    setup.contentView = hosted
    setup.setContentSize(hosted.fittingSize)
    setup.center(); setup.makeKeyAndOrderFront(nil); settle()
    requireLayout(setup,"渠道编辑")
    pairs["渠道编辑",default:[]].append(try render(setup,label:"渠道编辑",theme:name))
    setup.orderOut(nil)
    controller.presentAnnotation()
    let editor = controller.annotationWindow!
    editor.appearance = appearance
    let original = editor.contentView!.bounds.size
    editor.setContentSize(CGSize(width: 500, height: max(310, original.height)))
    settle(); requireLayout(editor, "标注 500 pt")
    model.annotation.setDualFolder(try CaptureSaveFolder(scratch))
    settle(); requireLayout(editor, "标注 500 pt · 记住目录")
    model.annotation.setDualFolder(nil)
    editor.setContentSize(original)
    settle(); requireLayout(editor, "标注 \(original.width) pt")
    pairs["标注", default: []].append(try render(editor, label: "标注", theme: name))
    editor.orderOut(nil)

    controller.clipboardPicker.present(returnTo: .current)
    settle(0.38)
    guard let picker = app.windows.first(where: { $0.isVisible && $0.title == "剪贴板历史" }) else { fatalError("Quick picker was not visible") }
    picker.appearance = appearance
    settle(0.35)
    requireLayout(picker, "剪贴板 \(picker.contentView!.bounds.width) pt")
    pairs["剪贴板", default: []].append(try render(picker, label: "剪贴板", theme: name))
    controller.clipboardPicker.togglePreview()
    settle(0.4)
    requireLayout(picker, "剪贴板预览")
    pairs["快选预览", default: []].append(try render(picker, label: "快选预览", theme: name))
    func searchField(_ view: NSView) -> NSSearchField? {
        if let search = view as? NSSearchField { return search }
        for subview in view.subviews {
            if let search = searchField(subview) { return search }
        }
        return nil
    }
    let field = searchField(picker.contentView!)!
    field.stringValue = "木桥"
    controller.clipboardPicker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    settle(0.18)
    pairs["查找文字", default: []].append(try render(picker, label: "查找文字", theme: name))
    controller.clipboardPicker.present(returnTo: .current)
    settle(0.12)
}
for (label, pair) in pairs {
    precondition(pair.count == 2 && pair[0].average - pair[1].average > 18, "Light and dark \(label) were not visibly distinct")
}
print("PASS  \(pairs.count * 2) native window contents, compact and regular layout, both macOS appearances")
