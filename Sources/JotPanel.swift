import SwiftUI
import AppKit

private final class UtilityKeyPanel: NSPanel {
    override var canBecomeKey:Bool { true }
    var finish = {}
    var taskState: TaskListState?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let taskState,
           taskState.handle(event,editor:firstResponder as? NSTextView,close:finish) { return }
        super.sendEvent(event)
    }
    override func performClose(_ sender:Any?) { finish() }
    override func cancelOperation(_ sender:Any?) { finish() }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command,.option,.control,.shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" { finish(); return true }
        return super.performKeyEquivalent(with:event)
    }
}

final class JotDraft: ObservableObject {
    @Published var text = ""
    @Published var note = false
    @Published var date = Date()
    var item: UUID?
    init(_ existing:DayItem?,on date:Date) {
        self.date = date
        if let existing {
            item = existing.id
            self.date = TodayBook.parse(existing.day) ?? date
            text = existing.text
            note = existing.isNote
        }
    }
}

struct JotForm: View {
    @ObservedObject var draft: JotDraft
    @ObservedObject var book: TodayBook
    let close: ()->Void
    let saved: ()->Void
    @FocusState private var focus: Bool
    private func commit() {
        if book.write(draft.text,on:draft.date,note:draft.note,editing:draft.item) { saved() }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:4) {
                ForEach([false,true],id:\.self) { note in
                    Button { draft.note = note; focus = true } label: {
                        Text(note ? "速记" : "待办").frame(width:52,height:25)
                            .background(note == draft.note ? Color.primary.opacity(0.09) : Color.clear,in:RoundedRectangle(cornerRadius:5))
                    }.buttonStyle(.plain).keyboardShortcut(note ? "2" : "1",modifiers:.command)
                        .accessibilityAddTraits(draft.note == note ? .isSelected : [])
                        .help(note ? "速记 ⌘2" : "待办 ⌘1")
                }
                Spacer()
                DatePicker("日期",selection:$draft.date,displayedComponents:.date)
                    .labelsHidden().datePickerStyle(.field).fixedSize().controlSize(.small)
            }
            TextField(draft.note ? "记下一个想法…" : "接下来要做什么？",text:$draft.text,axis:.vertical)
                .font(.system(size:16)).lineLimit(1...4).textFieldStyle(.plain).focused($focus)
                .onSubmit { commit() }
            Divider()
            HStack {
                Text(book.warning.isEmpty ? "⌘1 待办     ⌘2 速记" : book.warning)
                    .font(.system(size:11)).foregroundStyle(.secondary)
                Spacer()
                Button("取消",action:close).buttonStyle(.plain).font(.system(size:12))
                Button(draft.item == nil ? "添加  ↵" : "保存  ↵",action:commit)
                    .disabled(draft.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    .buttonStyle(GlidePrimaryStyle()).keyboardShortcut(.return,modifiers:.command)
            }
        }.padding(17).frame(width:442)
            .background(GlideStyle.surface,in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(Color.primary.opacity(0.13)))
            .tint(GlideStyle.accent).onAppear { focus = true }.onExitCommand(perform:close)
    }
}

/// Standalone panels are used only when the workbench isn't needed.
/// A committed command owns its own focus transition (e.g. to the picker).
final class UtilityPanels: NSObject, NSWindowDelegate {
    private var panel: UtilityKeyPanel?
    private var origin: NSRunningApplication?
    private weak var model: Workbench?
    private var search = false
    private var taskDraft = ""
    var activeTasks: TaskListState? { panel?.taskState }
    var taskWindow: NSWindow? { activeTasks == nil ? nil : panel }
    private var retainedDraft: JotDraft?
    var visible: Bool { panel?.isVisible == true }
    private func present<V:View>(_ view:V, title:String, model:Workbench, search:Bool, tasks:TaskListState? = nil) {
        let p = UtilityKeyPanel(contentRect:NSRect(x:0,y:0,width:450,height:180),styleMask:.borderless,backing:.buffered,defer:false)
        self.model = model
        self.search = search
        panel = p
        p.taskState = tasks
        p.title = title
        p.delegate = self
        p.isReleasedWhenClosed = false
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.finish = { [weak self] in self?.close(restore:true) }
        let host = NSHostingView(rootView:view.fixedSize().tint(GlideStyle.accent))
        p.contentView = host
        p.setContentSize(host.fittingSize)
        if let screen = NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? NSScreen.main {
            let frame = screen.visibleFrame
            p.setFrameTopLeftPoint(CGPoint(x:frame.midX-p.frame.width/2,y:frame.midY+min(frame.height*0.27,210)))
        }
        if !NSApp.isActive { origin = NSWorkspace.shared.frontmostApplication }
        NSApp.activate()
        p.makeKeyAndOrderFront(nil)
    }
    func jot(_ model:Workbench, item:DayItem? = nil, date:Date = Date()) {
        guard !model.busy, NSApp.modalWindow == nil else { return }
        if visible && !search && activeTasks == nil && item == nil { close(restore:true); return }
        close(restore:false)
        let draft = item == nil ? retainedDraft ?? JotDraft(nil,on:date) : JotDraft(item,on:date)
        if item == nil { retainedDraft = draft }
        let view = JotForm(draft:draft,book:model.today,close:{ [weak self] in
            if item == nil { self?.retainedDraft = nil }
            self?.close(restore:true)
        },saved:{ [weak self] in
            if item == nil { self?.retainedDraft = nil }
            self?.close(restore:true)
            model.notify(draft.note ? "已保存速记" : "已保存待办")
        })
        present(view,title:"随手记",model:model,search:false)
    }
    func tasks(_ model:Workbench) {
        guard !model.busy, NSApp.modalWindow == nil else { return }
        if activeTasks != nil { close(restore:true); return }
        let previous = origin
        close(restore:false)
        origin = previous
        let state = TaskListState(model.today)
        state.draft = taskDraft
        let view = TaskListView(state:state,book:model.today,close:{ [weak self] in self?.close(restore:true) })
        present(view,title:"今日待办",model:model,search:false,tasks:state)
    }
    func commands(_ model:Workbench,returnTo target:NSRunningApplication?) {
        if visible && search { close(restore:true); return }
        close(restore:false)
        model.floatingSearch = true
        model.openCommands(returnTo:target)
        present(CommandSearch(model:model),title:"搜索工具",model:model,search:true)
    }
    func searchEnded() {
        if search { close(restore:false) }
    }
    func close(restore:Bool) {
        guard let p = panel else { return }
        if let state = p.taskState { taskDraft = state.draft }
        panel = nil
        let back = origin
        origin = nil
        p.delegate = nil
        p.orderOut(nil)
        p.contentView = nil
        if search {
            search = false
            if model?.commandOpen == true { model?.commandOpen = false }
            model?.floatingSearch = false
        }
        if restore, let back, !back.isTerminated { back.activate(options:[]) }
    }
    func windowDidResignKey(_ notification:Notification) {
        guard let closed = notification.object as? NSWindow, closed === panel else { return }
        DispatchQueue.main.async { [weak self,weak closed] in
            guard let self,let closed, closed === self.panel, !closed.isKeyWindow, closed.attachedSheet == nil else { return }
            self.close(restore:false)
        }
    }
}
