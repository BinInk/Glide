import SwiftUI

struct AIWritingRoutes: Codable, Equatable {
    var bindings = [String:UUID]()
    var preferLocal = false
}

extension AIModelLink {
    var profile: AIChannel {
        var p = channel
        p.apply(option)
        return p
    }
    var local: Bool {
        guard let host = try? profile.baseURL().host?.lowercased() else { return false }
        return ["localhost","127.0.0.1","::1","[::1]"].contains(host)
    }
}

extension AIChannelsModel {
    var writingLink: AIModelLink? {
        let available = links
        if let target = writingOverride ?? writingAction.flatMap({ routing.bindings[$0.rawValue] }) {
            return available.first { $0.id == target }
        }
        let current = available.first { $0.id == activeOptionID }
        if routing.preferLocal && current?.local != true, let local = available.first(where:{ $0.local }) {
            return local
        }
        return current
    }
    var writingProfile: AIChannel? { writingLink?.profile }
    var routeNote: String {
        if writingOverride != nil { return "本次指定" }
        if let action = writingAction, routing.bindings[action.rawValue] != nil { return action.rawValue + "指定" }
        if routing.preferLocal { return writingLink?.local == true ? "本机优先" : "未配置本机模型，使用当前渠道" }
        return "跟随当前渠道"
    }
    func bind(_ action: AIWritingAction, id: UUID?) {
        guard id == nil || links.contains(where: { $0.id == id }) else { return }
        routing.bindings[action.rawValue] = id
        if writingAction == action { writingOverride = nil }
        privacy.reset()
    }
    func usePrompt(_ item: AIPromptTemplate) {
        guard !working else { return }
        let body = prompt
        prepareWriting(item.expand(body))
        writingAction = nil
    }
}

/// An approval only applies to the exact text and destinations that the user reviewed.
final class AIContentGuard: ObservableObject {
    @Published private(set) var matches = 0
    @Published private(set) var blocked = false
    private var lastText = ""
    private var destinations = [AIChannel]()
    private(set) var masked = ""
    func reset() {
        lastText = ""; masked = ""; destinations = []
        matches = 0; blocked = false
    }
    func allow(_ text: String, profiles: [AIChannel], confirmed: Bool) -> Bool {
        if confirmed {
            let valid = !blocked && matches > 0 && lastText == text && profiles == destinations
            reset()
            return valid
        }
        reset()
        guard text.utf8.count <= 256 * 1024 else { blocked = true; return false }
        let scanned = GlidePrivacy.scrub(text)
        guard scanned.count > 0 else { return true }
        guard scanned.text.contains("【已隐藏") else { blocked = true; return false }
        lastText = text
        destinations = profiles
        masked = scanned.text
        matches = scanned.count
        return false
    }
}

struct AIContentWarning: View {
    @ObservedObject var privacy: AIContentGuard
    @Binding var text: String
    let original: () -> Void
    var body: some View {
        if privacy.blocked {
            Text("内容过长或敏感项太多，请分段处理。没有发送。").font(.caption)
        } else if privacy.matches > 0 {
            VStack(alignment:.leading, spacing:7) {
                Label("发现 \(privacy.matches) 处可能涉及隐私的内容，已暂停发送。",systemImage:"hand.raised")
                HStack {
                    Button("遮盖后预览") { text = privacy.masked; privacy.reset() }.buttonStyle(GlidePrimaryStyle())
                    Button("取消") { privacy.reset() }
                    Spacer()
                    Button("仍发送原文", role:.destructive, action:original).buttonStyle(.borderless)
                }
            }.font(.callout).padding(10).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:6))
        }
    }
}

struct AIRouteEditor: View {
    @ObservedObject var model: AIChannelsModel
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("按任务选择模型").font(.headline)
            Text("指定模型优先。没有绑定的任务可以优先使用本机服务。本机连接失败时不会自动重发。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Toggle("未绑定时优先使用本机模型", isOn:$model.routing.preferLocal)
            Divider()
            ForEach(AIWritingAction.allCases,id:\.self) { action in
                HStack {
                    Text(action.rawValue)
                    Spacer()
                    let selected = model.routing.bindings[action.rawValue]
                    Menu {
                        Button("自动选择") { model.bind(action,id:nil) }
                        Divider()
                        ForEach(model.links) { link in
                            Button(link.title) { model.bind(action,id:link.id) }
                        }
                    } label: {
                        Text(model.links.first { $0.id == selected }?.title ?? (selected == nil ? "自动选择" : "原模型已移除"))
                            .lineLimit(1).truncationMode(.middle)
                    }.frame(width:264)
                }
            }
            HStack {
                Text("修改自动保存，仅影响 Glide 写作。").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("完成") { model.routeEditor = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:432)
    }
}

struct AIWritingDestination: View {
    @ObservedObject var model: AIChannelsModel
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Menu {
                    Button("按任务自动选择") { model.writingOverride = nil; model.privacy.reset() }
                    Divider()
                    ForEach(model.links) { link in
                        Button(link.title) { model.writingOverride = link.id; model.privacy.reset() }
                    }
                    Divider()
                    Button("管理渠道…") { model.section = .providers }
                } label: {
                    Text(model.writingLink?.title ?? "请选择发送目标").font(.system(size:14,weight:.medium))
                        .lineLimit(1).truncationMode(.middle)
                }.menuStyle(.borderlessButton).frame(maxWidth:375,alignment:.leading)
                Spacer()
                Button("任务路由…") { model.routeEditor = true }
            }.disabled(model.working)
            if let link = model.writingLink {
                Text([model.routeNote, link.local ? "本机地址" : "远程地址", link.channel.base, link.option.model, link.option.wire.shortName].joined(separator:"  ·  "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            } else {
                Text("目标模型尚未配置或已移除，请先选择其他模型。").font(.caption).foregroundStyle(.secondary)
            }
        }.sheet(isPresented:$model.routeEditor) { AIRouteEditor(model:model) }
    }
}
