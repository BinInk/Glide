import SwiftUI

struct AIComparisonRow: Identifiable {
    let id: UUID
    let title: String
    let endpoint: String
    var reply = ""
    var message = "等待回复…"
    var finished = false
}

final class AIComparison: ObservableObject {
    @Published var prompt = "" { didSet { if oldValue != prompt { privacy.reset() } } }
    @Published var selection = [UUID]() { didSet { if oldValue != selection { privacy.reset() } } }
    @Published private(set) var rows = [AIComparisonRow]()
    @Published private(set) var working = false
    @Published private(set) var message = ""
    private var generation = UUID()
    private var tasks = [UUID:URLSessionDataTask]()
    private var lastPrompt = ""
    let privacy = AIContentGuard()
    deinit { tasks.values.forEach { $0.cancel() } }

    func links(in model: AIChannelsModel) -> [AIModelLink] {
        let all = model.links
        return selection.compactMap { id in all.first { $0.id == id } }
    }
    func toggle(_ id: UUID) {
        guard !working else { return }
        if selection.contains(id) { selection.removeAll { $0 == id } }
        else if selection.count < 3 { selection.append(id) }
        else { message = "最多对比 3 个模型，请先取消一个。"; return }
        message = ""
    }
    func invalidate(_ ids: Set<UUID>) {
        guard !ids.isDisjoint(with:selection) else { return }
        if working { cancel() }
        selection.removeAll(where:ids.contains)
        message = "模型设置有变更，请重新选择。"
    }
    func clear() {
        guard !working else { return }
        rows = []; message = ""; prompt = ""; lastPrompt = ""
    }
    var inputChanged: Bool { !rows.isEmpty && lastPrompt != prompt }

    func start(_ model: AIChannelsModel, allowOriginal: Bool = false) {
        guard !working else { return }
        let targets = links(in:model)
        let text = prompt.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty, (2...3).contains(targets.count), Set(selection).count == selection.count,
              targets.count == selection.count else { message = "请选择 2 到 3 个不同模型，并填写相同的输入。"; return }
        guard privacy.allow(prompt,profiles:targets.map(\.profile),confirmed:allowOriginal) else { return }
        let batch: [(AIChannel, URLRequest)]
        do {
            batch = try targets.map { target in
                let profile = target.profile
                return (profile, try model.preparedRequest(profile,text:text))
            }
        } catch {
            message = "无法准备全部请求，未发送。" + error.localizedDescription
            return
        }
        // A keychain prompt may have run a nested event loop during preparation.
        guard !working, prompt.trimmingCharacters(in:.whitespacesAndNewlines) == text,
              targets.map(\.profile) == links(in:model).map(\.profile) else {
            message = "输入或模型已变化，请重新确认。"; return
        }
        let token = UUID()
        generation = token
        working = true
        lastPrompt = prompt
        message = ""
        rows = targets.map { AIComparisonRow(id:$0.id,title:$0.title,endpoint:$0.channel.base) }
        for (profile, request) in batch {
            let id = profile.selectedModelID ?? profile.id
            let start = ProcessInfo.processInfo.systemUptime
            let task = model.comparisonTask(request) { [weak self, weak model] data,response,error in
                let reply = Result { try profile.readReply(data,response:response,error:error) }
                let receipt = AIRequestReceipt(model:profile.name + " / " + profile.model,
                    elapsed:ProcessInfo.processInfo.systemUptime - start,data:data,success:(try? reply.get()) != nil)
                DispatchQueue.main.async {
                    guard let self, let model, self.generation == token, self.tasks.removeValue(forKey:id) != nil,
                          let i = self.rows.firstIndex(where:{ $0.id == id }) else { return }
                    var row = self.rows[i], failure: String?
                    row.finished = true
                    do { row.reply = try reply.get() } catch { failure = error.localizedDescription }
                    model.recordResponse(receipt,profile:profile,error:failure)
                    let estimate = model.usage.lastEstimate.map { String(format:"估算 US$%.6f",$0) } ?? "费用未知"
                    row.message = [failure ?? "成功", String(format:"%.2f 秒",receipt.elapsed), estimate].joined(separator:" · ")
                    self.rows[i] = row
                    if self.tasks.isEmpty { self.working = false }
                }
            }
            tasks[id] = task
        }
        tasks.values.forEach { $0.resume() }
    }

    func cancel() {
        guard working else { return }
        generation = UUID()
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        for i in rows.indices where !rows[i].finished {
            rows[i].message = "已取消 · 用量未知"
            rows[i].finished = true
        }
        working = false
        message = "已返回的结果保留。已取消的请求仍可能计费，未收到的用量不计入汇总。"
    }
}

struct AIComparisonView: View {
    @ObservedObject var model: AIChannelsModel
    @ObservedObject var comparison: AIComparison

    var body: some View {
        VStack(alignment:.leading, spacing:11) {
            HStack {
                Text("同一问题，分别作答").font(.system(size:15,weight:.medium))
                Spacer()
                if !model.prompt.isEmpty && comparison.prompt.isEmpty {
                    Button("带入写作内容") { comparison.prompt = model.prompt }
                }
                Button("清空") { comparison.clear() }.disabled(comparison.working)
                Menu("选择模型") {
                    ForEach(model.links) { link in
                        let added = comparison.selection.contains(link.id)
                        Button { comparison.toggle(link.id) } label: {
                            if added { Label(link.title,systemImage:"checkmark") }
                            else { Text(link.title) }
                        }.disabled(!added && comparison.selection.count >= 3)
                    }
                }.fixedSize().disabled(comparison.working || model.links.isEmpty)
            }
            if model.links.count < 2 {
                Button("至少需要两个模型，前往配置…") { model.section = .providers }.buttonStyle(.borderless)
            }
            ForEach(comparison.links(in:model)) { link in
                HStack {
                    VStack(alignment:.leading,spacing:2) {
                        Text(link.title).font(.system(size:13,weight:.medium)).lineLimit(1).truncationMode(.middle)
                        Text(link.channel.base + "  ·  " + link.option.model + "  ·  " + link.option.wire.shortName)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(link.channel.base)
                    }
                    Spacer()
                    Text(price(link.id)).font(.caption).foregroundStyle(.secondary)
                    Button { comparison.toggle(link.id) } label: { Image(systemName:"xmark").frame(width:22,height:22) }
                        .buttonStyle(GlideRowStyle()).disabled(comparison.working).accessibilityLabel("移除" + link.title)
                }
            }
            TextEditor(text:$comparison.prompt).font(.system(size:14)).scrollContentBackground(.hidden)
                .disabled(comparison.working).accessibilityLabel("模型对比输入")
                .padding(8).frame(height:98).background(GlideStyle.field,in:RoundedRectangle(cornerRadius:5))
                .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(.primary.opacity(0.13)))
            AIContentWarning(privacy:comparison.privacy,text:$comparison.prompt) { comparison.start(model,allowOriginal:true) }
            HStack {
                Text("选 2–3 个模型。每个模型都会收到全文，是否计费取决于所选渠道。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Spacer()
                if comparison.working {
                    ProgressView().controlSize(.small)
                    Button("取消剩余请求") { comparison.cancel() }
                } else {
                    Button("发送给 \(comparison.selection.count) 个模型") { comparison.start(model) }
                        .buttonStyle(GlidePrimaryStyle()).fixedSize().disabled(comparison.selection.count < 2 ||
                            comparison.prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
            if !comparison.message.isEmpty { Text(comparison.message).font(.callout) }
            if comparison.inputChanged { Text("以下为上一次输入的结果。").font(.caption).foregroundStyle(.secondary) }
            if !comparison.rows.isEmpty {
                Divider()
                HStack(alignment:.top,spacing:14) {
                    ForEach(comparison.rows) { row in
                        VStack(alignment:.leading,spacing:7) {
                            Text(row.title).font(.system(size:13,weight:.medium)).lineLimit(2).help(row.endpoint)
                            Text(row.message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                            if !row.reply.isEmpty {
                                Button("复制") { model.copyText(row.reply,success:"已复制回复。") }.controlSize(.small)
                                Text(verbatim:row.reply).font(.system(size:13)).lineSpacing(3)
                                    .textSelection(.enabled).fixedSize(horizontal:false, vertical:true)
                            }
                        }.frame(minWidth:0,maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
        }
    }
    private func price(_ id: UUID) -> String {
        guard let rate = model.usage.rate(for:id) else { return "未设置单价" }
        return String(format:"输入 / 输出  US$%.4g / %.4g 每百万 token",rate.input,rate.output)
    }
}
