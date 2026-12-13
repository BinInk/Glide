import SwiftUI
import AppKit

struct RoutinePanel: View {
    @ObservedObject var model: RoutineCenter
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Picker("自动化",selection:$model.section) {
                ForEach(RoutineSection.allCases,id:\.self) { section in Text(section.rawValue).tag(section) }
            }.labelsHidden().pickerStyle(.segmented)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    switch model.section {
                    case .workspace: workspace
                    case .organize: RoutineOrganizerPanel(model:model.organizer)
                    case .recipes: recipes
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,3).padding(.vertical,4)
            }.id(model.section)
        }
        .sheet(item:$model.preview) { space in
            RoutineRestorePreview(space:space,model:model)
        }
        .alert("删除保存的项目？",isPresented:Binding(get:{ model.deletion != nil },set:{ if !$0 { model.deletion = nil } }),presenting:model.deletion) { item in
            Button("取消",role:.cancel) {}
            Button("删除",role:.destructive) { model.delete(item) }
        } message: { item in Text("将从 Glide 移除「" + item.name + "」，应用和源文件不受影响。") }
    }

    private func library(_ section:RoutineSection,name:Binding<String>,id:UUID) -> some View {
        let saved = model.actions.filter { $0.section == section }
        let selected = saved.first { $0.id == id }
        return HStack(spacing:8) {
            Menu {
                Button("新建" + section.rawValue) {
                    if section == .workspace {
                        model.workspace = RoutineWorkspace(); model.web = ""; model.spaceMessage = ""
                    } else { model.loadRecipe(.init()) }
                }
                if !saved.isEmpty {
                    Divider()
                    ForEach(saved) { item in
                        Button { model.prepare(item.id) } label: {
                            if item.id == id { Label(item.name,systemImage:"checkmark") }
                            else { Text(item.name) }
                        }
                    }
                }
            } label: { Label("已存 \(saved.count)",systemImage:"tray") }
                .fixedSize().menuStyle(.borderlessButton).help("新建或切换已保存的项目")
            TextField(section == .workspace ? "工作空间名称" : "指令名称",text:name)
                .textFieldStyle(.roundedBorder)
            Button(selected == nil ? "保存" : "更新") { model.save() }
            if let selected {
                Button { model.deletion = selected } label: { Image(systemName:"trash") }.help("删除已保存项目")
            }
        }.disabled(section == .workspace ? model.spaceBusy : model.running)
    }

    @ViewBuilder private var workspace: some View {
        library(.workspace,name:$model.workspace.name,id:model.workspace.id)
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Menu {
                    Button("从应用程序中选择…") { model.choose(.application) }
                    Divider()
                    ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.bundleURL != nil && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier },id:\.processIdentifier) { application in
                        Button(application.localizedName ?? "应用") {
                            if let url = application.bundleURL { model.addRunningApplication(url) }
                        }
                    }
                } label: { Label("添加应用",systemImage:"plus") }.fixedSize()
                Button { model.choose(.directory) } label: { Label("项目目录…",systemImage:"folder.badge.plus") }
                Button { model.choose(.document) } label: { Label("文档…",systemImage:"doc") }
                Spacer()
                if !model.workspace.applications.isEmpty {
                    Button("记录当前窗口") { model.capture() }
                        .help("读取所选应用中可访问的普通窗口，跳过全屏及最小化窗口")
                }
            }
            HStack {
                TextField("输入网页地址",text:$model.web).textFieldStyle(.roundedBorder)
                    .onSubmit { model.addWebsite() }.accessibilityLabel("待添加的网址")
                Button("添加网址") { model.addWebsite() }.disabled(model.web.isEmpty)
            }
            workspaceBindings
            if !model.workspace.hasActions {
                HStack(spacing:12) {
                    Image(systemName:"macwindow.on.rectangle").font(.system(size:22,weight:.light))
                    Text("为常用任务添加应用、网页和项目目录。\n记录窗口位置后，换显示器也能恢复布局。")
                        .font(.callout).lineSpacing(3)
                }.foregroundStyle(.secondary).padding(.vertical,22)
            } else {
                ForEach(model.workspace.targets) { target in
                    HStack {
                        Image(systemName:target.icon).frame(width:18)
                        Text(target.label).lineLimit(1).truncationMode(.middle).help(target.detail)
                        Spacer()
                        let count = model.workspace.windows.filter { $0.app == target.id }.count
                        if count > 0 { Text("\(count) 个窗口").font(.caption).foregroundStyle(.secondary) }
                        Button { model.workspace.remove(target) } label: { Image(systemName:"xmark").frame(width:22,height:20) }
                            .buttonStyle(GlideRowStyle()).accessibilityLabel("移除 " + target.label)
                    }
                }
            }
        }.disabled(model.spaceBusy)
        Divider()
        HStack {
            if model.spaceBusy { ProgressView().controlSize(.small) }
            if !model.workspace.windows.isEmpty {
                Button("清除布局") { model.workspace.windows = []; model.spaceMessage = "" }.disabled(model.spaceBusy)
            }
            Spacer()
            Button("预览并恢复…") { model.preview = model.workspace }
                .buttonStyle(GlidePrimaryStyle()).disabled(model.spaceBusy || !model.workspace.hasActions)
        }
        if !model.spaceMessage.isEmpty {
            Text(model.spaceMessage).font(.callout).textSelection(.enabled)
            if !AXIsProcessTrusted() && !model.workspace.applications.isEmpty {
                Button("打开辅助功能设置") { CaptureAccess.openPane("Accessibility") }
            }
        }
        Text("保存在本机。网址将完整保留，请移除链接中的密钥或临时凭据。恢复不会关闭其他应用。")
            .font(.caption).foregroundStyle(.secondary)
    }

    private var workspaceBindings: some View {
        let options = model.availableModels()
        let choice = model.workspace.aiModel
        return VStack(alignment:.leading,spacing:7) {
            HStack(spacing:10) {
                Text("AI 模型").font(.callout).foregroundStyle(.secondary)
                Menu {
                    Button("保持当前模型") { model.workspace.aiModel = nil }
                    if options.isEmpty { Text("请先在 AI 渠道添加模型") }
                    ForEach(options,id:\.0) { item in
                        Button { model.workspace.aiModel = item.0 } label: {
                            if choice == item.0 { Label(item.1,systemImage:"checkmark") }
                            else { Text(item.1) }
                        }
                    }
                } label: {
                    Text(choice.map { model.modelName($0) ?? "模型不可用" } ?? "保持当前模型")
                        .lineLimit(1).truncationMode(.middle)
                }.menuStyle(.borderlessButton).frame(maxWidth:235,alignment:.leading)
                Spacer(minLength:4)
                Toggle("专注",isOn:Binding(get:{ model.workspace.focusMinutes != nil },set:{ model.workspace.focusMinutes = $0 ? 25 : nil }))
                    .toggleStyle(.checkbox)
                if let minutes = model.workspace.focusMinutes {
                    Stepper("\(minutes) 分钟",value:Binding(get:{ model.workspace.focusMinutes ?? 25 },set:{ model.workspace.focusMinutes = $0 }),in:1...360)
                        .fixedSize()
                }
            }
            if let issue = model.bindingIssue(model.workspace) {
                Label(issue,systemImage:"exclamationmark.circle").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var recipes: some View {
        library(.recipes,name:$model.recipe.name,id:model.recipe.id)
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Picker("输入",selection:Binding(get:{ model.recipe.input },set:{ model.setInput($0) })) {
                    ForEach(RoutineKind.allCases,id:\.self) { kind in Text(kind.rawValue).tag(kind) }
                }.pickerStyle(.segmented).fixedSize().help("更换输入类型会重置步骤")
                Spacer()
                Menu("套用示例") {
                    ForEach(RoutineRecipe.examples) { example in
                        Button(example.name) { model.loadRecipe(example) }
                    }
                }.fixedSize()
            }
            if model.recipe.input == .text {
                TextEditor(text:$model.text).font(.system(size:13,design:.monospaced))
                    .scrollContentBackground(.hidden).padding(6).frame(height:82)
                    .background(GlideStyle.field,in:RoundedRectangle(cornerRadius:6))
                    .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(.primary.opacity(0.13)))
                    .accessibilityLabel("指令输入文本")
            } else {
                HStack {
                    Button(model.recipe.input == .image ? "选择图片…" : "选择文件…") { model.chooseInput() }
                    Text(model.files.isEmpty ? "原件保持不变" : model.files.count == 1 ? model.files[0].url.lastPathComponent : "已选择 \(model.files.count) 项")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .help(model.files.map { $0.url.path }.joined(separator:"\n"))
                }
            }
            if !model.recipe.steps.isEmpty {
                VStack(spacing:0) {
                    ForEach(Array(model.recipe.steps.enumerated()),id:\.offset) { index, step in
                        HStack(spacing:10) {
                            Text("\(index+1)").monospacedDigit().frame(width:20).foregroundStyle(.secondary)
                            Text(step.rawValue)
                            Spacer()
                            Text(step.output.rawValue).font(.caption).foregroundStyle(.secondary)
                            control("chevron.up","上移步骤") { model.recipe.steps.swapAt(index,index-1) }.disabled(index == 0)
                            control("chevron.down","下移步骤") { model.recipe.steps.swapAt(index,index+1) }.disabled(index+1 >= model.recipe.steps.count)
                            control("xmark","移除步骤") { model.recipe.steps.remove(at:index) }
                        }.frame(height:33)
                        Divider()
                    }
                }
            }
            HStack {
                Menu {
                    ForEach(RoutineStep.allCases.filter { $0.input == model.recipe.next },id:\.self) { step in
                        Button(step.rawValue) { model.recipe.steps.append(step) }
                    }
                } label: { Label("添加步骤",systemImage:"plus") }
                    .fixedSize().disabled(model.recipe.next == nil || model.recipe.steps.count >= 16)
                Spacer()
                if model.recipe.next == nil { Text("输入类型不符，请调整步骤顺序。").font(.caption) }
                else if model.recipe.steps.isEmpty { Text("选择示例，或按顺序添加操作。").font(.caption).foregroundStyle(.secondary) }
            }
        }.disabled(model.running)
        HStack {
            if model.running {
                ProgressView().controlSize(.small)
                if model.output == nil { Button("取消") { model.invalidate() } }
            } else {
                Button("运行指令") { model.run() }.buttonStyle(GlidePrimaryStyle())
                    .disabled(!model.recipe.valid || (model.recipe.input == .text ? model.text.isEmpty : model.files.isEmpty))
                if model.output != nil {
                    Button("复制结果") { model.copyResult() }
                    Button("另存…") { model.saveResult() }
                }
            }
            Spacer()
            Label("仅在本机运行",systemImage:"lock").font(.caption).foregroundStyle(.secondary)
        }
        if !model.recipeMessage.isEmpty { Text(model.recipeMessage).font(.callout).textSelection(.enabled) }
        if let image = model.previewImage {
            Image(nsImage:image).resizable().scaledToFit().frame(maxHeight:190)
        } else if !model.outputText.isEmpty {
            Text(verbatim:model.outputText).textSelection(.enabled).font(.system(size:12,design:.monospaced))
                .padding(10).frame(maxWidth:.infinity,alignment:.leading)
                .background(GlideStyle.sidebar,in:RoundedRectangle(cornerRadius:6))
        }
    }
    private func control(_ icon:String,_ label:String, action:@escaping()->Void) -> some View {
        Button(action:action) { Image(systemName:icon).font(.system(size:11)).frame(width:22,height:22) }
            .buttonStyle(GlideRowStyle()).help(label).accessibilityLabel(label)
    }
}

private struct RoutineRestorePreview: View {
    let space: RoutineWorkspace
    @ObservedObject var model: RoutineCenter
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("恢复工作空间").font(.system(size:17,weight:.semibold))
            if !space.targets.isEmpty {
                Text("以下项目会交给 macOS 打开。只调整已记录的普通窗口。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    if let id = space.aiModel {
                        Label("切换 Glide 模型 · " + (model.modelName(id) ?? "不可用"),systemImage:"point.3.connected.trianglepath.dotted")
                        Text("仅影响后续请求，不会发送内容。").font(.caption).foregroundStyle(.secondary)
                        Divider()
                    }
                    if let minutes = space.focusMinutes {
                        Label("开始专注 · \(minutes) 分钟",systemImage:"timer")
                        Text("当前计时将被替换，不会更改系统专注模式。").font(.caption).foregroundStyle(.secondary)
                        Divider()
                    }
                    ForEach(space.targets) { target in
                        HStack(alignment:.top) {
                            Image(systemName:target.valid ? target.icon : "exclamationmark.triangle")
                            VStack(alignment:.leading,spacing:4) {
                                Text(target.detail).textSelection(.enabled).lineLimit(4).truncationMode(.middle).help(target.detail)
                                if target.kind == .document {
                                    Text(target.url.pathExtension.lowercased() == "pdf" ? "使用系统预览打开" : "使用系统文本编辑打开").font(.caption).foregroundStyle(.secondary)
                                }
                                if !target.valid { Text("项目已失效，请重新选择。").font(.caption) }
                                ForEach(space.windows.filter { $0.app == target.id },id:\.index) { item in
                                    let screens = RoutineScreen.current()
                                    if let frame = item.resolve(screens) {
                                        let text = screens.contains { $0.key == item.screen } ? "原显示器" : "改用主显示器"
                                        Text("\(text) · 位置 \(Int(frame.minX)), \(Int(frame.minY)) · \(Int(frame.width)) × \(Int(frame.height))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Spacer()
                        }
                        Divider()
                    }
                }
            }.frame(maxHeight:230)
            if let issue = model.bindingIssue(space) {
                Label(issue,systemImage:"exclamationmark.circle").font(.callout)
            }
            if !space.windows.isEmpty && !AXIsProcessTrusted() {
                Text("缺少辅助功能授权，本次只打开项目。").font(.callout)
            }
            HStack {
                Spacer()
                Button("取消") { model.preview = nil }.keyboardShortcut(.cancelAction)
                Button("确认恢复") { model.restore(space) }.buttonStyle(GlidePrimaryStyle()).disabled(!space.restorable || model.bindingIssue(space) != nil)
            }
        }.padding(20).frame(width:490)
    }
}
