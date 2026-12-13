import AppKit
import SwiftUI
import Combine

enum QuickCaptureMode: String, CaseIterable {
    case screenshot = "截图", scrolling = "滚动截图", recording = "录屏"
    var symbol: String {
        switch self {
        case .screenshot: return "viewfinder"
        case .scrolling: return "arrow.down.square"
        case .recording: return "record.circle"
        }
    }
}

/// Positions controls next to a selection while keeping them on the same display.
enum CaptureToolbarLayout {
    static func frame(selection: CGRect, bounds: CGRect, size: CGSize) -> CGRect {
        let width = min(size.width, max(1,bounds.width-16))
        let height = min(size.height,max(1,bounds.height-16))
        let x = min(max(bounds.minX+8,selection.maxX-width),bounds.maxX-width-8)
        let below = selection.minY-height-10
        let above = selection.maxY+10
        let y = below >= bounds.minY+8 ? below :
            (above+height <= bounds.maxY-8 ? above : max(bounds.minY+8,bounds.maxY-height-8))
        return CGRect(x:x,y:y,width:width,height:height)
    }
}

final class QuickCaptureWindow: NSPanel {
    weak var captureModel: AnnotationModel?
    var dismissCapture: (() -> Void)?
    var saveCapture: (() -> Void)?
    var dualCapture: (() -> Void)?
    var copyCapture: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command,.control,.option,.shift])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            if !event.isARepeat { dismissCapture?() }
            return true
        }
        if captureModel?.isExporting == false, modifiers == [.command,.shift],
           event.charactersIgnoringModifiers?.lowercased() == "s", let dualCapture {
            if !event.isARepeat { dualCapture() }
            return true
        }
        if captureModel?.isExporting == false, modifiers == .command {
            if event.charactersIgnoringModifiers?.lowercased() == "s", let saveCapture { saveCapture(); return true }
            if event.keyCode == 36, let copyCapture { copyCapture(); return true }
            if event.charactersIgnoringModifiers?.lowercased() == "c",
               !(firstResponder is NSTextView), !(firstResponder is NSTextField), let copyCapture {
                if !event.isARepeat { copyCapture() }
                return true
            }
        }
        return super.performKeyEquivalent(with:event)
    }
    override func keyDown(with event: NSEvent) {
        // A newly presented borderless panel may receive its first key before
        // SwiftUI has attached the canvas responder. Keep tool keys usable then.
        if let model = captureModel, !model.isExporting,
           !(firstResponder is NSTextView), !(firstResponder is NSTextField),
           event.modifierFlags.intersection([.command,.control,.option]).isEmpty,
           let key = event.charactersIgnoringModifiers?.uppercased(),
           let tool = AnnotationTool.allCases.first(where:{ $0.shortcut == key }) {
            model.chooseTool(tool); return
        }
        super.keyDown(with:event)
    }
}

final class QuickCaptureController {
    private(set) var panel: NSPanel?
    private var screenObserver: NSObjectProtocol?
    private var recorderSubscription: AnyCancellable?
    var isVisible: Bool { panel?.isVisible == true }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        recorderSubscription = nil
    }

    func bringForward() { panel?.makeKeyAndOrderFront(nil) }

    func present(_ bench: Workbench, region: ScreenRegion) {
        close()
        guard let screen = NSScreen.screens.first(where:{ ScreenRegion.displayID($0) == region.displayID }),
              region.captureRect() != nil else { bench.show(.shots); return }
        let p = QuickCaptureWindow(contentRect:screen.frame,styleMask:.borderless,backing:.buffered,defer:false)
        p.title = "就地截图标注"
        p.captureModel = bench.annotation
        p.dismissCapture = { [weak self,weak bench] in
            guard let bench, !bench.annotation.isExporting, bench.annotation.confirmReplacement() else { return }
            bench.annotation.stopPrivacyScan()
            self?.close(); bench.dismiss()
        }
        p.saveCapture = { [weak bench] in bench?.annotation.save() }
        p.dualCapture = { [weak bench] in
            guard let bench else { return }
            bench.annotation.copyAndSave(to:bench.board) { bench.returnAfterAnnotation() }
        }
        p.copyCapture = { [weak bench] in
            guard let bench else { return }
            bench.annotation.copyForUser(to:bench.board) { bench.returnAfterAnnotation() }
        }
        p.setFrame(screen.frame,display:false)
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView:QuickCaptureView(bench:bench,model:bench.annotation,
            region:region,size:screen.frame.size,close:{ [weak self] in
                guard !bench.annotation.isExporting, bench.annotation.confirmReplacement() else { return }
                bench.annotation.stopPrivacyScan()
                self?.close(); bench.dismiss()
            }, change:{ [weak self] mode in
                guard !bench.annotation.isExporting, bench.annotation.confirmReplacement() else { return }
                bench.annotation.stopPrivacyScan()
                self?.close(); bench.dismiss()
                if mode == .scrolling { bench.shots.scroller.begin(bench,region:region) }
                else if mode == .recording { bench.beginQuickRecording?(region) }
            }).tint(GlideStyle.accent))
        panel = p
        screenObserver = NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main) { [weak self,weak bench] _ in
            self?.close(); bench?.show(.shots)
        }
        NSApp.unhide(nil)
        NSApp.activate()
        p.makeKeyAndOrderFront(nil)
        bench.annotation.focusRequest = UUID()
    }

    func presentRecording(_ bench: Workbench, region: ScreenRegion) {
        guard bench.recorder.useRegion(region) else { bench.show(.video); return }
        close()
        guard let screen = NSScreen.screens.first(where:{ ScreenRegion.displayID($0) == region.displayID }) else { return }
        let area = region.localRect.offsetBy(dx:screen.frame.minX,dy:screen.frame.minY)
        let f = CaptureToolbarLayout.frame(selection:area,bounds:screen.visibleFrame,size:CGSize(width:430,height:124))
        let p = QuickCaptureWindow(contentRect:f,styleMask:[.titled,.utilityWindow],backing:.buffered,defer:false)
        p.title = "录制所选区域"
        p.dismissCapture = { [weak self,weak bench] in self?.close(); bench?.dismiss() }
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.contentView = NSHostingView(rootView:QuickRecordingView(recorder:bench.recorder,close:{ [weak self] in self?.close(); bench.dismiss() }).tint(GlideStyle.accent).padding(14))
        panel = p
        recorderSubscription = bench.recorder.$phase.receive(on:RunLoop.main).sink { [weak self,weak bench] phase in
            if phase == .ready { self?.close(); bench?.show(.video) }
        }
        NSApp.unhide(nil)
        NSApp.activate()
        p.makeKeyAndOrderFront(nil)
    }
    deinit { close() }
}

struct QuickCaptureView: View {
    let bench: Workbench
    @ObservedObject var model: AnnotationModel
    let region: ScreenRegion
    let size: CGSize
    let close: () -> Void
    let change: (QuickCaptureMode) -> Void
    private var rect: CGRect { region.localRect }
    private var toolbar: CGRect { CaptureToolbarLayout.frame(selection:rect,bounds:CGRect(origin:.zero,size:size),size:CGSize(width:658,height:106)) }

    var body: some View {
        ZStack(alignment:.topLeading) {
            Path { p in
                p.addRect(CGRect(origin:.zero,size:size))
                p.addRect(CGRect(x:rect.minX,y:size.height-rect.maxY,width:rect.width,height:rect.height))
            }.fill(Color.black.opacity(0.18),style:FillStyle(eoFill:true)).allowsHitTesting(false)
            AnnotationCanvas(model:model,board:bench.board,focusRequest:model.focusRequest,
                onCopy:{ bench.returnAfterAnnotation() },inset:0)
                .frame(width:rect.width,height:rect.height)
                .background(Color.white)
                .overlay(Rectangle().stroke(Color.white.opacity(0.9),lineWidth:1).allowsHitTesting(false))
                .position(x:rect.midX,y:size.height-rect.midY)
            ViewThatFits(in:.horizontal) {
                controls
                ScrollView(.horizontal,showsIndicators:true) { controls.fixedSize(horizontal:true,vertical:false) }
            }.frame(width:toolbar.width,height:toolbar.height)
                .background(GlideStyle.surface,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.primary.opacity(0.12)))
                .shadow(color:.black.opacity(0.18),radius:12,y:4)
                .position(x:toolbar.midX,y:size.height-toolbar.midY)
        }
        .frame(width:size.width,height:size.height)
        .onExitCommand {
            if model.scanningPrivacy { model.stopPrivacyScan() }
            else { close() }
        }
    }

    private var controls: some View {
        VStack(spacing:5) {
            HStack(spacing:3) {
                ForEach(AnnotationTool.allCases,id:\.self) { tool in
                    toolButton(tool.rawValue,tool.symbol,selected:model.tool == tool) {
                        model.chooseTool(tool)
                    }.help(tool.rawValue+"（"+tool.shortcut+"）")
                }
                toolButton("智能遮挡","eye.slash") { model.suggestPrivacyBlocks() }.disabled(model.scanningPrivacy)
                Divider().frame(height:16).padding(.horizontal,4)
                toolButton("撤销","arrow.uturn.backward") { model.undo(); model.focusRequest = UUID() }
                    .disabled(!model.canUndo).keyboardShortcut("z",modifiers:.command)
                toolButton("重做","arrow.uturn.forward") { model.redo(); model.focusRequest = UUID() }
                    .disabled(model.redoStack.isEmpty).keyboardShortcut("z",modifiers:[.command,.shift])
                Spacer(minLength:6)
                toolButton("钉在屏幕","pin") { model.pinForUser { bench.returnAfterAnnotation() } }.disabled(model.scanningPrivacy)
                toolButton("保存","square.and.arrow.down") { model.save() }.disabled(model.scanningPrivacy).keyboardShortcut("s",modifiers:.command)
                Button { model.copyForUser(to:bench.board) { bench.returnAfterAnnotation() } } label:{
                    Label("复制",systemImage:"doc.on.doc")
                }.buttonStyle(GlidePrimaryStyle()).disabled(model.scanningPrivacy).keyboardShortcut(.return,modifiers:.command)
                    .help("复制并返回 · ⌘C 或 ⌘↩")
                toolButton("关闭","xmark",action:close)
            }.disabled(model.isExporting)
            Divider()
            HStack(spacing:10) {
                CaptureModeStrip(selected:.screenshot,choose:change)
                Divider().frame(height:16)
                MarkStyleBar(model:model)
                Spacer(minLength:1)
                DualSaveControl(model:model,board:bench.board,onCopy:{ bench.returnAfterAnnotation() })
            }.disabled(model.isExporting)
            HStack(spacing:6) {
                Text(model.exportStatus ?? (model.message.isEmpty ? model.tool.gestureHint : model.message)).lineLimit(1)
                if model.scanningPrivacy {
                    Button("取消识别") { model.stopPrivacyScan() }.help("取消识别（Esc）")
                } else if model.isExporting {
                    Button("取消导出") { model.cancelExport() }
                }
                Spacer(minLength:4)
                Text("\(Int(model.renderedSize.width)) × \(Int(model.renderedSize.height)) px").monospacedDigit().fixedSize()
            }.font(.system(size:11)).foregroundStyle(.secondary).buttonStyle(.plain)
        }.padding(.horizontal,10).padding(.vertical,7)
    }
    private func toolButton(_ title:String,_ symbol:String,selected:Bool = false,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:13,weight:.medium)).frame(width:27,height:27)
                .background(selected ? Color.primary.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:6))
        }.buttonStyle(GlideRowStyle()).accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : []).help(title)
    }
}

private struct QuickRecordingView: View {
    @ObservedObject var recorder: ScreenRecorder
    let close: () -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if recorder.phase == .idle {
                HStack {
                    Toggle("系统声音",isOn:$recorder.captureAudio)
                    Toggle("麦克风",isOn:$recorder.captureMicrophone).disabled(!recorder.supportsMicrophone)
                    Toggle("鼠标",isOn:$recorder.showCursor)
                }.toggleStyle(.checkbox).font(.caption)
                HStack {
                    Button("取消",action:close)
                    if recorder.needsPermission { Button("设置录屏权限") { recorder.openPermissions() } }
                    Spacer()
                    Text("使用刚才的选区").font(.caption).foregroundStyle(.secondary)
                    Button("开始录屏") { recorder.countdown = 3; recorder.start() }.buttonStyle(GlidePrimaryStyle())
                }
            } else {
                HStack {
                    Text(recorder.phase == .recording ? "正在录制" : recorder.remaining > 0 ? "\(recorder.remaining) 秒后开始" : "正在处理…")
                    Spacer()
                    if recorder.phase == .starting { Button("取消") { recorder.cancel() } }
                    if recorder.phase == .recording {
                        Button(recorder.pausedAt == nil ? "暂停" : "继续") { recorder.togglePause() }
                        Button("停止并查看") { recorder.stop() }.buttonStyle(GlidePrimaryStyle())
                    }
                }
            }
            if !recorder.message.isEmpty { Text(recorder.message).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
        }
    }
}
