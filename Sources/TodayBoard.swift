import SwiftUI

struct TodayBoard: View {
    @ObservedObject var book: TodayBook
    @ObservedObject var keys: ShortcutSettings
    let edit: (DayItem?,Date)->Void
    @StateObject private var ui = Input()
    private final class Input: ObservableObject {
        @Published var draft = ""
        @Published var note = false
        @Published var expanded = false
        @Published var expandedFiles = false
        @Published var dropping = false
    }
    @FocusState private var focus: Bool
    private var dayTitle:String {
        let bits = TodayBook.calendar.dateComponents([.month,.day,.weekday],from:book.date)
        let week = ["日","一","二","三","四","五","六"][bits.weekday!-1]
        return "\(bits.month!)月\(bits.day!)日   星期\(week)"
    }
    var body: some View {
        HStack(alignment:.top,spacing:22) {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text(book.unfinished ? "所有未完成" : dayTitle).font(.system(size:16,weight:.medium))
                    Spacer(minLength:2)
                    Button(book.unfinished ? "按日查看" : "未完成") { book.unfinished.toggle(); ui.expanded = false }
                        .foregroundStyle(.secondary).buttonStyle(.plain).font(.system(size:12))
                }.frame(height:26)
                HStack(spacing:7) {
                    Button { ui.note.toggle(); focus = true } label: {
                        Image(systemName:ui.note ? "square.and.pencil" : "circle").frame(width:21,height:22)
                    }.accessibilityLabel(ui.note ? "切换为待办" : "切换为速记").buttonStyle(GlideRowStyle())
                    TextField(ui.note ? "写一条速记" : "添加待办",text:$ui.draft).textFieldStyle(.plain)
                        .focused($focus).onSubmit { add() }
                    if ui.draft.isEmpty {
                        Button(keys.hint(.jot) ?? "随手记") { edit(nil,book.date) }.font(.system(size:11)).foregroundStyle(.secondary)
                            .buttonStyle(.plain).help("打开随手记")
                    } else {
                        Button(action:add) { Image(systemName:"return") }.buttonStyle(.plain).accessibilityLabel("添加")
                    }
                }.padding(.horizontal,9).frame(height:37).background(GlideStyle.field,in:RoundedRectangle(cornerRadius:6))
                    .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(Color.primary.opacity(focus ? 0.45 : 0.13)))
                agenda
                if let _ = book.removed {
                    HStack { Text("已移除一条记录").foregroundStyle(.secondary); Button("撤销") { book.undoRemoval() } }
                        .font(.caption).buttonStyle(.plain)
                }
                if !book.warning.isEmpty { Text(book.warning).font(.caption).foregroundStyle(.secondary) }
            }.frame(maxWidth:.infinity,alignment:.leading)
            Divider()
            VStack(alignment:.leading,spacing:12) {
                calendar
                Divider()
                files
            }.frame(width:218)
        }.onChange(of:book.date) { _,_ in ui.expanded = false }
    }
    private func add() {
        if book.write(ui.draft,on:book.date,note:ui.note) { ui.draft = ""; focus = true }
    }
    private var agenda: some View {
        let list = book.visible
        return VStack(alignment:.leading,spacing:0) {
            if list.isEmpty {
                VStack(alignment:.leading,spacing:6) {
                    Text(book.unfinished ? "待办已清空" : "这一天还没有安排").font(.system(size:13))
                    Text(keys.hint(.tasks).map { "按 \($0) 打开今日待办。" } ?? "用上方输入框添加待办。").font(.system(size:12)).foregroundStyle(.secondary)
                }.padding(.top,17)
            }
            ForEach(Array(list.prefix(ui.expanded ? list.count : 7))) { item in
                HStack(alignment:.firstTextBaseline,spacing:9) {
                    if item.isNote {
                        Image(systemName:"text.alignleft").foregroundStyle(.secondary).frame(width:17)
                    } else {
                        Button { book.toggle(item) } label: {
                            Image(systemName:item.done ? "checkmark.circle.fill" : "circle").frame(width:17)
                        }.buttonStyle(.plain).accessibilityLabel((item.done ? "恢复待办，" : "完成待办，")+item.text)
                    }
                    Button { edit(item,book.date) } label: {
                        Text(verbatim:item.text).strikethrough(item.done).lineLimit(3)
                            .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(item.text)
                    if book.unfinished { Text(String(item.day.dropFirst(5))).font(.caption).foregroundStyle(.secondary) }
                    Menu {
                        Button("编辑内容或日期…") { edit(item,book.date) }
                        Button(item.isNote ? "转为待办" : "转为速记") {
                            if let date = TodayBook.parse(item.day) { book.write(item.text,on:date,note:!item.isNote,editing:item.id) }
                        }
                        Button("移除") { book.remove(item) }
                    } label: { Image(systemName:"ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width:21)
                        .accessibilityLabel("更多操作，"+item.text)
                }.foregroundStyle(item.done ? Color.secondary : Color.primary)
                    .font(.system(size:13)).padding(.vertical,9)
                Divider()
            }
            if list.count > 7 {
                Button(ui.expanded ? "收起" : "查看全部 \(list.count) 条") { ui.expanded.toggle() }
                    .buttonStyle(.plain).font(.caption).padding(.top,6)
            }
        }
    }
    private func changeMonth(_ delta:Int) {
        if let date = TodayBook.calendar.date(byAdding:.month,value:delta,to:book.date) { book.select(date) }
    }
    private var calendar: some View {
        let cal = TodayBook.calendar
        let parts = cal.dateComponents([.year,.month],from:book.date)
        let dots = Set(book.items.filter { !$0.done }.map(\.day))
        return VStack(spacing:6) {
            HStack(spacing:9) {
                Text(String(parts.year!)+" 年 \(parts.month!) 月").font(.system(size:13,weight:.medium))
                Spacer(minLength:2)
                Button { changeMonth(-1) } label: { Image(systemName:"chevron.left").frame(width:16,height:23) }.accessibilityLabel("上个月")
                Button("今天") { book.select(Date()) }
                Button { changeMonth(1) } label: { Image(systemName:"chevron.right").frame(width:16,height:23) }.accessibilityLabel("下个月")
            }.font(.system(size:11)).buttonStyle(GlideRowStyle()).frame(height:26)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:0),count:7),spacing:2) {
                ForEach(["一","二","三","四","五","六","日"],id:\.self) {
                    Text($0).font(.system(size:10)).foregroundStyle(.secondary).frame(height:17)
                }
                ForEach(TodayBook.month(book.date),id:\.self) { value in
                    let selected = cal.isDate(value,inSameDayAs:book.date)
                    let key = TodayBook.day(value)
                    let other = cal.component(.month,from:value) != parts.month
                    Button { book.select(value) } label: {
                        Text(String(cal.component(.day,from:value))).font(.system(size:11.5)).monospacedDigit()
                            .foregroundStyle(selected ? GlideStyle.onInk : GlideStyle.accent.opacity(other ? 0.36 : 1))
                            .frame(width:25,height:25)
                            .background(selected ? GlideStyle.accent : .clear,in:Circle())
                            .overlay(Circle().strokeBorder(Color.primary.opacity(!selected && cal.isDateInToday(value) ? 0.5 : 0)))
                            .overlay(alignment:.bottom) {
                                if dots.contains(key) { Circle().fill(selected ? GlideStyle.onInk : GlideStyle.accent).frame(width:3,height:3).padding(.bottom,2) }
                            }
                    }.buttonStyle(GlideRowStyle()).accessibilityLabel(key+(dots.contains(key) ? " 有记录" : ""))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
    private var files: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text("常用文件").font(.system(size:13,weight:.medium))
                Spacer()
                Button { book.chooseFiles() } label: { Image(systemName:"plus").frame(width:22,height:21) }
                    .buttonStyle(GlideRowStyle()).accessibilityLabel("固定文件或文件夹")
            }
            if book.files.isEmpty {
                Text("拖入文件或文件夹").foregroundStyle(.secondary).font(.system(size:12))
                    .frame(maxWidth:.infinity,minHeight:39).overlay(RoundedRectangle(cornerRadius:5)
                        .strokeBorder(Color.primary.opacity(0.18),style:StrokeStyle(lineWidth:1,dash:[4,3])))
            }
            ForEach(Array(book.files.prefix(ui.expandedFiles ? book.files.count : 3))) { file in
                HStack(spacing:5) {
                    Button { book.reveal(file) } label: {
                        HStack(spacing:6) {
                            Image(systemName:file.url.hasDirectoryPath ? "folder" : "doc").frame(width:16)
                            Text(verbatim:file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:0)
                        }.frame(height:25).contentShape(Rectangle())
                    }.buttonStyle(GlideRowStyle()).help("在 Finder 中显示 "+file.url.path)
                        .onDrag { file.stillAtPath ? NSItemProvider(object:file.url as NSURL) : NSItemProvider() }
                    Button { book.unpin(file) } label: { Image(systemName:"xmark").font(.system(size:10)).frame(width:18,height:21) }
                        .foregroundStyle(.secondary).buttonStyle(GlideRowStyle()).help("取消固定，保留原文件")
                        .accessibilityLabel("取消固定 "+file.url.lastPathComponent)
                }.font(.system(size:12))
            }
            if book.files.count > 3 {
                Button(ui.expandedFiles ? "收起" : "全部 \(book.files.count) 个文件") { ui.expandedFiles.toggle() }
                    .buttonStyle(.plain).font(.caption)
            }
        }.padding(2).background(ui.dropping ? Color.primary.opacity(0.07) : .clear)
            .contentShape(Rectangle())
            .dropDestination(for:URL.self) { urls,_ in book.pin(urls) } isTargeted: { ui.dropping = $0 }
    }
}
