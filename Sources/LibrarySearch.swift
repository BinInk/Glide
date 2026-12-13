import AppKit
import SwiftUI

struct LibraryMatch: Identifiable {
    enum Item {
        case clip(String,Date), favorite(String), shot(UUID), file(ShelfEntry), shelf(UUID,String)
        case note(UUID), meeting(UUID), routine(UUID)
    }
    let id = UUID()
    let page: Page
    let label: String
    let title: String
    let item: Item
}

final class LibrarySearch: ObservableObject {
    @Published private(set) var matches = [LibraryMatch]()
    @Published private(set) var scanning = false
    private let queue = DispatchQueue(label:"Glide.LibrarySearch",qos:.userInitiated)
    private var job: Progress?
    private var words = [UUID:String]()
    private var meetingID = UUID()
    func reset() {
        job?.cancel(); job = nil; matches = []; scanning = false
        words = [:]
    }
    func lookup(_ input:String, in bench:Workbench) {
        job?.cancel(); job = nil; matches = []; scanning = false
        let raw = input.trimmingCharacters(in:.whitespacesAndNewlines)
        let query = String(raw.hasPrefix("找 ") ? raw.dropFirst(2) : raw[...]).trimmingCharacters(in:.whitespaces)
        guard !query.isEmpty, query.utf8.count <= 240, query.utf8.count >= 2,
              !raw.lowercased().hasPrefix("ai "), !raw.hasPrefix("切换 "), QuickCalculation.parse(query) == nil else { return }
        let progress = Progress(totalUnitCount:1)
        job = progress; scanning = true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.14) { [weak self,weak bench] in
            guard let self, let bench, self.job === progress else { return }
            let shots = bench.shots.recent.map { ($0.id,$0.png,$0.savedFile?.url.lastPathComponent ?? "",$0.date) }
            let notes = bench.reader.tabs.map { ($0.id,$0.url.lastPathComponent,$0.source) }
            let files = bench.results
            let groups = bench.shelf.groups, clips = bench.history.records, stars = bench.favorites
            let labels = bench.snippetLabels
            let actions = bench.routines.actions
            self.meetingID = UUID()
            let meeting = (self.meetingID,bench.meetings.text)
            self.words = self.words.filter { pair in shots.contains { $0.0 == pair.key } }
            let cache = self.words
            self.queue.async { [weak self,weak bench] in
                let terms = query.split(whereSeparator:\.isWhitespace).map(String.init)
                func hit(_ text:String)->Bool { terms.allSatisfy { text.localizedCaseInsensitiveContains($0) } }
                func short(_ text:String)->String {
                    String(text.prefix(130)).replacingOccurrences(of:"\n",with:" ")
                }
                var items = [LibraryMatch]()
                for action in actions where hit(action.title) {
                    items.append(.init(page:.routines,label:action.section.rawValue,title:action.name,item:.routine(action.id)))
                    if items.count == 3 { break }
                }
                for (id,name,body) in notes where hit(name) || hit(body) {
                    items.append(.init(page:.reader,label:"笔记",title:name,item:.note(id)))
                    if items.count >= 5 { break }
                }
                if !meeting.1.isEmpty, hit(meeting.1) {
                    items.append(.init(page:.meetings,label:"会议",title:"当前会议记录",item:.meeting(meeting.0)))
                }
                var seen = Set<String>()
                for star in stars {
                    guard let entry = ClipRecord.text(star) else { continue }
                    let title = labels[entry.id]?.name ?? ""
                    if hit(star) || hit(title) {
                        seen.insert(entry.id)
                        items.append(.init(page:.history,label:"星标",title:title.isEmpty ? short(star) : title,item:.favorite(entry.id)))
                        if seen.count >= 2 { break }
                    }
                }
                var found = 0
                for clip in clips {
                    if progress.isCancelled { return }
                    if !seen.contains(clip.id), clip.matches(query) {
                        items.append(.init(page:.history,label:"剪贴板",title:short(clip.title),item:.clip(clip.id,clip.created)))
                        found += 1
                        if found == 4 { break }
                    }
                }
                found = 0
                for group in groups {
                    for object in group.items where hit(object.title) || hit(group.name) || object.clip?.matches(query) == true {
                        items.append(.init(page:.shelf,label:group.name,title:short(object.title),item:.shelf(group.id,object.id)))
                        found += 1
                        if found >= 3 { break }
                    }
                    if found >= 3 { break }
                }
                for file in files.filter({hit($0.url.lastPathComponent)}).prefix(3) {
                    items.append(.init(page:.files,label:"最近文件",title:file.url.lastPathComponent,item:.file(file)))
                }
                func deliver(_ items:[LibraryMatch],_ index:[UUID:String],done:Bool) {
                    DispatchQueue.main.async { [weak self,weak bench] in
                        guard let self,let bench,self.job === progress,bench.commandOpen,bench.commandQuery == input else { return }
                        self.words = index
                        self.matches = items.filter { self.available($0,bench) }
                        self.scanning = !done
                    }
                }
                var index = cache
                if !shots.isEmpty { deliver(items,index,done:false) }
                for (id,png,name,date) in shots {
                    if progress.isCancelled { return }
                    let caption = "截图 " + date.formatted(date:.abbreviated,time:.shortened) + " " + name
                    if !hit(caption) && index[id] == nil {
                        index[id] = String(ClipRecord.imageText(png).prefix(8192))
                    }
                    if hit(caption) || hit(index[id] ?? "") {
                        items.append(.init(page:.shots,label:"截图",title:caption,item:.shot(id)))
                        deliver(items,index,done:false)
                    }
                }
                deliver(items,index,done:true)
            }
        }
    }

    func available(_ match:LibraryMatch,_ bench:Workbench) -> Bool {
        switch match.item {
        case .clip(let id,let time): return bench.history.records.contains { $0.id == id && $0.created == time }
        case .favorite(let id): return bench.favoriteRecords.contains { $0.id == id }
        case .shot(let id): return bench.shots.recent.contains { $0.id == id }
        case .shelf(let group,let id): return bench.shelf.groups.first { $0.id == group }?.items.contains { $0.id == id } == true
        case .file(let f): return bench.results.contains(f)
        case .note(let id): return bench.reader.tabs.contains { $0.id == id }
        case .routine(let id): return bench.routines.actions.contains { $0.id == id }
        case .meeting(let id): return id == meetingID && bench.meetings.hasText
        }
    }
    func choose(_ match:LibraryMatch,_ bench:Workbench) {
        guard available(match,bench), bench.commandOpen else { bench.notify("这条内容已变化。"); return }
        bench.commandOpen = false
        switch match.item {
        case .clip(let id,let time):
            if let entry = bench.history.records.first(where:{ $0.id == id && $0.created == time }) { bench.quickHistory(entry,original:entry) }
        case .favorite(let id):
            if let entry = bench.favoriteRecords.first(where:{ $0.id == id }) { bench.quickHistory(entry,original:entry) }
        case .shot(let id): bench.openScreenshotResult(id)
        case .note(let id):
            if let tab = bench.reader.tabs.first(where:{ $0.id == id }) { bench.show(.reader); bench.reader.activate(tab) }
        case .shelf(let group,let id): bench.shelf.selectGroup(group); bench.shelf.selectedIDs = [id]; bench.show(.shelf)
        case .file(let f):
            guard f.stillAtPath else { bench.notify("文件已移动或替换。"); return }
            NSWorkspace.shared.activateFileViewerSelecting([f.url])
        case .meeting: bench.show(.meetings)
        case .routine(let id): bench.routines.prepare(id); bench.show(.routines)
        }
    }
}
