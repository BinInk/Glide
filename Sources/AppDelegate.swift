import AppKit
import SwiftUI
import Carbon
import FinderSync
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: Workbench
    init(model: Workbench = Workbench()) { self.model = model }
    deinit {
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        if let terminationObserver { NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver) }
    }
    var window: NSWindow!
    var item: NSStatusItem!
    var activationObserver: NSObjectProtocol?
    var terminationObserver: NSObjectProtocol?
    private var resultsSubscriptions: Set<AnyCancellable> = []
    var recorderSubscription: AnyCancellable?
    var recordingItem: NSMenuItem!
    var previous: NSRunningApplication?
    let utilities = UtilityPanels()
    let feedback = FeedbackHUD()
    lazy var selectionBar = SelectionBar(bench:model)
    lazy var clipboardPicker = ClipboardPicker(model: model, feedback: feedback)
    var annotationWindow: NSPanel?
    let quickCapture = QuickCaptureController()
    var shortcutItems: [ShortcutAction: NSMenuItem] = [:]
    lazy var recaptureMenu = RecaptureMenu(model)
    let channelMenu = NSMenu()
    var channelSubscription: AnyCancellable?
    var ready = false
    var pending: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let mainMenu = NSMenu()
        let applicationMenu = NSMenu(title: "Glide")
        applicationMenu.addItem(withTitle: "退出 Glide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        mainMenu.addItem(withTitle: "Glide", action: nil, keyEquivalent: "").submenu = applicationMenu
        let file = NSMenu(title:"文件")
        file.addItem(withTitle:"待办清单",action:#selector(tasks),keyEquivalent:"").target = self
        file.addItem(withTitle:"随手记",action:#selector(jot),keyEquivalent:"n").target = self
        file.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        mainMenu.addItem(withTitle:"文件",action:nil,keyEquivalent:"").submenu = file
        let toolMenu = NSMenu(title: "工具")
        toolMenu.addItem(withTitle: "搜索工具", action: #selector(commands), keyEquivalent: "k").target = self
        mainMenu.addItem(withTitle: "工具", action: nil, keyEquivalent: "").submenu = toolMenu
        let edit = NSMenu(title: "编辑")
        for (title, action, key) in [("剪切", #selector(NSText.cut(_:)), "x"), ("复制", #selector(NSText.copy(_:)), "c"),
                                     ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        mainMenu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = mainMenu
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 618),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        self.window = window
        window.title = "Glide"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Panel(model: model))
        window.delegate = self
        let frameName = "MacKitWorkbench"
        if !window.setFrameUsingName(frameName) { window.center() }
        window.setFrameAutosaveName(frameName)
        model.show = { [weak self] page in self?.show(page) }
        model.dismiss = { [weak self] in self?.dismiss() }
        model.closeUtilitySearch = { [weak self] in self?.utilities.searchEnded() }
        model.showTasks = { [weak self] in self?.tasks() }
        model.showJot = { [weak self] item,date in
            guard let self else { return }
            self.utilities.jot(self.model,item:item,date:date)
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.toolTip = "Glide"
        let menu = NSMenu()
        menu.addItem(withTitle: "打开工作台", action: #selector(home), keyEquivalent: "").target = self
        for (shortcut, selector) in [(ShortcutAction.screenshot, #selector(screenshot)), (.history, #selector(history)), (.tasks,#selector(tasks)),
                                     (.jot,#selector(jot)), (.search, #selector(commands)), (.writing,#selector(writing)), (.ocr, #selector(recognize)), (.shelf, #selector(floatingShelf)), (.upload,#selector(uploadFiles)), (.selectionBar,#selector(selectionTools))] {
            let entry = menu.addItem(withTitle: shortcut.name, action: selector, keyEquivalent: "")
            entry.target = self
            shortcutItems[shortcut] = entry
        }
        menu.addItem(withTitle:"处理剪贴板内容…",action:#selector(smartClip),keyEquivalent:"").target = self
        let meetingItem = menu.addItem(withTitle:"会议记录…",action:#selector(meetingPage),keyEquivalent:"")
        meetingItem.target = self
        model.meetings.$recording.sink { [weak meetingItem] live in
            meetingItem?.title = live ? "会议录音中 · 查看或停止…" : "会议记录…"
        }.store(in:&resultsSubscriptions)
        let recopy = menu.addItem(withTitle: "重新复制截图", action: nil, keyEquivalent: "")
        recopy.submenu = recaptureMenu.menu
        model.shots.$recent.map(\.isEmpty).removeDuplicates().sink { [weak recopy] empty in
            recopy?.isHidden = empty
        }.store(in: &resultsSubscriptions)
        recordingItem = menu.addItem(withTitle: "屏幕录制…", action: #selector(recordingMenu), keyEquivalent: "")
        recordingItem.target = self
        menu.addItem(withTitle: "新建文件…", action: #selector(files), keyEquivalent: "").target = self
        menu.addItem(withTitle: "取色、二维码与计时…", action: #selector(desk), keyEquivalent: "").target = self
        menu.addItem(withTitle: "AI 渠道", action: nil, keyEquivalent: "").submenu = channelMenu
        menu.addItem(withTitle: "使用偏好与引导…", action: #selector(settings), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "关于 Glide", action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(withTitle: "退出 Glide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        if let button = item.button { model.shelf.installDropReceiver(on: button) }
        model.recorder.$savedURL.compactMap { $0 }.sink { [weak self] in self?.model.noteResult($0) }.store(in: &resultsSubscriptions)
        model.images.pdf.$output.compactMap { $0 }.sink { [weak self] in self?.model.noteResult($0) }.store(in: &resultsSubscriptions)
        model.shelf.onProducedFile = { [weak self] in self?.model.noteResult($0) }
        model.reader.onExport = { [weak self] in self?.model.noteResult($0) }
        model.images.$items.map { $0.compactMap(\.output) }.scan(([URL](), [URL]())) { previous, current in
            (current, current.filter { !previous.0.contains($0) })
        }.sink { [weak self] _, new in new.forEach { self?.model.noteResult($0) } }.store(in: &resultsSubscriptions)

        recorderSubscription = model.recorder.$phase.sink { [weak self] phase in
            guard let self else { return }
            let live = phase == .recording
            recordingItem.title = live ? "停止录制并查看视频" : (phase == .ready ? "查看待保存的录屏…" : "屏幕录制…")
            item.button?.image = live ? NSImage(systemSymbolName:"record.circle.fill", accessibilityDescription:"Glide，正在录屏") : GlideSymbol.image(size:19,template:true)
            item.button?.setAccessibilityLabel(live ? "Glide，正在录屏" : "Glide")
            item.button?.contentTintColor = live ? .systemRed : nil
            item.button?.toolTip = live ? "正在录屏，点击菜单可停止" : "Glide"
        }
        model.notify = { [weak self] message in self?.feedback.show(message) }
        model.selectionForText = { [weak self] text in self?.selectionBar.show(text:text) }
        model.presentSelection = { [weak self] in
            guard let self else { return }
            if let previous = self.previous, previous.isTerminated == false, NSApp.isActive {
                self.dismiss()
                DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { [weak self] in
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == previous.processIdentifier else { return }
                    self?.selectionTools()
                }
            } else { self.selectionTools() }
        }
        model.start()
        model.pickHistory = { [weak self] target in
            guard let self else { return }
            if target != nil { dismiss() }
            clipboardPicker.present(returnTo: target)
        }
        model.openAnnotation = { [weak self] in self?.presentAnnotation() }
        model.prepareCaptureTarget = { [weak self] in
            if let front = NSWorkspace.shared.frontmostApplication,
               front.processIdentifier != ProcessInfo.processInfo.processIdentifier { self?.previous = front }
        }
        model.openQuickAnnotation = { [weak self] region in
            guard let self else { return }
            self.window.orderOut(nil)
            self.annotationWindow?.orderOut(nil)
            self.quickCapture.present(self.model,region:region)
        }
        model.beginQuickRecording = { [weak self] region in
            guard let self else { return }
            self.quickCapture.presentRecording(self.model,region:region)
        }
        model.editorIsVisible = { [weak self] in self?.annotationWindow?.isVisible == true || self?.quickCapture.isVisible == true }
        model.shortcuts.updated = { [weak self] in
            guard let self else { return }
            for (shortcut, entry) in shortcutItems { entry.title = model.shortcuts.menuTitle(shortcut) }
            model.shortcutsUnavailable = model.shortcuts.unavailable.map { self.model.shortcuts.title($0) }
        }
        model.shortcuts.install { [weak self] shortcut in
            guard let self else { return }
            switch shortcut {
            case .history: history()
            case .screenshot: screenshot()
            case .ocr: recognize()
            case .search: commands()
            case .shelf: floatingShelf()
            case .selectionBar: selectionTools()
            case .upload: uploadFiles()
            case .tasks: tasks()
            case .writing: if !quickCapture.isVisible && !model.busy { writing() }
            case .jot: jot()
            }
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.model.shortcuts.foregroundChanged(application?.bundleIdentifier)
        }
        model.shortcuts.foregroundChanged(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.model.shortcuts.retryUnavailable() }
        channelSubscription = model.channels.$channels.combineLatest(model.channels.$current,model.channels.$favorites).sink { [weak self] profiles, current, favorites in
            guard let self else { return }
            channelMenu.removeAllItems()
            for profile in profiles {
                for option in profile.options where favorites.contains(option.id) {
                    let favorite = channelMenu.addItem(withTitle:profile.name + " / " + option.label, action:#selector(selectProviderModel(_:)),keyEquivalent:"")
                    favorite.image = NSImage(systemSymbolName:"star.fill",accessibilityDescription:"常用模型")
                    favorite.target = self
                    favorite.state = profile.id == current && option.id == profile.selectedOption?.id ? .on : .off
                    favorite.representedObject = [profile.id,option.id]
                }
            }
            if !channelMenu.items.isEmpty { channelMenu.addItem(.separator()) }
            for profile in profiles {
                let entry = channelMenu.addItem(withTitle: profile.name, action: #selector(selectChannel(_:)), keyEquivalent: "")
                entry.representedObject = profile.id
                entry.state = current == profile.id ? .on : .off
                entry.target = self
                if profile.options.count > 1 {
                    let models = NSMenu()
                    for option in profile.options {
                        let modelItem = models.addItem(withTitle:option.label + " · " + option.wire.rawValue, action:#selector(selectProviderModel(_:)),keyEquivalent:"")
                        modelItem.representedObject = [profile.id,option.id]
                        modelItem.target = self
                        modelItem.state = profile.id == current && profile.selectedOption?.id == option.id ? .on : .off
                    }
                    entry.submenu = models
                }
            }
            if let active = profiles.first(where: { $0.id == current }) {
                self.channelMenu.supermenu?.items.first(where:{ $0.submenu === self.channelMenu })?.title = "AI · " + active.name + " / " + (active.selectedOption?.label ?? active.model)
            } else {
                channelMenu.supermenu?.items.first(where:{ $0.submenu === self.channelMenu })?.title = "AI 渠道"
            }
            if !profiles.isEmpty { channelMenu.addItem(.separator()) }
            channelMenu.addItem(withTitle:"AI 写作…",action:#selector(writing),keyEquivalent:"").target = self
            channelMenu.addItem(withTitle:"查看用量…",action:#selector(usage),keyEquivalent:"").target = self
            channelMenu.addItem(withTitle: "管理 AI 渠道…", action: #selector(channels), keyEquivalent: "").target = self
        }
        NSApp.servicesProvider = self
        ready = true
        if pending.isEmpty {
            if model.needsGuide { model.beginGuide(resuming: true) } else { show(.home) }
        } else { handle(pending); pending.removeAll() }
    }
    func show(_ page: Page) {
        utilities.close(restore:false)
        if model.page == .shots && page != .shots { model.cancelPendingCapture() }
        if !NSApp.isActive { previous = NSWorkspace.shared.frontmostApplication }
        model.annotation.commitInput()
        quickCapture.close()
        annotationWindow?.orderOut(nil)
        model.commandOpen = false
        if model.page != page { model.status = ""; model.templateDirectory = nil }
        model.page = page
        NSApp.activate()
        window.title = page == .home ? "Glide" : page.rawValue + " · Glide"
        window.makeKeyAndOrderFront(nil)
        if page == .history {
            model.refreshHistory()
            DispatchQueue.main.async { NotificationCenter.default.post(name: .init("MacKitHistoryShown"), object: nil) }
        }
    }
    func dismiss() {
        utilities.close(restore:false)
        if model.page == .shots { model.cancelPendingCapture() }
        model.annotation.commitInput()
        model.shortcuts.stopListening()
        quickCapture.close()
        let active = NSApp.isActive
        annotationWindow?.orderOut(nil)
        window.orderOut(nil)
        if active {
            if !model.shots.pin.isVisible { NSApp.hide(nil) }
            if let previous, !previous.isTerminated { previous.activate(options: []) }
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.clipBatch.busy { model.notify("请等待多图处理完成。"); return .terminateCancel }
        if model.content.pending { model.notify("请等剪贴板操作完成再退出。"); return .terminateCancel }
        if !model.meetings.prepareToTerminate() { show(.meetings); return .terminateCancel }
        if model.routines.organizer.moving { show(.routines); model.status = "正在移动文件，请完成后再退出。"; return .terminateCancel }
        switch model.recorder.phase {
        case .recording:
            model.recorder.stop()
            show(.video)
            return .terminateCancel
        case .starting, .stopping, .saving:
            show(.video)
            return .terminateCancel
        case .idle, .ready:
            if model.busy {
                model.status = "正在处理截图。请完成选区或按 Esc 取消后退出。"
                return .terminateCancel
            }
            if model.fileOrganizer.busy || model.shelf.working {
                show(model.fileOrganizer.busy ? .files : .shelf)
                model.status = "文件处理正在进行，请完成或取消当前操作后退出。"
                return .terminateCancel
            }
            if model.screenshotSave != nil {
                show(.shots)
                return .terminateCancel
            }
            if model.annotation.isExporting {
                presentAnnotation()
                return .terminateCancel
            }
            if model.reader.exporting {
                show(.reader)
                model.status = "正在导出 PDF。完成后可退出工具箱。"
                return .terminateCancel
            }
            if model.images.working || model.images.pdf.working {
                show(.images)
                model.status = "正在导出图片。完成后可退出工具箱。"
                return .terminateCancel
            }
            model.annotation.commitInput()
            if model.annotation.hasUnexportedChanges {
                let alert = NSAlert()
                alert.messageText = "退出并丢弃未导出的标注？"
                alert.addButton(withTitle: "返回标注")
                alert.addButton(withTitle: "丢弃并退出")
                if alert.runModal() != .alertSecondButtonReturn { presentAnnotation(); return .terminateCancel }
            }
            return .terminateNow
        }
    }
    func windowDidResignKey(_ notification: Notification) { model.shortcuts.stopListening() }
    func applicationWillTerminate(_ notification: Notification) {
        model.uploads.cleanUp()
        model.reader.edits.flush()
        model.shots.archive.flush()
        model.flushClipboardHistory()
    }
    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === window {
            if model.page == .shots { model.cancelPendingCapture() }
            model.commandOpen = false
        }
        model.annotation.commitInput()
        model.shortcuts.stopListening()
    }
    func applicationDidResignActive(_ notification: Notification) { model.shortcuts.stopListening() }
    func applicationDidBecomeActive(_ notification: Notification) {
        model.finderEnabled = FIFinderSyncController.isExtensionEnabled
        model.accessibilityAllowed = AXIsProcessTrusted()
        model.recorder.refreshPermissionNotice()
        if model.page == .shots && model.captureNeedsPermission && model.screenAccessCheck() {
            model.continuePendingCapture()
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard ready else { return true }
        // Reopening from Finder or the Dock must not put the workbench over
        // an active selection or dismiss the editor that the user is using.
        guard !model.busy else { return false }
        if quickCapture.isVisible { NSApp.activate(); quickCapture.bringForward(); return false }
        if let editor = annotationWindow, editor.isVisible {
            NSApp.activate()
            editor.makeKeyAndOrderFront(nil)
            return false
        }
        if window.isVisible {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return false
        }
        show(model.guideStep != nil ? .setup : .home)
        return false
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        if ready { handle(urls) } else { pending.append(contentsOf: urls) }
    }
    func handle(_ urls: [URL]) {
        for url in urls {
            if url.isFileURL, ["md", "markdown"].contains(url.pathExtension.lowercased()) {
                show(.reader)
                model.reader.open(url)
                continue
            }
            if url.scheme == "mackit-local", url.host == "action" { model.openLocalAction(url); continue }
            guard url.scheme == "mackit-local",
                  let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { continue }
            switch url.host {
            case "create":
                guard let type = params.first(where: { $0.name == "type" })?.value.flatMap(Template.init(rawValue:)),
                      let path = params.first(where: { $0.name == "directory" })?.value, path.hasPrefix("/") else { continue }
                show(.files)
                model.newFile(type, directory: URL(fileURLWithPath: path, isDirectory: true), fromFinder: true)
            case "templates":
                guard let path = params.first(where: { $0.name == "directory" })?.value, path.hasPrefix("/") else { continue }
                show(.files)
                model.templateDirectory = URL(fileURLWithPath: path, isDirectory: true)
            case "paste-file", "finder-tools":
                let paths = params.filter { $0.name == "file" }.compactMap(\.value)
                guard !paths.isEmpty, paths.count <= 256,
                      paths.allSatisfy({ $0.hasPrefix("/") && !$0.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) }) else { continue }
                let files = paths.map { URL(fileURLWithPath:$0).standardizedFileURL }
                if url.host == "paste-file" {
                    guard files.count == 1 else { continue }
                    model.pasteToFile(directory:files[0])
                } else { model.showFinderActions(files) }
            case "read", "convert", "organize":
                let paths = params.filter { $0.name == "file" }.compactMap(\.value).filter { $0.hasPrefix("/") }
                let files = paths.map { URL(fileURLWithPath: $0) }
                guard let first = files.first else { continue }
                if url.host == "organize" {
                    show(.files)
                    model.fileOrganizer.load(files)
                } else if url.host == "read" {
                    show(.reader)
                    model.reader.open(first)
                } else {
                    show(.images)
                    if model.images.working { model.status = "请等当前批次导出完成，再添加图片。" }
                    else { model.images.add(files) }
                }
            default: continue
            }
        }
    }
    @objc func uploadFiles() { model.uploads.present(model) }
    @objc func selectionTools() { selectionBar.showSelection() }
    @objc func meetingPage() { show(.meetings) }
    @objc func smartClip() { model.openQuickContent() }
    @objc func openSelectionBar(_ board:NSPasteboard, userData:String?, error:AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = board.string(forType:.string), !text.isEmpty else { error.pointee = "请先选择文字。" as NSString;return }
        selectionBar.show(text:text)
    }
    @objc func prepareSelectedText(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let name = userData, let action = AIWritingAction(rawValue:name),
              let text = pasteboard.string(forType:.string), !text.isEmpty else {
            error.pointee = "请选择要处理的文字。" as NSString
            return
        }
        model.channels.prepareWriting(text,action:action)
        show(.channels)
    }
    @objc func home() { show(.home) }
    @objc func tasks() {
        if !quickCapture.isVisible { utilities.tasks(model) }
    }
    @objc func jot() {
        if !quickCapture.isVisible { utilities.jot(model) }
    }
    @objc func commands() {
        guard !model.busy, !quickCapture.isVisible, NSApp.modalWindow == nil else { return }
        let target = NSApp.isActive ? nil : NSWorkspace.shared.frontmostApplication
        if window.isKeyWindow {
            if model.commandOpen { model.commandOpen = false }
            else { model.openCommands(returnTo:target) }
        } else {
            if let target { previous = target }
            utilities.commands(model,returnTo:target)
        }
    }
    @objc func recordingMenu() {
        if model.recorder.isRecording { model.recorder.stop() }
        show(.video)
    }
    @objc func floatingShelf() { model.shelf.showFloating() }
    @objc func history() { clipboardPicker.present() }
    @objc func files() { show(.files) }
    @objc func screenshot() { model.primaryCapture() }
    @objc func recognize() { model.capture(.recognize) }

    @objc func about() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(nil)
    }
    @objc func settings() { show(.setup) }
    @objc func desk() { show(.utilities) }
    @objc func channels() { model.channels.section = .providers; show(.channels) }
    @objc func usage() { model.channels.section = .usage; show(.channels) }
    @objc func writing() { model.channels.section = .writing; show(.channels) }
    @objc func selectChannel(_ item: NSMenuItem) {
        if let id = item.representedObject as? UUID, id != model.channels.current {
            model.channels.select(id)
            announceChannel()
        }
    }
    @objc func selectProviderModel(_ item: NSMenuItem) {
        guard let ids = item.representedObject as? [UUID], ids.count == 2 else { return }
        model.channels.select(ids[0]); model.channels.selectModel(ids[1]); announceChannel()
    }
    private func announceChannel() {
        if let profile = model.channels.active { feedback.show("新请求将使用 " + profile.name + " / " + profile.model) }
    }
    func presentAnnotation() {
        if !NSApp.isActive { previous = NSWorkspace.shared.frontmostApplication }
        if annotationWindow == nil {
            let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 700, height: 500),
                                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            panel.delegate = self
            panel.title = "截图标注"
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.contentMinSize = NSSize(width:500,height:248)
            panel.contentView = NSHostingView(rootView: AnnotationPanel(model: model.annotation, capture: { [weak self] in
                self?.model.capture(.annotate)
            }, onCopy: { [weak self] in self?.model.returnAfterAnnotation() },board:model.board).padding(9).tint(GlideStyle.accent).onExitCommand { [weak self] in
                guard let self else { return }
                if self.model.annotation.scanningPrivacy { self.model.annotation.stopPrivacyScan() }
                else { self.dismiss() }
            })
            annotationWindow = panel
        }
        guard let panel = annotationWindow else { return }
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main,
           let image = model.annotation.image {
            let space = screen.visibleFrame.insetBy(dx: 22, dy: 22)
            let chromeWidth: CGFloat = 44, chromeHeight: CGFloat = 141
            let titleHeight = panel.frame.height-panel.contentRect(forFrameRect:panel.frame).height
            let availableHeight = max(1,space.height-titleHeight-chromeHeight)
            let factor = min(1/screen.backingScaleFactor,(space.width-chromeWidth)/CGFloat(image.width),
                             availableHeight/CGFloat(image.height))
            let content = CGSize(width:min(space.width,max(panel.contentMinSize.width,CGFloat(image.width)*factor+chromeWidth)),
                                 height:min(space.height-titleHeight,max(panel.contentMinSize.height,CGFloat(image.height)*factor+chromeHeight)))
            var frame = panel.frameRect(forContentRect:CGRect(origin:.zero,size:content))
            frame.origin = CGPoint(x:space.midX-frame.width/2,y:space.midY-frame.height/2)
            panel.setFrame(frame,display:true)
        }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

}
