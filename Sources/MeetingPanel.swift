import SwiftUI

struct MeetingPanel: View {
    @ObservedObject var model: MeetingCenter
    @ObservedObject private var capture: ScreenRecorder
    let bench: Workbench
    init(model:MeetingCenter,bench:Workbench) {
        self.model = model
        self.bench = bench
        self.capture = bench.recorder
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                controls
                if let file = model.source {
                    HStack(spacing:7) {
                        Image(systemName:"waveform")
                        Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(file.url.path)
                        Spacer(minLength:5)
                        Button("试听") { model.reveal(true) }
                        Button { model.reveal(false) } label: { Image(systemName:"folder") }
                            .help("在 Finder 中显示").accessibilityLabel("在 Finder 中显示")
                    }.font(.callout).controlSize(.small)
                }
                if model.transcribing || model.preparing {
                    HStack {
                        if model.transcribing { ProgressView(value:model.progress).frame(width:145) }
                        else { ProgressView().controlSize(.small) }
                        Text(model.status).font(.callout)
                        Spacer()
                        Button("取消") { model.cancel() }
                    }
                } else if !model.status.isEmpty {
                    HStack {
                        Text(model.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        if model.permission != nil { Button("打开系统设置") { model.openPermission() }.fixedSize() }
                    }
                }
                if !model.recording {
                    Text("录音前请征得参与者同意。首次使用需允许麦克风或语音识别。转录仅在本机进行，需已安装对应的语音资源。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Divider()
                HStack {
                    Picker("内容",selection:$model.display) {
                        ForEach(MeetingCenter.Display.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    Spacer(minLength:5)
                    Text("\(model.text.count) 字").font(.caption).foregroundStyle(.secondary)
                    Button { copy() } label: { Label("复制",systemImage:"doc.on.doc") }
                        .disabled(!model.hasText)
                    Menu("导出") {
                        Button("逐字稿与时间戳（TXT）…") { model.save(markdown:false) }
                        Button("重点、待办与逐字稿（Markdown）…") { model.save(markdown:true) }
                    }.fixedSize().disabled(model.busy || !model.hasText)
                }
                if model.display == .transcript {
                    ZStack(alignment:.topLeading) {
                        if model.text.isEmpty {
                            Text("导入音频、视频或录屏后，点「本机转录」。\n也可以直接粘贴已有的会议记录，在这里校对。")
                                .font(.system(size:13)).lineSpacing(5).foregroundStyle(.secondary)
                                .padding(.horizontal,5).allowsHitTesting(false)
                        }
                        TextEditor(text:$model.text).scrollContentBackground(.hidden).font(.system(size:13))
                            .lineSpacing(4).disabled(model.busy).accessibilityLabel("会议逐字稿")
                    }
                    .padding(10).frame(height:170)
                    .background(GlideStyle.field,in:RoundedRectangle(cornerRadius:6))
                    .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(.primary.opacity(0.13)))
                } else { highlights }
                HStack {
                    Text("AI 仅准备文字，发送前可预览。").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("AI 摘要") { prepareAI(actions:false) }
                    Button("AI 提取待办") { prepareAI(actions:true) }
                }.disabled(!model.hasText || model.busy || bench.channels.working)
            }.padding(.bottom,9)
        }
    }

    @ViewBuilder private var controls:some View {
        if model.recording {
            HStack(spacing:12) {
                Image(systemName:model.paused ? "pause.circle" : "waveform")
                Text(MeetingNotes.clock(model.seconds)).font(.system(size:16,weight:.medium)).monospacedDigit()
                GeometryReader { area in
                    ZStack(alignment:.leading) {
                        Capsule().fill(.primary.opacity(0.12))
                        Capsule().fill(.primary.opacity(0.76)).frame(width:area.size.width*model.level)
                    }
                }.frame(maxWidth:120).frame(height:4).accessibilityLabel("麦克风音量")
                Spacer(minLength:4)
                Button(model.paused ? "继续" : "暂停") { model.togglePause() }
                Button("停止并保存") { model.stopRecording() }.buttonStyle(GlidePrimaryStyle())
            }
        } else {
            HStack(spacing:9) {
                Button { model.requestRecording() } label: { Label("录音",systemImage:"mic") }
                    .buttonStyle(GlidePrimaryStyle()).help("开始录制麦克风声音")
                Button("导入音视频…") { model.chooseMedia() }
                Menu {
                    if let draft = capture.meetingDraft {
                        Button("使用录屏草稿") { model.load(draft) }
                    }
                    if let saved = capture.savedURL, saved.pathExtension.lowercased() != "gif" {
                        Button("使用最近导出的录屏") { model.load(saved) }
                    }
                    Button("打开录屏工具") { bench.show(.video) }
                    Divider()
                    Button("查看本机录音文件夹") { model.openFolder() }
                } label: { Label("录屏与录音",systemImage:"film") }.fixedSize()
                Spacer(minLength:4)
                Picker("语音语言",selection:$model.locale) {
                    Text("普通话").tag("zh-CN")
                    Text("粤语").tag("zh-HK")
                    Text("英语").tag("en-US")
                    Text("日语").tag("ja-JP")
                    Text("韩语").tag("ko-KR")
                    Text("法语").tag("fr-FR")
                    Text("德语").tag("de-DE")
                    Text("西班牙语").tag("es-ES")
                }.labelsHidden().fixedSize()
                Button(model.checkpoint == nil ? "本机转录" : "继续转录") { model.transcribe() }.disabled(model.source == nil)
            }.disabled(model.busy)
        }
    }

    private var highlights: some View {
        let notes = MeetingNotes(model.text)
        return VStack(alignment:.leading,spacing:12) {
            Text("本机从原文提取重点和待办候选，请核对责任人和时间。").font(.caption).foregroundStyle(.secondary)
            if notes.summary.isEmpty && notes.todos.isEmpty {
                Text("暂无可提取的重点，可返回逐字稿补充内容。").foregroundStyle(.secondary)
            }
            if !notes.summary.isEmpty { lines(notes.summary,label:"重点原文",tasks:false) }
            if !notes.todos.isEmpty { lines(notes.todos,label:"待办候选",tasks:true) }
        }.frame(maxWidth:.infinity,minHeight:138,alignment:.topLeading)
    }

    private func lines(_ items:[String],label:String,tasks:Bool) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(label).font(.system(size:13,weight:.medium))
            ForEach(items,id:\.self) { text in
                HStack(alignment:.firstTextBaseline,spacing:8) {
                    if tasks {
                        Button { model.toggleTask(text) } label: {
                            Image(systemName:model.completed.contains(text) ? "checkmark.square.fill" : "square")
                                .font(.system(size:13)).frame(width:20,height:20)
                        }.buttonStyle(GlideRowStyle()).disabled(model.busy)
                            .accessibilityLabel((model.completed.contains(text) ? "取消完成，" : "标记完成，") + text)
                    } else { Image(systemName:"smallcircle.filled.circle").font(.system(size:9)).foregroundStyle(.secondary) }
                    Text(verbatim:text).strikethrough(tasks && model.completed.contains(text))
                        .textSelection(.enabled).font(.callout)
                    Spacer(minLength:4)
                    Button {
                        if bench.today.write(text,on:Date(),note:!tasks) {
                            bench.notify(tasks ? "已添加到今日待办" : "已保存为今日速记")
                        }
                    } label: { Image(systemName:"plus").frame(width:22,height:22) }
                        .buttonStyle(GlideRowStyle()).disabled(model.busy)
                        .help(tasks ? "加入今日待办" : "保存为今日速记")
                        .accessibilityLabel(tasks ? "加入今日待办" : "保存为今日速记")
                }
            }
        }
    }

    private func copy() {
        let text = model.display == .transcript ? model.text : MeetingNotes(model.text).markdown(completed:model.completed)
        guard !text.isEmpty else { bench.notify("还没有可复制的重点。"); return }
        bench.copy(text,returnToApp:false)
        bench.notify(bench.status)
    }
    private func prepareAI(actions:Bool) {
        guard !bench.channels.working else { bench.notify("请先完成正在进行的 AI 请求。"); return }
        if actions {
            bench.channels.prepareWriting("请从会议逐字稿中提取待办，逐项列出任务、负责人、截止时间与原文时间戳。缺失信息写「未说明」，不要推测。\n\n" + model.text)
        } else { bench.channels.prepareWriting(model.text, action:.summarize) }
        bench.show(.channels)
    }
}
