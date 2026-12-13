import Carbon
import SwiftUI
import AppKit
import ApplicationServices

struct SetupPanel: View {
    @ObservedObject var model: Workbench
    @ObservedObject var shortcuts: ShortcutSettings

    var body: some View {
        GeometryReader { bounds in
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let step = model.guideStep {
                    HStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { index in
                            Capsule().fill(index <= step ? GlideStyle.accent : .secondary.opacity(0.2)).frame(width: 32, height: 3)
                        }
                        Text("\(step + 1) / 4").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("跳过引导") { model.finishGuide() }.buttonStyle(.borderless)
                    }
                    Text(["设成你习惯的快捷键", "找回刚才复制的内容", "给截图加上标注", "在 Finder 新建文件"][step]).font(.system(size:16,weight:.medium))
                    if step == 0 { keyControls; captureChoice }
                    else if step == 1 { clipboardControls }
                    else if step == 2 { trial }
                    else { finderTrial }
                    if step > 0 && model.guideEvidence.contains(step) {
                        Label("已完成这项练习", systemImage: "checkmark.circle.fill").foregroundStyle(GlideStyle.accent)
                    }
                    Divider()
                    HStack {
                        if step > 0 { Button("上一步") { shortcuts.stopListening(); model.guideStep = step - 1 } }
                        Spacer()
                        Button(step == 3 ? "进入工作台" : "下一步") {
                            shortcuts.stopListening()
                            if step < 3 { model.guideStep = step + 1 } else { model.finishGuide() }
                        }.buttonStyle(GlidePrimaryStyle())
                    }
                } else {
                    Text("全局快捷键").font(.headline)
                    keyControls
                    captureChoice
                    pauseControls
                    Divider()
                    Text("剪贴板").font(.headline)
                    clipboardControls
                    Divider()
                    PreferencesTransfer(bench: model)
                    AutomationActionsCard(bench:model)
                    HStack {
                        Button("重新查看开始指南") { model.beginGuide(resuming: false) }
                        Button("管理 Finder 扩展") { model.manageExtension() }
                    }
                }
            }.padding(.bottom, 6)
        }.frame(width: bounds.size.width, height: bounds.size.height)
        }.onDisappear { shortcuts.stopListening() }
        .sheet(isPresented:$model.shortcutCard) {
            VStack(alignment:.leading,spacing:12) {
                Text("全局快捷键").font(.title3.bold())
                ForEach(ShortcutAction.allCases) { action in
                    HStack { Text(action.name); Spacer(); Text(shortcuts.title(action)).monospaced() }
                }
                Divider()
                HStack { Text("剪贴板快选"); Spacer(); Text("⌘Y 预览　⌘L 预览划词　⇧↩ 只复制") }
                HStack { Text("提取文字"); Spacer(); Text("⌥↩ 纯文本或图片文字") }
                HStack { Text("标注画布"); Spacer(); Text("⌘↩ 复制　⇧⌘S 复制并保存") }
                Button("关闭") { model.shortcutCard = false }.keyboardShortcut(.defaultAction)
            }.padding(18).frame(width:390).onExitCommand { model.shortcutCard = false }
        }
    }

    private var keyControls: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Picker("方案预览", selection: $shortcuts.previewScheme) {
                    ForEach(ShortcutScheme.allCases) { Text($0.rawValue).tag($0) }
                }.fixedSize()
                Spacer()
                Button("应用整套") { shortcuts.applyPreview() }
            }.padding(.vertical, 8)
            Text(ShortcutAction.allCases.map { $0.name + " " + shortcuts.previewScheme.key(for: $0).title }.joined(separator: "　"))
                .font(.caption).foregroundStyle(.secondary).padding(.bottom, 6)
            Divider()
            ForEach(ShortcutAction.allCases) { action in
                HStack {
                    Text(action.name)
                    Spacer()
                    if shortcuts.unavailable.contains(action) { Text("已被占用").foregroundStyle(.orange).font(.caption) }
                    Button(shortcuts.editing == action ? "请按组合键…  Esc 取消" : shortcuts.title(action)) {
                        if shortcuts.editing == action { shortcuts.stopListening() } else { shortcuts.listen(for: action) }
                    }.font(.system(size: 12, weight: .medium, design: .monospaced))
                    .help("点按后录入新组合键")
                    if shortcuts.keys[action] != action.original {
                        Button { shortcuts.assign(action.original, to: action) } label: { Image(systemName: "arrow.counterclockwise") }
                            .buttonStyle(.borderless).help("恢复默认")
                    }
                }.frame(height: 36)
                if action != .search { Divider() }
            }
            if !shortcuts.issue.isEmpty { Text(shortcuts.issue).foregroundStyle(.orange).font(.callout).padding(.vertical, 5) }
            if !shortcuts.unavailable.isEmpty {
                HStack {
                    Text("退出占用组合键的应用后可重新检测。").font(.caption).foregroundStyle(.secondary)
                    Button("重新检测") { shortcuts.retryUnavailable() }
                }.padding(.top, 8)
            }
            Text("点按右侧组合键，再按下你想用的键。").font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
        }.padding(.horizontal, 14).padding(.vertical, 5)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
    }

    private var pauseControls: some View {
        DisclosureGroup("按应用暂停快捷键") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(shortcuts.pausedApps.keys.sorted(), id: \.self) { id in
                    Text(id).font(.caption).textSelection(.enabled)
                    HStack {
                        ForEach(ShortcutAction.allCases) { action in
                            Toggle(action.name, isOn: Binding(get: { shortcuts.pausedApps[id]?.contains(action.rawValue) == true },
                                                           set: { shortcuts.setPause(app: id, action: action, enabled: $0) }))
                        }
                    }.toggleStyle(.checkbox)
                }
                Button("选择应用…") { shortcuts.chooseAppToPause() }
                Text("切回其他应用后自动恢复。").font(.caption).foregroundStyle(.secondary)
            }.padding(.top, 6)
        }
    }
    private var finderTrial: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("在 Finder 打开一个文件夹，右键空白处，选择「新建文件 → Markdown」，确认文件名并创建。")
            HStack {
                Button("管理 Finder 扩展") { model.manageExtension() }
                Button("打开 Finder") { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser) }
            }
            Text("创建成功后回来继续。也可以跳过练习。").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var captureChoice: some View {
        HStack(spacing: 10) {
            Text("截图后").font(.headline)
            Picker("截图后", selection: $model.annotateByDefault) {
                Text("打开标注").tag(true)
                Text("直接复制").tag(false)
            }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 240)
            Spacer()
            Button("改用 ⌥⇧4") {
                shortcuts.assign(KeyChord(code: 21, mods: UInt32(optionKey | shiftKey)), to: .screenshot)
            }.help("把区域截图改为 Option + Shift + 4")
        }
    }
    private var clipboardControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("记录剪贴板历史", isOn: $model.recording).toggleStyle(.switch)
            Text("按 \(shortcuts.title(.history)) 呼出历史，输入关键词，用 ↑ ↓ 选择，⌘Y 预览，回车取回。")
                .font(.callout).foregroundStyle(.secondary)
            Toggle("回车后粘贴到原应用", isOn: $model.autoPaste).toggleStyle(.switch)
            if model.autoPaste {
                HStack {
                    Image(systemName: model.accessibilityAllowed ? "checkmark.circle.fill" : "keyboard")
                    Text(model.accessibilityAllowed ? "辅助功能已授权" : "自动粘贴和跨应用划词需要辅助功能权限").font(.callout)
                    Spacer()
                    if !model.accessibilityAllowed { Button("打开权限设置") { model.openAccessibility() } }
                }
                Text("⇧↩ 仅复制，⌥↩ 取回纯文本或图片中的文字。没有辅助功能权限时，可按 ⌘V 手动粘贴。").font(.caption).foregroundStyle(.secondary)
            }
            if model.guideStep == 1 && model.recording {
                HStack {
                    Text("练习文本：周五的工作坊").font(.callout)
                    Button("复制练习文本") { model.copy("周五的工作坊", returnToApp: false) }
                }
            }
            if model.guideStep == nil {
                Text("在其他应用里选中文字，按 \(shortcuts.title(.selectionBar)) 划词。未授权时先复制，再点「使用已复制的文字」。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Button("打开剪贴板快选") { model.pickHistory(nil) }
            if model.guideStep == nil { ClipboardRetentionControls(model: model) }
        }
    }
    private var trial: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("用箭头指向标题，遮住示例邮箱，按 ⌘↩ 复制。", systemImage: "pencil.and.outline")
            Text("需要同时留一份 PNG 时按 ⇧⌘S，首次使用可选择保存位置。").font(.callout).foregroundStyle(.secondary)
            Button("打开练习图片") { model.openPractice() }.buttonStyle(GlidePrimaryStyle())
            Divider()
            Text("实际截屏时，按 \(shortcuts.title(.screenshot)) 拖出选区。首次截屏时 macOS 会提示授权。")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("截取屏幕并标注") { model.startGuideCapture() }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
    }
}

enum AnnotationPractice {
    static func image() -> Data? {
        let image = NSImage(size: NSSize(width: 760, height: 350))
        image.lockFocus()
        NSColor(white: 0.97, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: image.size)).fill()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: CGRect(x: 34, y: 34, width: 692, height: 282), xRadius: 16, yRadius: 16).fill()
        func draw(_ text: String, y: CGFloat, size: CGFloat, bold: Bool = false) {
            (text as NSString).draw(at: CGPoint(x: 70, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
                .foregroundColor: NSColor(srgbRed: 0.14, green: 0.26, blue: 0.23, alpha: 1)
            ])
        }
        draw("工作坊报名确认", y: 225, size: 34, bold: true)
        draw("场次    产品设计工作坊", y: 163, size: 21)
        draw("邮箱    sample@example.com", y: 116, size: 21)
        draw("状态    已预留席位", y: 69, size: 21)
        image.unlockFocus()
        return image.tiffRepresentation
    }
}
