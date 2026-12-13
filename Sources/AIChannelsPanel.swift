import SwiftUI

struct AIChannelsPanel: View {
    @ObservedObject var model: AIChannelsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment:.leading, spacing:14) {
            HStack(spacing:4) {
                ForEach(AISection.allCases,id:\.self) { tab in
                    Button { model.section = tab } label: {
                        Text(tab.rawValue).font(.system(size:13,weight:model.section == tab ? .medium : .regular))
                            .padding(.horizontal,8).frame(height:28)
                            .background(GlideStyle.accent.opacity(model.section == tab ? 0.09 : 0),in:RoundedRectangle(cornerRadius:5))
                    }
                    .buttonStyle(GlideRowStyle())
                    .accessibilityAddTraits(model.section == tab ? .isSelected : [])
                    .foregroundStyle(model.section == tab ? Color.primary : Color.secondary)
                }
                Spacer()
                Menu {
                    Button("导入 Claude Code 或 Codex 配置…") { model.importProfile() }
                    Divider()
                    ForEach(AIProviderPreset.allCases,id:\.self) { template in
                        Button { model.beginAdding(template) } label: {
                            Label { Text("添加 " + template.rawValue + "…") } icon: { template.menuImage }
                        }
                    }
                } label: { Image(systemName:"ellipsis.circle").font(.system(size:15)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("导入配置或从预设添加")
                .accessibilityLabel("导入配置或从预设添加")
                Button { model.beginAdding(.custom) } label: { Label("添加渠道",systemImage:"plus") }
                    .buttonStyle(GlidePrimaryStyle()).padding(.leading,6)
            }
            .animation(reduceMotion ? nil : .easeOut(duration:0.12), value:model.section)
            ScrollView {
                Group {
                    switch model.section {
                    case .providers: AIProviderLibrary(model:model)
                    case .writing: AIWritingDesk(model:model)
                    case .knowledge: AIKnowledgeView(model:model,library:model.knowledge)
                    case .compare: AIComparisonView(model:model,comparison:model.comparison)
                    case .usage: AIUsageDashboard(channels:model)
                    case .clients: AIClients(model:model)
                    }
                }.padding(.horizontal,2).padding(.vertical,2).frame(maxWidth:.infinity,alignment:.leading)
            }.id(model.section)
            AIBudgetWarning(usage:model.usage) { model.section = .usage }
            if !model.status.isEmpty {
                HStack {
                    Text(model.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        .lineLimit(2).help(model.status)
                    Spacer()
                    if !model.diagnostic.isEmpty {
                        Button("复制诊断") { model.copyText(model.diagnostic,success:"已复制诊断。") }
                            .controlSize(.small).help("只包含协议、结果类别及处理建议")
                    }
                }
            }
        }
        .sheet(isPresented:$model.editing,onDismiss:{ model.endEditing() }) {
            AIChannelEditor(model:model).tint(GlideStyle.accent)
        }
        .alert("移除模型？", isPresented: Binding(get: { model.pendingModelDeletion != nil },
                  set: { if !$0 { model.pendingModelDeletion = nil } }), presenting: model.pendingModelDeletion) { profile in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                model.removeModel(profile.selectedModelID ?? profile.id, from: profile.id)
            }
        } message: { profile in
            Text("从「" + profile.name + "」移除「" + (profile.selectedOption?.label ?? profile.model) + "」。同渠道的其他模型可继续使用。")
        }
        .alert("删除渠道？", isPresented: Binding(get: { model.pendingDeletion != nil },
                                              set: { if !$0 { model.pendingDeletion = nil } }),
               presenting: model.pendingDeletion) { profile in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { model.delete(profile.id) }
        } message: { profile in
            Text("「" + profile.name + "」及其钥匙串密钥将从本机移除。")
        }
    }

}

private struct AIProviderLibrary: View {
    @ObservedObject var model: AIChannelsModel
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            if let profile = model.active {
                AIActiveChannel(model:model, profile:profile)
                AIHealthPanel(model:model,profile:profile)
                Divider()
                HStack(spacing:12) {
                    HStack(spacing:7) {
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索渠道、模型或协议",text:$model.modelFilter)
                            .textFieldStyle(.plain)
                        if !model.modelFilter.isEmpty {
                            Button { model.modelFilter = "" } label: { Image(systemName:"xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清除搜索")
                        }
                    }.padding(.horizontal,10).frame(height:32)
                        .background(GlideStyle.field,in:RoundedRectangle(cornerRadius:5))
                        .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(.primary.opacity(0.12)))
                    Button { model.addModel() } label: { Label("添加模型",systemImage:"plus") }
                        .buttonStyle(.borderless).help("为「" + profile.name + "」添加一个或多个模型")
                }
                let links = model.visibleLinks
                if links.isEmpty {
                    Text("没有匹配的模型。").foregroundStyle(.secondary)
                } else {
                    LazyVStack(alignment:.leading,spacing:1) {
                        ForEach(links) { link in
                            AIProviderRow(model:model,link:link)
                        }
                    }
                }
            } else {
                VStack(alignment:.leading,spacing:6) {
                    Text("选择服务商").font(.system(size:16,weight:.medium))
                    Text("预设会填入协议和常用地址。获取模型或测试连接时才会访问服务。")
                        .foregroundStyle(.secondary).font(.callout)
                }.padding(.top,6)
                LazyVGrid(columns:[GridItem(.flexible(),spacing:26),GridItem(.flexible())],spacing:0) {
                    ForEach(AIProviderPreset.allCases,id:\.self) { preset in
                        VStack(spacing:0) {
                            Button { model.beginAdding(preset) } label: {
                                HStack(spacing:10) {
                                    preset.menuImage.resizable().scaledToFit()
                                        .frame(width:preset.rowMarkSize,height:preset.rowMarkSize)
                                        .frame(width:22,height:22).accessibilityHidden(true)
                                    Text(preset.rawValue).font(.system(size:13,weight:.medium))
                                    Spacer()
                                    Text(preset.local ? "本机" : preset == .custom ? "" : preset.wire.shortName)
                                        .font(.caption).foregroundStyle(.secondary)
                                    Image(systemName:"chevron.right").font(.system(size:9)).foregroundStyle(.tertiary)
                                }.padding(.horizontal,7).frame(height:42).contentShape(Rectangle())
                            }.buttonStyle(GlideRowStyle())
                            Divider()
                        }
                    }
                }
                Button { model.importProfile() } label: { Label("从 Claude Code 或 Codex 导入…",systemImage:"square.and.arrow.down") }
                    .buttonStyle(.borderless).padding(.top,5)
                Text("导入时只读取配置里的地址、模型和协议，密钥需单独填写。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct AIActiveChannel: View {
    @ObservedObject var model: AIChannelsModel
    let profile: AIChannel
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:5) {
                    Text("当前模型  /  " + profile.name).font(.system(size:12)).foregroundStyle(.secondary).lineLimit(1)
                    Text(profile.selectedOption?.label ?? profile.model).font(.system(size:18,weight:.medium))
                        .lineLimit(1).truncationMode(.middle).help(profile.model)
                }
                Spacer()
                if model.checking == model.activeOptionID || !model.healthProgress.isEmpty {
                    ProgressView().controlSize(.small)
                    Button("取消测试") { model.stopProbe() }
                } else {
                    Button("测试连接") { model.testConnection(draftMode:false) }
                        .help("向该模型发送 Reply only OK.，服务商可能计费")
                        .disabled(model.checking != nil)
                }
                Button { model.section = .writing } label: { Label("写作",systemImage:"square.and.pencil") }
                Menu {
                    Button("编辑渠道与当前模型…") { model.edit(profile) }
                    Button("添加模型…") { model.addModel() }
                    Divider()
                    Button("删除渠道…",role:.destructive) { model.pendingDeletion = profile }
                } label: { Image(systemName:"ellipsis").frame(width:22,height:22) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("管理当前渠道")
            }
            HStack(spacing:8) {
                Text(profile.wire.rawValue).fixedSize()
                Text("·")
                Text(profile.base).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(profile.base)
                Spacer()
                if profile.hasKey { Label("钥匙串",systemImage:"key").fixedSize() }
            }.font(.caption).foregroundStyle(.secondary)
            if let id = model.activeOptionID, let probe = model.checks[id] {
                AIProbeLine(model:model,probe:probe)
            } else {
                Text("测试仅发送 “Reply only OK.”，可能产生少量费用。").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical,3)
    }
}

private struct AIProbeLine: View {
    @ObservedObject var model: AIChannelsModel
    let probe: AIProbeReceipt
    var body: some View {
        HStack(spacing:6) {
            Image(systemName:probe.success ? "checkmark.circle" : "exclamationmark.circle")
            Text(probe.message).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:4)
            if !probe.success {
                Button("复制诊断") { model.copyText(probe.diagnostic,success:"已复制诊断。") }
                    .buttonStyle(.borderless).fixedSize()
            }
        }.font(.caption)
    }
}

private struct AIProviderRow: View {
    @ObservedObject var model: AIChannelsModel
    let link: AIModelLink
    var body: some View {
        let selected = model.activeOptionID == link.id
        let favorite = model.favorites.contains(link.id)
        HStack(spacing:2) {
            Button { model.switchTo(link) } label: {
                HStack(spacing:10) {
                    Image(systemName:selected ? "checkmark.circle.fill" : "circle").font(.system(size:14))
                        .foregroundStyle(selected ? Color.primary : .secondary.opacity(0.55))
                    VStack(alignment:.leading,spacing:3) {
                        Text(link.title).font(.system(size:13,weight:selected ? .medium : .regular)).lineLimit(1).truncationMode(.middle)
                        Text(link.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength:5)
                    if let check = model.checks[link.id] {
                        Text(check.success ? (check.elapsed.map { String(format:"%.0f ms",$0 * 1000) } ?? "可用") : "最近失败")
                            .monospacedDigit().font(.caption).foregroundStyle(.secondary).help(check.message)
                    }
                }.padding(.leading,10).padding(.trailing,7).frame(height:49)
            }
            .buttonStyle(GlideRowStyle()).help("切换至 " + link.title).accessibilityAddTraits(selected ? .isSelected : [])
            Button { model.toggleFavorite(link.id) } label: {
                Image(systemName:favorite ? "star.fill" : "star").frame(width:28,height:27)
            }.buttonStyle(GlideRowStyle()).foregroundStyle(favorite ? Color.primary : Color.secondary)
                .help(favorite ? "从菜单栏常用模型移除" : "置顶并在菜单栏显示").accessibilityLabel(favorite ? "取消置顶" : "置顶模型")
            Menu {
                Button("检查此模型（可能计费）") { model.testConnection(draftMode:false,link:link) }.disabled(model.checking != nil)
                Button("编辑…") { model.editOption(link) }
                Button("复制模型 ID") { model.copyText(link.option.model,success:"已复制模型 ID。") }
                Divider()
                if link.channel.options.count > 1 {
                    Button("移除此模型…",role:.destructive) {
                        var profile = link.channel
                        profile.apply(link.option)
                        model.pendingModelDeletion = profile
                    }
                }
                Button("删除整个渠道…",role:.destructive) { model.pendingDeletion = link.channel }
            } label: { Image(systemName:"ellipsis").frame(width:24,height:26) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.trailing,6).accessibilityLabel("更多模型操作")
        }.background(GlideStyle.accent.opacity(selected ? 0.065 : 0),in:RoundedRectangle(cornerRadius:6))
    }
}

struct AIChannelEditor: View {
    @ObservedObject var model: AIChannelsModel
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(model.editingModelOnly ? "添加模型" : model.editingExistingOption ? "编辑渠道与模型" : "添加 AI 渠道")
                    .font(.system(size:17,weight:.semibold))
                Spacer()
                if !model.editingExistingOption && !model.editingModelOnly {
                    Menu {
                        ForEach(AIProviderPreset.allCases,id:\.self) { item in
                            Button { model.applyPreset(item) } label: {
                                Label { Text(item.rawValue) } icon: { item.menuImage }
                            }
                        }
                    } label: {
                        Label {
                            Text(model.chosenPreset == .custom ? "选择预设" : model.chosenPreset.rawValue)
                        } icon: { model.chosenPreset.menuImage }
                    }.labelStyle(.titleAndIcon).fixedSize()
                }
            }
            Divider()
            Grid(alignment:.leading,horizontalSpacing:17,verticalSpacing:11) {
                GridRow { Text("渠道名称"); TextField("例如，团队网关",text:$model.draft.name).disabled(model.editingModelOnly) }
                GridRow {
                    Text("协议")
                    Picker("协议",selection:$model.draft.wire) {
                        ForEach(AIWire.allCases,id:\.self) { wire in Text(wire.rawValue).tag(wire) }
                    }.labelsHidden()
                }
                GridRow {
                    Text("基础地址")
                    TextField("https://example.com/v1",text:$model.draft.base).disabled(model.editingModelOnly)
                }
                if !model.editingModelOnly {
                    GridRow {
                        Text("API Key")
                        SecureField(model.draft.hasKey ? "留空以沿用钥匙串密钥" : "保存到钥匙串，本机服务可留空",text:$model.newKey)
                            .disabled(model.removeKey)
                    }
                    if model.draft.hasKey {
                        GridRow { Color.clear.frame(width:1,height:1); Toggle("移除已保存的密钥",isOn:$model.removeKey).onChange(of:model.removeKey) { _, value in if value { model.newKey = "" } } }
                    }
                    if model.draft.wire == .messages {
                        GridRow {
                            Text("认证")
                            Picker("认证",selection:$model.draft.bearerForMessages) {
                                Text("x-api-key").tag(false); Text("Bearer Token").tag(true)
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                    }
                }
                GridRow {
                    Text("模型 ID")
                    HStack { TextField("手动填写或从列表选择",text:$model.draft.model); AIModelDiscoveryView(model:model) }
                }
                if !model.extraModelIDs.isEmpty {
                    GridRow {
                        Text("批量添加")
                        HStack {
                            Text("另 " + String(model.extraModelIDs.count) + " 个 · " + model.extraModelIDs.joined(separator:"、"))
                                .lineLimit(1).truncationMode(.middle).help(model.extraModelIDs.joined(separator:"\n"))
                            Spacer()
                            Button("仅保留首项") { model.extraModelIDs = [] }.buttonStyle(.borderless)
                        }.font(.caption)
                    }
                }
                GridRow { Text("模型别名"); TextField("可选，仅用于显示",text:$model.draftAlias) }
            }.textFieldStyle(.roundedBorder)
            Text(model.editingModelOnly ? "沿用此渠道的地址和凭据。每个模型可分别设置协议。" : model.editingExistingOption ? "更改地址和密钥将影响此渠道下的所有模型。" : model.chosenPreset.hint)
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let url = try? model.draft.baseURL() {
                Text("请求地址   " + url.appendingPathComponent(model.draft.wire.route).absoluteString)
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
            }
            Divider()
            HStack(spacing:9) {
                if model.checking != nil {
                    ProgressView().controlSize(.small)
                    Button("取消测试") { model.stopProbe() }
                } else {
                    Button("测试连接") { model.testConnection(draftMode:true) }
                        .disabled(model.draft.model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                Text(model.draft.model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "获取模型或手动填写 ID 后即可测试。" : "仅向首个模型发送 “Reply only OK.”，可能计费。").font(.caption).foregroundStyle(.secondary)
            }
            if !model.formError.isEmpty { Text(model.formError).font(.callout).textSelection(.enabled) }
            else if let check = model.draftCheck { AIProbeLine(model:model,probe:check) }
            HStack {
                Spacer()
                Button("取消") { model.dismissEditor() }.keyboardShortcut(.cancelAction)
                Button("保存并切换") { model.save() }.keyboardShortcut(.defaultAction)
                    .disabled(model.checking != nil || model.draft.model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width:510).background(GlideStyle.surface)
    }
}
