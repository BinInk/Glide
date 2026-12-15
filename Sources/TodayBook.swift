import AppKit
import SwiftUI

/// Calendar days are local civil dates, not midnight timestamps. Travelling
/// across a time zone must not move a task to a different day.
struct DayItem: Codable, Identifiable, Equatable {
    let id: UUID
    var day: String
    var text: String
    var isNote: Bool
    var done = false
}

final class TodayBook: ObservableObject {
    private let preferences: UserDefaults
    private static let storage = "glide.daybook.v1"
    private struct Contents: Codable {
        var items = [DayItem]()
        var files = [ShelfEntry]()
    }
    @Published private var contents = Contents()
    @Published var date = Date()
    @Published var unfinished = false
    @Published var warning = ""
    @Published private(set) var removed: DayItem?
    private var unreadable = false
    var items: [DayItem] { contents.items }
    var files: [ShelfEntry] { contents.files }
    static var calendar: Calendar {
        var value = Calendar(identifier:.gregorian)
        value.firstWeekday = 2
        value.timeZone = .autoupdatingCurrent
        return value
    }
    static func day(_ date:Date) -> String {
        let c = calendar.dateComponents([.year,.month,.day],from:date)
        return String(format:"%04d-%02d-%02d",c.year!,c.month!,c.day!)
    }
    static func parse(_ day:String) -> Date? {
        let parts = day.split(separator:"-").compactMap{ Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from:DateComponents(year:parts[0],month:parts[1],day:parts[2],hour:12))
    }
    static func month(_ date:Date) -> [Date] {
        let cal = calendar
        let first = cal.dateInterval(of:.month,for:date)!.start
        let delta = (cal.component(.weekday,from:first)-cal.firstWeekday+7)%7
        let length = cal.range(of:.day,in:.month,for:date)!.count
        return (0..<(((delta+length+6)/7)*7)).compactMap { cal.date(byAdding:.day,value:$0-delta,to:first) }
    }
    var visible: [DayItem] {
        if unfinished { return items.filter { !$0.done && !$0.isNote }.sorted{ $0.day < $1.day } }
        let key = Self.day(date)
        return items.filter { $0.day == key }.sorted{ !$0.done && $1.done }
    }
    init(preferences:UserDefaults) {
        self.preferences = preferences
        if let data = preferences.data(forKey:Self.storage) {
            do { contents = try PropertyListDecoder().decode(Contents.self,from:data) }
            catch { unreadable = true; warning = "本地日程无法读取，已保留原来的数据。" }
        }
    }
    private func save(_ edit:(inout Contents) -> Void) -> Bool {
        guard !unreadable else { return false }
        var updated = contents
        edit(&updated)
        guard let encoded = try? PropertyListEncoder().encode(updated) else {
            warning = "未能保存，请保留输入内容。"; return false
        }
        preferences.set(encoded,forKey:Self.storage)
        warning = ""
        contents = updated
        return true
    }
    func select(_ day:Date) { date = day; unfinished = false }
    @discardableResult
    func write(_ input:String, on date:Date, note:Bool, editing id:UUID? = nil, selectDate:Bool = true) -> Bool {
        let value = input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty, id == nil || items.contains(where:{ $0.id == id }) else { return false }
        let key = Self.day(date)
        guard save({ record in
            if let id, let index = record.items.firstIndex(where:{ $0.id == id }) {
                record.items[index].text = value
                record.items[index].day = key
                record.items[index].isNote = note
                if note { record.items[index].done = false }
            } else {
                record.items.insert(DayItem(id:UUID(),day:key,text:value,isNote:note),at:0)
            }
        }) else { return false }
        if selectDate { select(date) }
        return true
    }
    func toggle(_ item:DayItem) {
        guard let i = items.firstIndex(where:{ $0.id == item.id && !$0.isNote }) else { return }
        _ = save { $0.items[i].done.toggle() }
    }
    func remove(_ item:DayItem) {
        guard let existing = items.first(where:{ $0.id == item.id }) else { return }
        if save({ $0.items.removeAll{ $0.id == item.id } }) { removed = existing }
    }
    func undoRemoval() {
        guard let item = removed else { return }
        if save({ $0.items.insert(item,at:0) }) {
            if let d = Self.parse(item.day) { select(d) }
            removed = nil
        }
    }
    @discardableResult
    func pin(_ urls:[URL]) -> Bool {
        let entries = urls.compactMap{ $0.isFileURL ? ShelfEntry($0.standardizedFileURL) : nil }
        guard !entries.isEmpty else { warning = "请拖入本机文件或文件夹。"; return false }
        return save { data in
            for item in entries.reversed() {
                data.files.removeAll { $0.id == item.id }
                data.files.insert(item,at:0)
            }
        }
    }
    func unpin(_ entry:ShelfEntry) { _ = save { $0.files.removeAll { $0.id == entry.id } } }
    func chooseFiles() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.allowsMultipleSelection = true
        open.prompt = "固定到工作台"
        if open.runModal() == .OK { pin(open.urls) }
    }
    func reveal(_ file:ShelfEntry) {
        guard file.stillAtPath else { warning = "文件已移动或被替换，请重新拖入。"; return }
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }
}
