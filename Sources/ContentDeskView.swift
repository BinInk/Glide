import AppKit
import SwiftUI
import ImageIO

struct ContentDeskView: View {
    @ObservedObject var desk: ContentDesk
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            if let entry = desk.entry {
                HStack {
                    Label(desk.text?.kind.rawValue ?? entry.kind.rawValue,systemImage:entry.kind.icon)
                        .font(.system(size:15,weight:.medium))
                    Spacer()
                    if let analysis = desk.text {
                        Picker("查看",selection:$desk.choice) {
                            ForEach(analysis.suggestions.indices,id:\.self) { i in Text(analysis.suggestions[i].0).tag(i) }
                        }.labelsHidden().pickerStyle(.segmented).fixedSize()
                        .onChange(of:desk.choice) { _,index in
                            if analysis.suggestions.indices.contains(index) {
                                desk.suffix = analysis.suggestions[index].0.contains("Markdown") || analysis.suggestions[index].0 == "问题报告" ? "md" : analysis.suffix
                                desk.notice = ""; desk.ready = nil
                            }
                        }
                    }
                }
                Group {
                    if entry.kind == .image, let bytes = entry.formats.values.first {
                        ContentImage(bytes:bytes)
                    } else {
                        ScrollView {
                            Text(verbatim:entry.kind == .files ? entry.files.map(\.url.path).joined(separator:"\n") : desk.output)
                                .font(.system(size:13,design:desk.text?.kind == .json || desk.text?.kind == .log ? .monospaced : .default))
                                .lineSpacing(4).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(12)
                        }.id(desk.choice)
                    }
                }.frame(maxWidth:.infinity,minHeight:120,maxHeight:.infinity).background(GlideStyle.field,in:RoundedRectangle(cornerRadius:6))
                if let text = desk.text, !text.warning.isEmpty {
                    Label(text.suggestions[desk.choice].0 == "原文" ? "正在查看原文，复制和保存会包含原始数据。" : text.warning,systemImage:"eye.slash")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if entry.kind != .files {
                    HStack(spacing:8) {
                        TextField("文件名",text:$desk.name).accessibilityLabel("文件名")
                        if entry.kind == .image { Text(".png") }
                        else {
                            Picker("格式",selection:$desk.suffix) {
                                ForEach(["txt","md","json","csv","yaml","swift","js","py","html","css","xml","log"],id:\.self) { Text("."+$0).tag($0) }
                            }.labelsHidden().frame(width:80)
                        }
                        Button { desk.choose() } label: { Label(desk.folder?.url.lastPathComponent ?? "选择位置",systemImage:"folder").lineLimit(1).truncationMode(.middle) }
                            .frame(maxWidth:150).help(desk.folder?.url.path ?? "保存文件夹")
                    }
                    if let path = desk.folder?.url.path {
                        Text(path).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary).help(path)
                    }
                }
                Divider()
                HStack(spacing:12) {
                    if entry.kind == .image { imageActions }
                    else if entry.kind == .files { fileActions }
                    else { textActions }
                    Spacer()
                    if desk.pending { ProgressView().controlSize(.small) }
                    Button("复制") { desk.copy() }
                    if entry.kind != .files {
                        Button(desk.folder == nil ? "存为文件…" : "保存到此处") { desk.save() }
                            .buttonStyle(GlidePrimaryStyle()).keyboardShortcut(.return,modifiers:.command)
                            .disabled(entry.kind != .image && desk.output.isEmpty)
                    }
                }
                HStack {
                    Text(desk.notice.isEmpty ? "在本机处理。同名文件会自动编号。" : desk.notice).lineLimit(1)
                    if let file = desk.ready {
                        Button("显示文件") { NSWorkspace.shared.activateFileViewerSelecting([file]) }.buttonStyle(.borderless)
                        Button("用 Glide 阅读") { desk.handoff { bench,_,_ in bench.show(.reader); bench.reader.open(file) } }
                            .buttonStyle(.borderless).disabled(!["md","txt","json"].contains(file.pathExtension))
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.disabled(desk.pending).padding(20).frame(minWidth:560,minHeight:398).background(GlideStyle.surface)
        .onExitCommand { desk.close() }
    }
    private var imageActions: some View {
        Group {
            Button("标注") { desk.handoff { b,clip,_ in
                if let bytes = clip.formats.values.first { b.editContentImage(bytes) }
            }}
            Button("识字") { desk.handoff { b,clip,_ in
                if let data = clip.formats.values.first {
                    b.show(.shots); b.workflow.prepare(data,as:.text); b.workflow.process()
                }
            }}
            Button("压缩") { desk.handoff { b,clip,_ in
                if let data = clip.formats.values.first {
                    b.show(.shots); b.workflow.prepare(data,as:.compress)
                }
            }}
            Button("贴图") { desk.handoff { b,clip,_ in if let d = clip.formats.values.first { b.shots.pin.show(d) } } }
        }.buttonStyle(.borderless)
    }
    private var fileActions: some View {
        Group {
            Button("复制路径") { desk.handoff { b,clip,_ in
                let files = clip.files.filter(\.stillAtPath)
                guard files.count == clip.files.count else { b.notify("文件已变化。"); return }
                b.copy(files.map(\.url.path).joined(separator:"\n"),returnToApp:false)
            }}
            Button("多图处理") { desk.handoff { b,clip,_ in
                b.clipBatch.present([clip],live:{ clip.files.allSatisfy(\.stillAtPath) })
            }}
            Button("加入暂存架") { desk.handoff { b,clip,_ in b.shelf.add(clip.files.filter(\.stillAtPath).map(\.url)); b.show(.shelf) } }
            Button("整理文件") { desk.handoff { b,clip,_ in b.fileOrganizer.load(clip.files.filter(\.stillAtPath).map(\.url)); b.show(.files) } }
        }.buttonStyle(.borderless)
    }
    private var textActions: some View {
        Group {
            Menu("AI 写作") {
                ForEach(AIWritingAction.allCases,id:\.self) { action in
                    Button(action.rawValue) { desk.handoff { b,_,text in
                        b.channels.prepareWriting(text,action:action); b.show(.channels)
                    }}
                }
            }.menuStyle(.borderlessButton).fixedSize()
            if desk.text?.kind == .link {
                Button("二维码") { desk.handoff { b,_,text in b.utilities.payload = text; b.utilities.generate(); b.show(.utilities) } }
            }
            if desk.text?.kind == .path {
                Button("路径与终端") { desk.handoff { b,_,text in
                    let raw = text.trimmingCharacters(in:.whitespacesAndNewlines)
                    guard raw.hasPrefix("/") || raw.hasPrefix("~/") else { b.notify("完整路径有变化，请检查。"); return }
                    b.showFinderActions([URL(fileURLWithPath:(raw as NSString).expandingTildeInPath)])
                }}
            } else if desk.text?.kind == .markdown {
                Button("预览与导出") { desk.handoff { b,_,text in b.previewClipboardMarkdown(text) } }
            } else if desk.text?.kind == .text || desk.text?.kind == .log {
                Button("划词与朗读") { desk.handoff { b,_,text in b.selectionForText(text) } }
            }
            Button("文本整理") { desk.handoff { b,_,text in b.textTools.source = text; b.show(.text) } }
        }.buttonStyle(.borderless)
    }
}

private final class DeskThumbnail: ObservableObject { @Published var image: NSImage? }
private struct ContentImage: View {
    let bytes: Data
    @StateObject private var thumb = DeskThumbnail()
    var body: some View {
        Group {
            if let image = thumb.image { Image(nsImage:image).resizable().scaledToFit() }
            else { ProgressView().controlSize(.small) }
        }.task {
            let bytes = self.bytes
            let result = await Task.detached(priority:.userInitiated) { () -> CGImage? in
                guard let src = CGImageSourceCreateWithData(bytes as CFData,nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1200] as CFDictionary)
            }.value
            if !Task.isCancelled, let result { thumb.image = NSImage(cgImage:result,size:.zero) }
        }
    }
}
