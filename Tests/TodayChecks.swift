import AppKit
import Carbon

func checkToday(_ scratch:URL) throws {
    let suite = "Glide.Tests.Today."+UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let book = TodayBook(preferences:prefs)
    let a = TodayBook.parse("2024-02-29")!, b = TodayBook.parse("2024-03-01")!
    let days = TodayBook.month(a)
    precondition(days.count == 35 && TodayBook.day(days.first!) == "2024-01-29" && TodayBook.day(days.last!) == "2024-03-03")
    precondition(!book.write("  \n ",on:a,note:false))
    precondition(book.write("准备周报",on:a,note:false))
    let task = book.visible.first!
    precondition(book.write("检查新版本\n下午 3 点",on:b,note:true) && book.visible.count == 1)
    book.unfinished = true
    precondition(book.visible == [task])
    book.toggle(task)
    precondition(book.visible.isEmpty)
    book.select(a); precondition(book.visible.first?.done == true)
    precondition(book.write("整理周报",on:b,note:false,editing:task.id))
    precondition(book.visible.count == 2 && book.visible.last?.done == true)
    let note = book.visible.first!
    book.remove(note); precondition(book.visible.count == 1)
    book.undoRemoval(); precondition(book.visible.first == note)
    let f = scratch.appendingPathComponent("常用文件测试.md")
    try Data("一".utf8).write(to:f)
    precondition(book.pin([f,f]) && book.files.count == 1)
    let reopened = TodayBook(preferences:prefs)
    reopened.select(b)
    precondition(reopened.visible == book.visible && reopened.files.first?.stillAtPath == true)
    try Data("二".utf8).write(to:f,options:.atomic)
    precondition(!reopened.files[0].stillAtPath)
    reopened.unpin(reopened.files[0])
    precondition(reopened.files.isEmpty && FileManager.default.fileExists(atPath:f.path))
    precondition(ToolCommand.matching("todo").contains(.jot) && ShortcutAction.jot.original.title == "⌃⌥N")
    print("PASS: today local dates, leap day, tasks, notes, move/edit, completion, undo, restart, file pins and replacement detection")
}
