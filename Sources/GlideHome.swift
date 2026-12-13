import SwiftUI

struct GlideHome: View {
    @ObservedObject var model: Workbench
    @ObservedObject var shots: ScreenshotSession
    @ObservedObject var shortcuts: ShortcutSettings
    private var actions: [ToolCommand] {
        var seen = Set<ToolCommand>()
        let pinned = model.pinnedCommands.compactMap(ToolCommand.init(rawValue:))
        let defaults: [ToolCommand] = [.snapshot,.history,.smartClip,.pasteFile,.upload,.createFile]
        return Array((pinned + defaults).filter { seen.insert($0).inserted }.prefix(6))
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:17) {
                TodayBoard(book:model.today,keys:shortcuts,edit:model.showJot)
                Divider()
                VStack(alignment:.leading,spacing:5) {
                    Text("常用操作").font(.system(size:13,weight:.semibold))
                        .padding(.bottom,3)
                    LazyVGrid(columns:[GridItem(.flexible(),spacing:20),GridItem(.flexible())],spacing:0) {
                        ForEach(actions) { action in
                            VStack(spacing:0) {
                                Button {
                                    if action == .history { model.recordCommand(action); model.pickHistory(nil) }
                                    else { action.run(in:model) }
                                } label: {
                                    HStack(spacing:10) {
                                        Image(systemName:action.page.icon).font(.system(size:16,weight:.regular)).frame(width:20)
                                        Text(actionTitle(action)).font(.system(size:13))
                                        Spacer(minLength:0)
                                        if let chord = action == .floatingShelf ? shortcuts.title(.shelf) : action.keys(shortcuts) {
                                            Text(chord).font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary)
                                        } else {
                                            Image(systemName:"chevron.right").font(.system(size:9)).foregroundStyle(.tertiary)
                                        }
                                    }.padding(.horizontal,7).frame(height:34)
                                }.buttonStyle(GlideRowStyle()).disabled(action.page == .shots && model.busy)
                                Divider()
                            }
                        }
                    }
                }
                BatchActivity(images:model.images,pdf:model.images.pdf,shelf:model.shelf,show:model.show)
                VStack(alignment:.leading,spacing:4) {
                    HStack {
                        Text("最近结果").font(.system(size:13,weight:.semibold))
                        Spacer()
                        if model.otherResults.count > 4 || shots.recent.count > 2 {
                            Menu("全部") {
                                ForEach(shots.recent) { item in Button("截图 · " + item.date.formatted(date:.abbreviated,time:.standard) + " · " + item.dimensions) { open(item) } }
                                ForEach(model.otherResults) { entry in Button(entry.url.lastPathComponent) { reveal(entry) } }
                            }.menuStyle(.borderlessButton).fixedSize()
                        }
                    }
                    Divider().padding(.top,6)
                    if shots.recent.isEmpty && model.otherResults.isEmpty {
                        HStack(spacing:9) { Image(systemName:"tray"); Text("导出的截图和文件会显示在这里。") }
                            .font(.system(size:12)).foregroundStyle(.secondary).frame(height:34)
                    } else {
                        ForEach(Array(shots.recent.prefix(2))) { result in
                            RecentCaptureRow(result:result, model:model, reveal:reveal)
                        }
                        ForEach(Array(model.otherResults.prefix(4))) { entry in
                            Button { reveal(entry) } label: {
                                HStack(spacing:10) {
                                    Image(systemName:"doc").foregroundStyle(.secondary).frame(width:34)
                                    Text(entry.url.lastPathComponent).font(.system(size:13)).lineLimit(1)
                                    Spacer()
                                    Text(entry.url.deletingLastPathComponent().lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    Image(systemName:"folder").font(.caption).foregroundStyle(.secondary)
                                }.padding(.horizontal,6).frame(height:35)
                            }.buttonStyle(GlideRowStyle()).help("在 Finder 中显示 " + entry.url.path)
                        }
                    }
                }
            }.padding(.horizontal,2).padding(.bottom,10)
        }
    }
    private func actionTitle(_ action: ToolCommand) -> String {
        switch action {
        case .snapshot: return "截取屏幕"
        case .history: return "找回复制内容"
        case .floatingShelf: return "浮动暂存架"
        default: return action.title
        }
    }
    private func open(_ shot: ScreenshotResult) {
        model.openScreenshotResult(shot.id)
    }
    private func reveal(_ file: ShelfEntry) {
        guard file.stillAtPath else { model.status = "文件已移动或替换，请在 Finder 重新定位。"; return }
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }
}

private struct RecentCaptureRow: View {
    let result: ScreenshotResult
    let model: Workbench
    let reveal: (ShelfEntry) -> Void

    var body: some View {
        HStack(spacing: 7) {
            Button { model.editScreenshot(result.id) } label: {
                HStack(spacing: 12) {
                    Group {
                        if let image = result.thumbnail { Image(nsImage:image).resizable().scaledToFit() }
                        else { Image(systemName:"photo").foregroundStyle(.secondary) }
                    }
                    .frame(width: 68, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(result.savedFile?.url.lastPathComponent ?? "截图")
                            .font(.system(size:13, weight:.medium)).lineLimit(1).truncationMode(.middle)
                        Text(result.dimensions + "   ·   " + result.date.formatted(date:.abbreviated, time:.standard))
                            .font(.system(size:11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6).frame(height: 56)
            }
            .buttonStyle(GlideRowStyle())
            .onDrag { result.dragProvider() }
            .help("点击标注导出图，或将图片拖入其他应用")
            .accessibilityLabel("标注导出的截图，" + result.dimensions)
            if let file = result.savedFile {
                Button { reveal(file) } label: {
                    Image(systemName: "folder").frame(width: 28, height: 28)
                }.buttonStyle(GlideRowStyle()).help("在 Finder 中显示 " + file.url.path).accessibilityLabel("在 Finder 中显示")
            }
            Button { model.copyScreenshot(id: result.id, feedback: true) } label: {
                Label("复制",systemImage:"doc.on.doc").font(.system(size:12)).padding(.horizontal,8).frame(height:28)
            }.buttonStyle(GlideRowStyle()).help("复制这张截图").accessibilityLabel("复制这张截图")
            Menu {
                Button("在导出图上标注") { model.editScreenshot(result.id) }
                Button("贴到屏幕上") { model.shots.pin.show(result.png) }
                Button("查看截图图库") { model.openScreenshotResult(result.id) }
            } label: { Image(systemName:"ellipsis").frame(width:20,height:24) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("更多截图操作").help("更多截图操作")
        }.padding(.vertical,3)
    }
}
