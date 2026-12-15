import SwiftUI
import AppKit
import Carbon

/// A transient keyboard selection over the shared day book. No second task store.
final class TaskListState: ObservableObject {
    @Published var hover: UUID?
    @Published var draft = ""
    @Published var selected: UUID?
    let book: TodayBook
    private let now: () -> Date
    init(_ book: TodayBook, now: @escaping () -> Date = Date.init) {
        self.book = book
        self.now = now
        selected = rows.first?.id
    }
    var rows: [DayItem] {
        let day = TodayBook.day(now())
        return book.items.filter { !$0.isNote && $0.day == day }.sorted { !$0.done && $1.done }
    }
    var current: DayItem? {
        let items = rows
        return items.first(where: { $0.id == selected }) ?? items.first
    }
    func move(_ delta: Int) {
        let items = rows
        guard !items.isEmpty else { return }
        let index = items.firstIndex { $0.id == selected } ?? 0
        selected = items[min(items.count - 1, max(0, index + delta))].id
    }
    @discardableResult func add() -> Bool {
        guard book.write(draft, on:now(), note:false, selectDate:false) else { return false }
        draft = ""
        selected = rows.first?.id
        return true
    }
    func toggle(_ item: DayItem) {
        selected = item.id
        book.toggle(item)
    }
    // Intercept before the field editor only for this panel. Marked text, selection,
    // modified keys and spaces inside a draft stay with the input method.
    func handle(_ event: NSEvent, editor: NSTextView?, close: () -> Void) -> Bool {
        guard let editor, !editor.hasMarkedText(),
              event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty else { return false }
        switch Int(event.keyCode) {
        case kVK_Escape: close()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !event.isARepeat {
                draft = editor.string
                // A just-committed IME insertion and clearing the draft can be
                // coalesced into a single SwiftUI update. Sync the field too.
                if add(), !editor.string.isEmpty {
                    editor.string = ""
                    editor.didChangeText()
                }
            }
        case kVK_UpArrow, kVK_DownArrow:
            guard editor.string.isEmpty else { return false }
            move(event.keyCode == UInt16(kVK_UpArrow) ? -1 : 1)
        case kVK_Space:
            guard editor.string.isEmpty, let task = current else { return false }
            if !event.isARepeat { toggle(task) }
        default: return false
        }
        return true
    }
}

struct TaskListView: View {
    @ObservedObject var state: TaskListState
    @ObservedObject var book: TodayBook
    let close: () -> Void
    @FocusState private var editing: Bool
    var body: some View {
        let rows = state.rows
        let selected = state.current?.id
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName:"checklist")
                Text("今日待办").font(.system(size:15,weight:.medium))
                Text("\(rows.filter { !$0.done }.count) 项未完成").foregroundStyle(.secondary)
                    .font(.system(size:12)).monospacedDigit()
                Spacer()
                Button(action:close) { Image(systemName:"xmark").frame(width:24,height:24) }
                    .buttonStyle(GlideRowStyle()).accessibilityLabel("收起待办清单").help("收起  Esc")
            }.padding(.horizontal,16).padding(.top,12)
            HStack(spacing:10) {
                Image(systemName:"plus").foregroundStyle(.secondary)
                TextField("添加待办",text:$state.draft)
                    .textFieldStyle(.plain).font(.system(size:15))
                    .focused($editing).onSubmit { state.add() }
                Button { state.add(); editing = true } label: {
                    Image(systemName:"return").frame(width:25,height:24)
                }.buttonStyle(GlideRowStyle()).accessibilityLabel("添加待办")
                    .disabled(state.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal,11).frame(height:41)
            .background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:7))
            .padding(.horizontal,15).padding(.vertical,12)
            if rows.isEmpty {
                Text("写下今天想完成的第一件事。").foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:2) {
                            ForEach(rows) { task in
                                Button {
                                    state.toggle(task)
                                    editing = true
                                } label: {
                                    HStack(spacing:10) {
                                        Image(systemName:task.done ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(task.done ? Color.secondary : Color.primary)
                                        Text(verbatim:task.text).strikethrough(task.done).lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                            .foregroundStyle(task.done ? Color.secondary : Color.primary)
                                        Spacer(minLength:0)
                                    }.font(.system(size:14)).padding(.horizontal,11)
                                        .padding(.vertical,9).contentShape(Rectangle())
                                        .background(Color.primary.opacity(selected == task.id ? 0.085 : state.hover == task.id ? 0.045 : 0),
                                                    in:RoundedRectangle(cornerRadius:6))
                                }.buttonStyle(.plain).focusable(false)
                                    .accessibilityLabel((task.done ? "恢复，" : "完成，") + task.text)
                                    .accessibilityAddTraits(selected == task.id ? .isSelected : [])
                                    .onHover { state.hover = $0 ? task.id : nil }.help(task.text).id(task.id)
                            }
                        }.padding(.horizontal,10).padding(.bottom,7)
                    }.onChange(of:selected) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            Divider()
            HStack {
                Text(!book.warning.isEmpty ? book.warning : state.draft.isEmpty ? "↑ ↓ 选择      空格 完成或恢复" : "↩ 添加后继续输入")
                Spacer()
                Text("Esc 收起")
            }.foregroundStyle(.secondary).font(.system(size:11)).padding(.horizontal,17).frame(height:36)
        }
        .frame(width:456,height:295).background(GlideStyle.surface,in:RoundedRectangle(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(Color.primary.opacity(0.13)))
        .onAppear { editing = true }
    }
}
