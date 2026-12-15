import AppKit
import ApplicationServices
import AVFoundation
import NaturalLanguage
import SwiftUI

enum SelectionAction: String, CaseIterable {
    case translate = "翻译", explain = "解释", polish = "润色", summary = "摘要", search = "搜索", speak = "朗读", copy = "复制"
    var writing: AIWritingAction? {
        switch self {
        case .translate: return nil
        case .explain: return .explain
        case .polish: return .polish
        case .summary: return .summarize
        default: return nil
        }
    }
    var symbol: String {
        switch self {
        case .translate: return "character.bubble"
        case .explain: return "lightbulb"
        case .polish: return "pencil.line"
        case .summary: return "text.alignleft"
        case .search: return "magnifyingglass"
        case .speak: return "speaker.wave.2"
        case .copy: return "doc.on.doc"
        }
    }
}

struct SelectionSnapshot {
    let text: String
    let bounds: CGRect?
    init(_ text:String,bounds:CGRect? = nil) throws {
        guard text.utf8.count <= 65536 else { throw MeetingFailure("选文超过 64 KB，请缩短选区。") }
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw MeetingFailure("请先选中文字，再打开划词工具。")
        }
        self.text = text
        self.bounds = bounds
    }
    static func readable(role:String?,subrole:String?,protected:Bool) -> Bool {
        if protected { return false }
        let fields = ((role ?? "") + (subrole ?? "")).lowercased()
        return !fields.contains("secure") && !fields.contains("password")
    }
    static func fetch(_ front:NSRunningApplication) throws -> SelectionSnapshot {
        let lost = MeetingFailure("选区已改变，请重新选择文字。")
        guard front.isActive, !front.isTerminated else { throw lost }
        let pid = front.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.2)
        func attribute(_ element:AXUIElement,_ key:String) -> CFTypeRef? {
            var value:CFTypeRef?
            guard front.isActive,!front.isTerminated,
                  AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success else { return nil }
            return value
        }
        guard let object = attribute(app,kAXFocusedUIElementAttribute),
              CFGetTypeID(object) == AXUIElementGetTypeID() else {
            throw MeetingFailure("无法定位选区。可从应用的「服务」菜单打开划词工具。")
        }
        let focused = object as! AXUIElement
        var owner:pid_t = 0
        guard AXUIElementGetPid(focused,&owner) == .success,owner == pid else { throw lost }
        AXUIElementSetMessagingTimeout(focused,0.2)
        guard readable(role:attribute(focused,kAXRoleAttribute) as? String,
                       subrole:attribute(focused,kAXSubroleAttribute) as? String,
                       protected:attribute(focused,"AXProtectedContent") as? Bool == true) else {
            throw MeetingFailure("受保护的输入框不支持划词。")
        }
        // Read only the selection. Never inspect the complete field, invoke Copy
        // or fall back to the user's previous clipboard contents.
        let range = attribute(focused,kAXSelectedTextRangeAttribute)
        guard let text = attribute(focused,kAXSelectedTextAttribute) as? String else {
            throw MeetingFailure("应用未提供选中文本。试试右键「服务」中的划词工具。")
        }
        var bounds:CGRect?
        if let range, CFGetTypeID(range) == AXValueGetTypeID(), front.isActive {
            var value:CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(focused,kAXBoundsForRangeParameterizedAttribute as CFString,range,&value) == .success,
               let value,CFGetTypeID(value) == AXValueGetTypeID() {
                var rect = CGRect.zero
                if AXValueGetValue(value as! AXValue,.cgRect,&rect), !rect.isEmpty, !rect.isInfinite { bounds = rect }
            }
            guard let current = attribute(focused,kAXSelectedTextRangeAttribute), CFEqual(range,current) else { throw lost }
        }
        guard let current = attribute(app,kAXFocusedUIElementAttribute),CFEqual(current,focused),front.isActive else { throw lost }
        return try Self(text,bounds:bounds)
    }

    var searchURL: URL? {
        guard text.utf8.count <= 512 else { return nil }
        var components = URLComponents()
        components.scheme = "https"; components.host = "duckduckgo.com"; components.path = "/"
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-._~"))
        guard let query = text.addingPercentEncoding(withAllowedCharacters:safe) else { return nil }
        components.percentEncodedQuery = "q=" + query
        return components.url
    }

    static func frame(anchor:CGRect,within screen:CGRect,size:CGSize) -> CGRect {
        let area = screen.insetBy(dx:6,dy:6)
        let width = min(area.width,size.width), height = min(area.height,size.height)
        let x = min(max(area.minX,anchor.midX-width/2),area.maxX-width)
        let target = anchor.maxY+8+height <= area.maxY ? anchor.maxY+8 : anchor.minY-height-8
        let y = min(max(area.minY,target),area.maxY-height)
        return CGRect(x:x,y:y,width:width,height:height)
    }
}

private final class SelectionWindow:NSPanel {
    var pressed: ((SelectionAction)->Void)?
    var dismissBar:(()->Void)?
    override var canBecomeKey:Bool { true }
    override var canBecomeMain:Bool { false }
    override func keyDown(with event:NSEvent) {
        if event.keyCode == 53 { dismissBar?(); return }
        if event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty,
           let key = Int(event.charactersIgnoringModifiers ?? ""),
           SelectionAction.allCases.indices.contains(key-1), !event.isARepeat {
            pressed?(SelectionAction.allCases[key-1]); return
        }
        super.keyDown(with:event)
    }
    override func cancelOperation(_ sender:Any?) { dismissBar?() }
}

final class SelectionBar:NSObject, NSWindowDelegate, AVSpeechSynthesizerDelegate, ObservableObject {
    let bench:Workbench
    @Published var showSystemTranslation = false
    @Published private(set) var translation: LocalTranslation?
    private var windowAnchor = CGRect.zero
    private var window:SelectionWindow?
    private var readID = UUID()
    private var speech: AVSpeechSynthesizer?
    private var utterance:AVSpeechUtterance?
    @Published private(set) var snapshot:SelectionSnapshot?
    @Published private(set) var confirmingSearch = false
    @Published private(set) var reading = false
    @Published private(set) var failure = ""
    @Published private(set) var needsAccess = false

    init(bench:Workbench,snapshot:SelectionSnapshot? = nil) { self.bench = bench; self.snapshot = snapshot }

    func showSelection() {
        if window?.isVisible == true { dismiss(); return }
        guard AXIsProcessTrusted() else {
            needsAccess = true
            failure = "读取选文需要辅助功能权限，也可右键使用「服务」。"
            present()
            return
        }
        guard let front = NSWorkspace.shared.frontmostApplication else {
            bench.notify("请先选择文字。"); return
        }
        let id = UUID()
        readID = id
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = Result { try SelectionSnapshot.fetch(front) }
            DispatchQueue.main.async { [weak self] in
                guard let self, readID == id, front.isActive, !front.isTerminated,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == front.processIdentifier else { return }
                do {
                    snapshot = try result.get()
                    present()
                } catch { bench.notify(error.localizedDescription) }
            }
        }
    }

    func show(text:String) {
        dismiss()
        do {
            snapshot = try SelectionSnapshot(text)
            present()
        } catch { bench.notify(error.localizedDescription) }
    }

    private func present() {
        let pointer = NSEvent.mouseLocation
        var anchor = CGRect(origin:pointer,size:CGSize(width:1,height:1))
        if let bounds = snapshot?.bounds, let mainScreen = NSScreen.screens.first {
            let target = CGRect(x:bounds.minX,y:mainScreen.frame.maxY-bounds.maxY,width:bounds.width,height:bounds.height)
            if NSScreen.screens.contains(where: { $0.frame.contains(CGPoint(x:target.midX,y:target.midY)) }) { anchor = target }
        }
        windowAnchor = anchor
        let center = CGPoint(x:anchor.midX,y:anchor.midY)
        guard let screen = NSScreen.screens.first(where:{ $0.frame.contains(center) }) ?? NSScreen.main else { dismiss(); return }
        let frame = SelectionSnapshot.frame(anchor:anchor,within:screen.visibleFrame,size:CGSize(width:475,height:96))
        let panel = SelectionWindow(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title = "划词工具"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
        panel.delegate = self
        panel.dismissBar = { [weak self] in self?.backOrClose() }
        panel.pressed = { [weak self] action in self?.performAction(action) }
        panel.contentView = NSHostingView(rootView:SelectionBarView(controller:self).tint(GlideStyle.accent))
        window = panel
        panel.makeKeyAndOrderFront(nil)
        if bench.directTranslation && snapshot != nil { performAction(.translate) }
    }

    func showTranslation(_ request:LocalTranslation?) {
        let resize = translation?.cardHeight != request?.cardHeight
        translation = request
        guard resize,let window,let screen = window.screen else { return }
        let size = CGSize(width:475,height:request.map { $0.cardHeight + 56 } ?? 96)
        window.setFrame(SelectionSnapshot.frame(anchor:windowAnchor,within:screen.visibleFrame,size:size),display:true)
    }

    func previewTranslationInAI() {
        guard let snapshot, translation != nil else { return }
        guard !bench.channels.working else { bench.notify("请先完成正在进行的 AI 请求。"); return }
        dismiss()
        bench.channels.prepareWriting(snapshot.text,action:.translate)
        bench.show(.channels)
    }

    func windowDidResignKey(_ notification:Notification) {
        if showSystemTranslation || translation?.preparing == true || window?.attachedSheet != nil { return }
        if notification.object as? NSWindow === window { dismiss() }
    }

    func dismiss() {
        readID = UUID()
        let old = window
        window = nil
        old?.delegate = nil
        old?.orderOut(nil)
        old?.contentView = nil
        stopReading()
        confirmingSearch = false
        showSystemTranslation = false
        translation = nil
        snapshot = nil
        failure = ""
        needsAccess = false
    }

    func useCopiedText() {
        let board = bench.board
        let revision = board.changeCount
        guard let entry = ClipRecord.read(board,source:"",rich:false), let content = entry.plain,
              board.changeCount == revision, let selected = try? SelectionSnapshot(content) else {
            failure = "请先复制普通文字。保密内容和过长的选文会跳过。"
            return
        }
        snapshot = selected
        failure = ""
        needsAccess = false
        if bench.directTranslation { performAction(.translate) }
    }
    func requestAccess() { dismiss(); bench.openAccessibility() }
    func cancelSearch() { confirmingSearch = false }
    func backOrClose() {
        if confirmingSearch { cancelSearch() }
        else if reading { stopReading() }
        else { dismiss() }
    }

    func performAction(_ action:SelectionAction) {
        guard let snapshot, !confirmingSearch, translation == nil else { return }
        if action == .translate {
            stopReading()
            translateLocally()
            return
        }
        if let writing = action.writing {
            guard !bench.channels.working else { bench.notify("请先完成正在进行的 AI 请求。"); return }
            dismiss()
            bench.channels.prepareWriting(snapshot.text,action:writing)
            bench.show(.channels)
        } else if action == .copy {
            let item = ClipRecord(kind:.text,plain:snapshot.text,title:"")
            let copied = bench.restoreClip(item,plainOnly:true)
            if copied { dismiss() }
            bench.notify(copied ? "已复制选文" : bench.status)
        } else if action == .speak {
            if reading { stopReading(); return }
            let engine = AVSpeechSynthesizer()
            engine.delegate = self
            let line = AVSpeechUtterance(string:snapshot.text)
            if let language = NLLanguageRecognizer.dominantLanguage(for:snapshot.text) {
                let code = language == .simplifiedChinese ? "zh-CN" : language == .traditionalChinese ? "zh-TW" : language.rawValue
                line.voice = AVSpeechSynthesisVoice(language:code)
            }
            utterance = line
            reading = true
            speech = engine
            engine.speak(line)
        } else if action == .search {
            guard snapshot.searchURL != nil else { bench.notify("网页搜索限 512 字节，请缩短选区。"); return }
            stopReading()
            confirmingSearch = true
        }
    }

    func openSearch() {
        guard confirmingSearch, let url = snapshot?.searchURL else { return }
        dismiss()
        if !NSWorkspace.shared.open(url) { bench.notify("无法打开网页，请检查默认浏览器。") }
    }
    private func stopReading() {
        speech?.delegate = nil
        speech?.stopSpeaking(at:.immediate)
        speech = nil
        utterance = nil
        reading = false
    }
    func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            if self?.utterance === utterance { self?.stopReading() }
        }
    }
}

struct SelectionBarView: View {
    @ObservedObject var controller:SelectionBar

    var body: some View {
        VStack(spacing:6) {
            HStack(spacing:8) {
                Text(verbatim:controller.snapshot?.text ?? controller.failure)
                    .font(.system(size:12)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength:2)
                Button { controller.dismiss() } label: { Image(systemName:"xmark").frame(width:22,height:20) }
                    .buttonStyle(GlideRowStyle()).help("关闭（Esc）").accessibilityLabel("关闭划词工具")
            }
            Divider()
            if controller.needsAccess {
                HStack {
                    Button("使用已复制的文字") { controller.useCopiedText() }.buttonStyle(GlidePrimaryStyle())
                    Text("只读取本次内容").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("打开系统设置") { controller.requestAccess() }
                }.frame(height:42)
            } else if let request = controller.translation {
                TranslationCard(bar:controller,request:request).id(request.id)
            } else if controller.confirmingSearch {
                HStack {
                    Text("将在浏览器中向 DuckDuckGo 发送选文。").font(.callout)
                    Spacer()
                    Button("返回  Esc") { controller.cancelSearch() }
                    Button("网页搜索") { controller.openSearch() }.buttonStyle(GlidePrimaryStyle())
                }.frame(height:42)
            } else {
                HStack(spacing:4) {
                    ForEach(Array(SelectionAction.allCases.enumerated()),id:\.offset) { i,action in
                        Button { controller.performAction(action) } label: {
                            VStack(spacing:4) {
                                Image(systemName:action == .speak && controller.reading ? "stop.fill" : action.symbol)
                                    .font(.system(size:14))
                                Text(action == .speak && controller.reading ? "停止" : action.rawValue).font(.system(size:11))
                            }.frame(maxWidth:.infinity).frame(height:44)
                                .overlay(alignment:.topTrailing) {
                                    Text(String(i+1)).font(.system(size:10,design:.rounded))
                                        .monospacedDigit().foregroundStyle(.secondary)
                                        .padding(.trailing,5).accessibilityHidden(true)
                                }
                                .contentShape(Rectangle())
                        }.buttonStyle(GlideRowStyle())
                        .help((action == .translate ? "本机翻译" : action.writing == nil ? action.rawValue : action.rawValue + " · 发送前预览") + "（\(i+1)）")
                    }
                }
            }
        }.padding(.horizontal,12).padding(.vertical,7)
        .background(GlideStyle.surface,in:RoundedRectangle(cornerRadius:9))
        .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(.primary.opacity(0.16)))
    }
}
