import AppKit
import Carbon

func checkShortcutPlan() throws {
    let suite = "Glide.Tests.Keys." + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let initial = ShortcutSettings(preferences:prefs)
    precondition(initial.enabled == [.screenshot,.history,.tasks])
    precondition(initial.title(.screenshot) == "⇧⌘X" && initial.title(.history) == "⇧⌘V" && initial.title(.tasks) == "⇧⌘L")
    precondition(initial.hint(.jot) == nil && initial.menuTitle(.jot) == "随手记")
    precondition(initial.keys.values.allSatisfy { $0.mods == UInt32(cmdKey | shiftKey) })
    precondition(Set(initial.keys.values).count == ShortcutAction.allCases.count)
    precondition(initial.setEnabled(false,for:.tasks))
    precondition(initial.setEnabled(false,for:.screenshot))
    precondition(initial.setEnabled(false,for:.history))
    precondition(ShortcutSettings(preferences:prefs).enabled.isEmpty)
    let custom = KeyChord(code:UInt32(kVK_ANSI_Semicolon),mods:UInt32(cmdKey))
    prefs.removePersistentDomain(forName:suite)
    prefs.set(true,forKey:"didFinishGuide")
    prefs.set(try JSONEncoder().encode(["1":custom]),forKey:"globalKeys")
    let old = ShortcutSettings(preferences:prefs)
    precondition(old.enabled == ShortcutAction.legacy && old.title(.history) == "⌘;")
    precondition(old.title(.screenshot) == "⌃⌥S" && old.title(.jot) == "⌃⌥N")
    let oldExport = try JSONSerialization.data(withJSONObject:[
        "version":1,"shortcuts":["1":["code":41,"mods":256]],"pinned":[],"annotate":true,"autoPaste":false])
    let v1 = try JSONDecoder().decode(PortableSettings.self,from:oldExport)
    let v1Keys = try v1.plannedKeys(current:initial.keys)
    let v1Enabled = try v1.plannedEnabled()
    precondition(v1Keys[.history] == custom && v1Enabled == ShortcutAction.legacy)
    precondition(old.applyPreview() && old.enabled == ShortcutAction.core)
    precondition(old.keys[.jot] == ShortcutAction.jot.original)
    let after = ShortcutSettings(preferences:prefs)
    precondition(after.enabled == ShortcutAction.core && after.keys == old.keys)
    precondition(!after.assign(ShortcutAction.history.original,to:.jot) && !after.enabled.contains(.jot))
    after.setAvoidConflicts(true)
    precondition(after.suspended(.tasks,chord:ShortcutAction.tasks.original,in:"com.apple.Notes"))
    precondition(!after.suspended(.tasks,chord:custom,in:"com.apple.Notes"))
    precondition(!after.suspended(.history,chord:ShortcutAction.history.original,in:"com.apple.Notes"))
    precondition(after.suspended(.screenshot,chord:ShortcutAction.screenshot.original,in:"com.microsoft.VSCode"))
    after.setPause(app:"org.example.test",action:.history,enabled:true)
    let restored = ShortcutSettings(preferences:prefs)
    precondition(restored.avoidConflicts && restored.suspended(.history,chord:custom,in:"org.example.test"))
    precondition(!restored.suspended(.history,chord:custom,in:"org.example.other"))
    print("PASS: X V L first launch, optional switches, legacy IDs and settings, conflicts and scoped pauses")
}

func checkTaskKeys(_ delegate:AppDelegate) {
    let book = delegate.model.today
    let today = Date()
    let other = TodayBook.parse("2000-01-01")!
    precondition(book.write("另一日",on:other,note:false))
    precondition(book.write("笔记",on:today,note:true))
    book.select(other)
    delegate.tasks()
    drain(0.18)
    guard let window = delegate.utilities.taskWindow, let state = delegate.utilities.activeTasks,
          let field = window.firstResponder as? NSTextView else { preconditionFailure("待办输入框未获得焦点") }
    precondition(window.isVisible && !delegate.window.isVisible && state.rows.isEmpty)
    func event(_ code:Int,_ repeatKey:Bool=false) -> NSEvent {
        NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,
                         context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:repeatKey,keyCode:UInt16(code))!
    }
    let replace = NSRange(location:NSNotFound,length:0)
    field.setMarkedText("bei",selectedRange:NSRange(location:3,length:0),replacementRange:replace)
    precondition(field.hasMarkedText())
    for code in [kVK_Return,kVK_UpArrow,kVK_DownArrow,kVK_Space,kVK_Escape] {
        precondition(!state.handle(event(code),editor:field,close:{ preconditionFailure() }))
    }
    field.insertText("北京 周末",replacementRange:replace)
    precondition(!state.handle(event(kVK_Space),editor:field,close:{}))
    window.sendEvent(event(kVK_Return)); drain()
    precondition(state.rows.map(\.text) == ["北京 周末"] && field.string.isEmpty && book.date == other)
    field.insertText("再记一件",replacementRange:replace)
    window.sendEvent(event(kVK_Return)); drain()
    window.sendEvent(event(kVK_DownArrow))
    precondition(state.current?.text == "北京 周末")
    window.sendEvent(event(kVK_Space)); drain()
    window.sendEvent(event(kVK_Space,true))
    precondition(state.current?.done == true && book.items.first(where:{$0.id == state.selected})?.done == true)
    window.sendEvent(event(kVK_Space))
    precondition(state.current?.done == false)
    window.sendEvent(event(kVK_UpArrow))
    precondition(state.current?.text == "再记一件")
    field.insertText("待续",replacementRange:replace); drain()
    window.sendEvent(event(kVK_Escape)); drain()
    precondition(!delegate.utilities.visible)
    delegate.tasks(); drain()
    precondition(delegate.utilities.activeTasks?.draft == "待续")
    delegate.tasks()
    precondition(!delegate.utilities.visible)
    print("PASS: native task panel, focus, marked text, return, spaces, navigation, undo completion, draft and calendar isolation")
}
