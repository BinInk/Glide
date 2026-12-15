import AppKit
import Carbon

func checkNavigationAndText(in scratch: URL) throws {
    for (query, command) in [("标注", ToolCommand.annotate), ("提取文字", .ocr), ("识字", .ocr), ("pdf", .read), ("格式化 JSON", .jsonPretty)] {
        precondition(ToolCommand.matching(query).first == command, "First search result for " + query)
    }

    let huge = "123456789012345678901234567890123456789012345"
    let input = "{\"id\":" + huge + ",\"label\":\"a,b}\\\"c\",\"values\":[2e+999,-0.00,{\"同名\":true,\"同名\":null}]}"
    let output = try TextOperation.json.apply(to: input)
    precondition(output.contains(huge) && output.contains("2e+999") && output.contains("-0.00"))
    precondition(output.contains("a,b}\\\"c") && output.components(separatedBy: "同名").count == 3)
    let again = try TextOperation.json.apply(to: output)
    precondition(again == output)
    for invalid in ["{\"a\":}", "[1,]", "[01]", "true false", "1.", "1e+", "\"\\u00XX\"", "[1 2]"] {
        do { _ = try TextOperation.json.apply(to: invalid); preconditionFailure("Accepted invalid JSON") }
        catch { precondition(error.localizedDescription.contains("行")) }
    }
    let sorted = try TextOperation.sort.apply(to: "b\r\na\r\n")
    let cleaned = try TextOperation.trim.apply(to: "  x\n \n    y\n")
    precondition(sorted == "a\nb\n" && cleaned == "  x\n    y\n")

    let firstName = Template.md.suggestedName(in: scratch)
    try Template.md.write(to: scratch.appendingPathComponent(firstName))
    precondition(Template.md.suggestedName(in: scratch) == "未命名 2.md")

    let suite = "MacKit.Navigation." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let board = NSPasteboard.withUniqueName()
    defer { prefs.removePersistentDomain(forName: suite); board.releaseGlobally() }
    let bench = Workbench(board: board, preferences: prefs, recorder: ScreenRecorder(draftFolder: scratch.appendingPathComponent("guide-recordings")))
    let shortcuts = bench.shortcuts
    let flags = UInt32(controlKey | optionKey | shiftKey | cmdKey)
    // Isolate every action from an already-running app, including the shelf.
    let isolatedCodes = [kVK_F10, kVK_F11, kVK_F13, kVK_F15, kVK_F12, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9]
    precondition(isolatedCodes.count == ShortcutAction.allCases.count, "Every action needs an isolated test shortcut")
    for (action, code) in zip(ShortcutAction.allCases, isolatedCodes) {
        precondition(shortcuts.assign(KeyChord(code: UInt32(code), mods: flags), to: action))
    }
    // Reserve a saved chord before launching, like an older copy still running.
    let saved = shortcuts.keys[.screenshot]!
    var outside: EventHotKeyRef?
    let owner = EventHotKeyID(signature: 0x54455354, id: 90)
    precondition(RegisterEventHotKey(saved.code, saved.mods, owner, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &outside) == noErr)
    defer { if let outside { UnregisterEventHotKey(outside) } }
    prefs.set(1, forKey: "guideProgress")
    let delegate = AppDelegate(model: bench)
    delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    defer {
        delegate.window.orderOut(nil)
        delegate.annotationWindow?.orderOut(nil)
        delegate.item.menu = nil
        NSStatusBar.system.removeStatusItem(delegate.item)
    }
    precondition(bench.page == .setup && bench.guideStep == 1 && delegate.window.isVisible)
    precondition(shortcuts.unavailable.contains(.screenshot))
    UnregisterEventHotKey(outside!)
    outside = nil
    shortcuts.retryUnavailable()
    precondition(shortcuts.unavailable.isEmpty && bench.shortcutsUnavailable.isEmpty)
    let taken = KeyChord(code: UInt32(kVK_F16), mods: flags)
    precondition(RegisterEventHotKey(taken.code, flags, owner, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &outside) == noErr)
    precondition(!shortcuts.assign(taken, to: .screenshot) && shortcuts.keys[.screenshot] == saved)
    var probe: EventHotKeyRef?
    precondition(RegisterEventHotKey(saved.code, flags, owner, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &probe) != noErr)
    let taskKey = shortcuts.keys[.tasks]!
    shortcuts.setPause(app:"local.keys.test",action:.tasks,enabled:true)
    shortcuts.foregroundChanged("local.keys.test")
    precondition(RegisterEventHotKey(taskKey.code,flags,owner,GetApplicationEventTarget(),UInt32(kEventHotKeyExclusive),&probe) == noErr)
    UnregisterEventHotKey(probe!)
    shortcuts.foregroundChanged(nil)
    precondition(RegisterEventHotKey(taskKey.code,flags,owner,GetApplicationEventTarget(),UInt32(kEventHotKeyExclusive),&probe) != noErr)
    precondition(shortcuts.setEnabled(false,for:.tasks))
    shortcuts.retryUnavailable()
    precondition(RegisterEventHotKey(taskKey.code,flags,owner,GetApplicationEventTarget(),UInt32(kEventHotKeyExclusive),&probe) == noErr)
    precondition(!shortcuts.setEnabled(true,for:.tasks) && shortcuts.hint(.tasks) == nil)
    UnregisterEventHotKey(probe!)
    precondition(shortcuts.setEnabled(true,for:.tasks))
    var receipt = ""
    bench.notify = { receipt = $0 }
    let fixture = AnnotationPractice.image()!
    precondition(bench.annotation.load(fixture))
    let png = try bench.annotation.png()
    bench.finishCapture(png, mode: .copy, wasVisible: false)
    precondition(board.data(forType: .png) == png && receipt.contains("截图已复制"))
    receipt = ""
    bench.busy = true
    bench.finishCapture(png, mode: .recognize, wasVisible: false)
    let deadline = Date().addingTimeInterval(20)
    while bench.busy && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    precondition(board.string(forType: .string)?.contains("example") == true && !receipt.isEmpty)
    bench.guideStep = 2
    bench.openPractice()
    precondition(bench.page == .shots)
    bench.returnAfterAnnotation()
    precondition(bench.page == .setup && bench.guideStep == 2)
    bench.finishGuide()
    precondition(bench.page == .home && prefs.object(forKey: "guideProgress") == nil)
    board.clearContents()
    board.setString("选中的示例",forType:.string)
    var serviceError: NSString?
    delegate.prepareSelectedText(board,userData:"摘要",error:&serviceError)
    precondition(serviceError == nil && bench.page == .channels && bench.channels.prompt.contains("选中的示例") && !bench.channels.working)
    delegate.presentAnnotation()
    precondition(delegate.annotationWindow?.isVisible == true)
    let editingPage = bench.page
    _ = delegate.applicationShouldHandleReopen(NSApp,hasVisibleWindows:true)
    precondition(delegate.annotationWindow?.isVisible == true && bench.page == editingPage,
                 "再次打开应用不应隐藏正在使用的标注窗口")
    delegate.settings()
    precondition(delegate.annotationWindow?.isVisible == false && bench.page == .setup)
    delegate.show(.text)
    _ = delegate.applicationShouldHandleReopen(NSApp,hasVisibleWindows:true)
    precondition(bench.page == .text,"再次打开应用应保留当前工具页面")
    let fileMenu = NSApp.mainMenu!.items.first(where:{ $0.title == "文件" })!.submenu!
    let close = fileMenu.items.first(where:{ $0.keyEquivalent == "w" })!
    precondition(close.action == #selector(NSWindow.performClose(_:)) && close.keyEquivalentModifierMask == .command)
    delegate.window.performClose(nil)
    precondition(!delegate.window.isVisible && shortcuts.unavailable.isEmpty)
    checkTaskKeys(delegate)
    delegate.jot()
    precondition(delegate.utilities.visible && !delegate.window.isVisible)
    delegate.jot()
    precondition(!delegate.utilities.visible)
    delegate.commands()
    precondition(bench.floatingSearch && bench.commandOpen && delegate.utilities.visible && !delegate.window.isVisible)
    bench.commandOpen = false
    precondition(!bench.floatingSearch && !delegate.utilities.visible)
    print("PASS: standard Cmd-W menu, utility windows and standalone search without opening workbench")
    bench.busy = true
    _ = delegate.applicationShouldHandleReopen(NSApp,hasVisibleWindows:false)
    precondition(!delegate.window.isVisible && bench.page == .text,
                 "截图期间再次打开应用不应弹出工作台遮挡选区")
    bench.busy = false
}
