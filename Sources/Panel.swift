import SwiftUI

struct Panel: View {
    @ObservedObject var model: Workbench
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                navigation
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment:.center,spacing:12) {
                        Text(model.page == .setup && model.guideStep != nil ? "欢迎使用 Glide" : model.page.rawValue)
                            .font(.system(size:20,weight:.semibold)).tracking(-0.4)
                        Spacer()
                        if model.guideStep != nil && model.page != .setup { Button("继续开始指南") { model.show(.setup) } }
                        Group {
                            Button { model.openCommands() } label: {
                                HStack(spacing:6) {
                                    Image(systemName:"magnifyingglass")
                                    Text("搜索").font(.system(size:12))
                                    Text("⌘K").font(.system(size:10,design:.monospaced)).foregroundStyle(.tertiary)
                                }.padding(.horizontal,6).padding(.vertical,4)
                            }.foregroundStyle(.secondary).buttonStyle(GlideRowStyle()).keyboardShortcut("k")
                        }
                    }.padding(.bottom,11)
                    Divider().padding(.bottom,14)
                    Group {
                        switch model.page {
                        case .home:
                            GeometryReader { area in
                                GlideHome(model:model, shots:model.shots, shortcuts:model.shortcuts)
                                    .frame(width:area.size.width,height:area.size.height)
                            }
                        case .history: history
                        case .channels: AIChannelsPanel(model: model.channels)
                        case .meetings: MeetingPanel(model:model.meetings,bench:model)
                        case .routines: RoutinePanel(model:model.routines)
                        case .utilities: DeskPanel(model: model.utilities, board: model.board) { model.copy($0, returnToApp: false) }
                        case .setup: SetupPanel(model: model, shortcuts: model.shortcuts)
                        case .shots: shots
                        case .shelf: FileShelfPanel(model: model.shelf)
                        case .files: files
                        case .video: RecordingPanel(recorder: model.recorder)
                        case .images: ImageToolsPanel(model: model.images)
                        case .reader: MarkdownToolsPanel(model: model.reader)
                        case .text: TextToolsPanel(model: model.textTools, copy: { model.copy($0, returnToApp: false) }, prepareAI: { action, input in
                            model.channels.prepareWriting(input,action:action)
                            model.show(.channels)
                        })
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    if !model.shortcutsUnavailable.isEmpty {
                        HStack {
                            Label("快捷键暂不可用：" + model.shortcutsUnavailable.joined(separator: "、"), systemImage: "exclamationmark.circle")
                            if model.page != .setup { Button("调整快捷键") { model.show(.setup) } }
                        }
                            .font(.caption).foregroundStyle(.secondary).padding(.top, 7)
                    }
                    if !model.status.isEmpty {
                        Label(model.status, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                            .textSelection(.enabled).padding(.top, 7)
                    }
                }.padding(.horizontal,24).padding(.top,17).padding(.bottom,13)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(GlideStyle.surface)
            }
            if model.commandOpen && !model.floatingSearch {
                Color.black.opacity(0.19).onTapGesture { model.commandOpen = false }
                CommandSearch(model: model)
            }
        }
        .tint(GlideStyle.accent)
        .accentColor(GlideStyle.accent)
        .animation(reduceMotion ? nil : .easeOut(duration:0.11),value:model.commandOpen)
        .frame(minWidth: 810, minHeight: 555)
        .onExitCommand {
            if model.commandOpen { model.commandOpen = false }
            else if model.page == .shots && model.annotation.scanningPrivacy { model.annotation.stopPrivacyScan() }
            else { model.dismiss() }
        }
        .alert("清空剪贴板历史？星标文本会保留。", isPresented: $model.clearPrompt) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { model.clearClips() }
        }
    }

    private var navigation: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:9) {
                BrandMark()
                Text("Glide").font(.system(size:18,weight:.semibold)).tracking(-0.6)
            }.padding(.leading,8).frame(height:36).padding(.bottom,9)
            GeometryReader { area in
                ScrollView { VStack(alignment:.leading,spacing:2) {
                    navItem(.home)
                    sectionLabel("采集")
                    ForEach([Page.shots,.history,.video,.meetings]) { navItem($0) }
                    sectionLabel("文件")
                    ForEach([Page.files,.shelf,.images,.reader]) { navItem($0) }
                    sectionLabel("工具")
                    ForEach([Page.text,.channels,.routines,.utilities]) { navItem($0) }
                }.frame(maxWidth:.infinity,alignment:.leading) }
                .frame(width:area.size.width,height:area.size.height)
            }
            Divider().padding(.horizontal,4)
            navItem(.setup)
        }.padding(.horizontal,9).padding(.top,12).padding(.bottom,10)
            .frame(width:151).frame(maxHeight:.infinity).background(GlideStyle.sidebar)
    }
    private func sectionLabel(_ text: String) -> some View {
        Text(text).font(.system(size:10,weight:.medium)).foregroundStyle(.secondary)
            .padding(.leading,9).padding(.top,8).padding(.bottom,3)
    }
    private func navItem(_ page: Page) -> some View {
        Button { model.show(page) } label: {
            HStack(spacing:8) {
                Image(systemName:page.icon).font(.system(size:13,weight:.regular)).frame(width:17)
                Text(page == .reader ? "Markdown" : page.rawValue).font(.system(size:12.5,weight:model.page == page ? .medium : .regular)).lineLimit(1)
                Spacer(minLength:0)
                if page == .history && model.recording {
                    Circle().fill(.secondary).frame(width:4,height:4).accessibilityLabel("记录中")
                }
            }.padding(.horizontal,8).frame(height:28)
            .foregroundStyle(model.page == page ? GlideStyle.accent : Color.primary.opacity(0.8))
            .background(model.page == page ? GlideStyle.accent.opacity(0.09) : .clear,in:RoundedRectangle(cornerRadius:5))
        }.buttonStyle(GlideRowStyle()).accessibilityAddTraits(model.page == page ? .isSelected : [])
    }
    private var history: some View { ClipHistoryPage(model: model) }
    private var files: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                FileOrganizerPanel(model: model.fileOrganizer)
                Divider()
                if let directory = model.templateDirectory {
                    HStack { Label(directory.path, systemImage: "folder").lineLimit(2); Spacer(); Button("清除目标目录") { model.templateDirectory = nil } }
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(Template.allCases, id: \.self) { type in
                        row("doc.text", type.name, "." + type.rawValue, page: .files) { model.newFile(type) }
                    }
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Finder 右键菜单").font(.headline)
                        Text(model.finderEnabled ? "已启用，在文件夹空白处右键即可新建。" : "启用后可在当前文件夹右键新建。").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(model.finderEnabled ? "管理扩展" : "启用扩展…") { model.manageExtension() }
                }.padding(.vertical, 3)
                Divider()
                CustomTemplatePanel(library: model.templateLibrary, create: model.newCustomFile)
            }
        }
    }
    private var shots: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.captureNeedsPermission {
                HStack {
                    Label("截图、滚动和录屏共用录屏权限", systemImage: "display").font(.callout)
                    Spacer()
                    Button("取消") { model.cancelPendingCapture(); model.status = "本次截图已取消。" }
                    Button("重新检查") { model.continuePendingCapture() }
                    Button("设置录屏权限") { model.recorder.openPermissions() }.buttonStyle(GlidePrimaryStyle())
                }.padding(10).background(.background, in: RoundedRectangle(cornerRadius: 9))
            }
            CaptureOptions(shots: model.shots, bench: model)
            AnnotationPanel(model:model.annotation,capture:{ model.capture(.annotate) },
                            onCopy:{ model.returnAfterAnnotation() },board:model.board)
            ScreenshotFlowHost(model: model, workflow:model.workflow)
        }.disabled(model.busy)
    }
    private func row(_ icon: String, _ title: String, _ detail: String, page: Page, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title3).foregroundStyle(page.color).frame(width: 29)
                Text(title).font(.headline)
                Spacer()
                Text(detail).font(.caption.monospaced()).foregroundStyle(.secondary)
            }.padding(14).background(.background, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.1))).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}


private struct ScreenshotFlowHost: View {
    let model: Workbench
    @ObservedObject var workflow: ScreenshotWorkflow
    var body: some View {
        ScreenshotResultRow(shots:model.shots,annotation:model.annotation,bench:model).sheet(isPresented:$workflow.presented) {
            ScreenshotWorkflowSheet(workflow:workflow,bench:model)
        }
    }
}
