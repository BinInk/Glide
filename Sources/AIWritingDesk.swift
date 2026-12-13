import AppKit
import SwiftUI

struct AIWritingDesk: View {
    @ObservedObject var model: AIChannelsModel
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            AIWritingDestination(model:model)
            Divider()
            HStack(spacing:6) {
                ForEach(AIWritingAction.allCases,id:\.self) { action in
                    Button(action.rawValue) { model.applyWritingAction(action) }
                        .disabled(model.working).controlSize(.small)
                }
                AIPromptMenu(model:model,library:model.templates)
                Spacer()
                Button("清空") { model.prepareWriting("") }
                    .disabled(model.working || model.prompt.isEmpty && model.result.isEmpty)
                    .buttonStyle(.borderless)
            }
            ZStack(alignment:.topLeading) {
                if model.prompt.isEmpty {
                    Text("输入要处理的文字，或从剪贴板预览中选择「AI 写作」。")
                        .font(.system(size:14)).foregroundStyle(.tertiary).padding(.horizontal,6)
                        .allowsHitTesting(false)
                }
                LocalSourceEditor(text:$model.prompt, label:"确认发送内容", writing:true, readOnly:model.working, focusRequest:model.writingFocusRequest)
            }
            .padding(10).frame(height:132).background(GlideStyle.field,in:RoundedRectangle(cornerRadius:6))
            .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(.primary.opacity(0.13)))
            AIContentWarning(privacy:model.privacy,text:$model.prompt) { model.send(allowOriginal:true) }
            HStack {
                Text(model.working ? "正在等待回复…" : "发送前将检查常见敏感信息，仍请自行核对。")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if model.working {
                    ProgressView().controlSize(.small)
                    Button("取消") { model.cancel(); model.status = "请求已取消，输入内容已保留。" }
                } else {
                    if !model.comparison.working {
                        Button("带去对比") {
                            if model.comparison.prompt.isEmpty || model.comparison.prompt == model.prompt {
                                model.comparison.prompt = model.prompt
                                if model.comparison.selection.isEmpty, let link = model.writingLink { model.comparison.toggle(link.id) }
                                model.status = ""; model.diagnostic = ""
                                model.section = .compare
                            } else {
                                model.section = .compare
                                model.status = "保留了已有对比输入。可先清空，再带入写作内容。"
                            }
                        }.disabled(model.prompt.isEmpty)
                    }
                    Button {
                        guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
                        model.send()
                    } label: {
                        Label("发送  ⌘↩",systemImage:"paperplane")
                    }.buttonStyle(GlidePrimaryStyle())
                        .keyboardShortcut(.return, modifiers:.command)
                        .disabled(model.writingProfile == nil || !model.hasWritingInput)
                }
            }
            if !model.result.isEmpty {
                Divider()
                HStack {
                    Text(model.resultOutdated ? "上次回复 · 输入已改动" : "回复").font(.system(size:13,weight:.medium)).fixedSize()
                    if !model.resultSource.isEmpty {
                        Text(model.resultSource).font(.caption).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary).help(model.resultSource)
                    }
                    Spacer()
                    Button("作为新输入") { model.prepareWriting(model.result) }
                    Button { model.copyText(model.result,success:"已复制 AI 结果。") } label: {
                        Label(model.resultOutdated ? "复制上次回复" : "复制结果",systemImage:"doc.on.doc")
                    }
                }
                Text(verbatim:model.result).font(.system(size:14)).lineSpacing(4).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }
}

struct AIModelMenu: View {
    @ObservedObject var model: AIChannelsModel
    var body: some View {
        if let profile = model.active {
            Menu {
                ForEach(model.links) { link in
                    Button { model.switchTo(link) } label: {
                        if link.id == model.activeOptionID { Label(link.title,systemImage:"checkmark") }
                        else { Text(link.title) }
                    }
                }
                Divider()
                Button("管理渠道…") { model.section = .providers }
            } label: {
                HStack(spacing:7) {
                    Image(systemName:"point.3.connected.trianglepath.dotted")
                    Text(profile.name + " / " + (profile.selectedOption?.label ?? profile.model))
                        .font(.system(size:14,weight:.medium)).lineLimit(1).truncationMode(.middle)
                }
            }.menuStyle(.borderlessButton).frame(maxWidth:430,alignment:.leading).disabled(model.working)
        } else {
            Button("先选择服务商，配置模型…") { model.section = .providers }.buttonStyle(.borderless)
        }
    }
}

struct AIClients: View {
    @ObservedObject var model: AIChannelsModel
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            AIModelMenu(model:model)
            if let client = model.active?.wire.client {
                HStack {
                    Label(client,systemImage:"terminal").font(.system(size:14,weight:.medium))
                    Spacer()
                    Button("绑定项目…") { model.bindProject() }
                    Button("复制启动命令") { model.copyCommand(to:model.board) }
                    Button("在项目目录启动…") { model.chooseProjectAndLaunch() }.buttonStyle(GlidePrimaryStyle())
                }
                Text("启动前会显示项目和实际使用的模型。菜单切换不改变已运行的会话，预算备注仅供参考。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("选择 Responses 协议可启动 Codex，选择 Messages 协议可启动 Claude Code。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !model.projects.isEmpty {
                Divider()
                Text("项目绑定").font(.system(size:13,weight:.medium))
                ForEach(model.projects,id:\.folder.url) { binding in
                    let link = model.links.first { $0.channel.id == binding.channel && $0.id == binding.option }
                    HStack {
                        VStack(alignment:.leading,spacing:3) {
                            Text(binding.folder.url.lastPathComponent).lineLimit(1).help(binding.folder.url.path)
                            Text(link?.title ?? "原模型已移除，请重新绑定").lineLimit(1).foregroundStyle(.secondary).font(.caption)
                            if !binding.budgetNote.isEmpty { Text(binding.budgetNote).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer()
                        if let link, link.option.wire.client != nil {
                            Button("启动…") { model.launch(at:binding.folder.url, defaultProfile:link.channel) }
                        }
                        Button("解除绑定") { model.unbind(binding.folder.url) }.buttonStyle(.borderless)
                    }
                }
            }
            Divider()
            Button { model.importProfile() } label: { Label("从客户端导入配置…",systemImage:"square.and.arrow.down") }
                .buttonStyle(.borderless)
            CLIProfilePanel(channels:model,editor:model.clientProfiles)
            Divider()
            AIResourcePanel(model:model.projectResources)
            Divider()
            AIProxyPanel(channels:model)
        }
    }
}
