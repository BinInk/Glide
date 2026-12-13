import SwiftUI

struct AIHealthPanel: View {
    @ObservedObject var model: AIChannelsModel
    let profile: AIChannel

    var body: some View {
        DisclosureGroup("渠道健康") {
            VStack(alignment:.leading,spacing:8) {
                HStack {
                    Text("本次运行的最近响应和失败记录。检测按顺序发送，可能计费。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    if !model.healthProgress.isEmpty {
                        Text(model.healthProgress).font(.caption)
                        Button("停止") { model.stopProbe() }
                    } else {
                        Button("检查本渠道 \(profile.options.count) 个模型…") { model.healthConfirmation = profile }
                            .disabled(model.checking != nil)
                    }
                }
                ForEach(profile.options) { option in
                    VStack(alignment:.leading,spacing:3) {
                        HStack {
                            Text(option.label).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if let check = model.checks[option.id] {
                                Text(check.date.formatted(date:.omitted,time:.standard)).foregroundStyle(.secondary)
                                if let duration = check.elapsed {
                                    Text(String(format:"%.0f ms",duration * 1000)).monospacedDigit()
                                }
                                Text(check.success ? "可用" : "失败")
                            } else { Text(model.checking == option.id ? "正在检查" : "未检查").foregroundStyle(.secondary) }
                        }
                        if let failed = model.lastFailures[option.id] {
                            Text("最近失败 · " + failed.date.formatted() + "  " + failed.message)
                                .foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }.font(.caption)
                }
            }.padding(.leading,5).padding(.vertical,5)
        }.font(.callout)
        .alert("检查此渠道的全部模型？",isPresented:Binding(get:{ model.healthConfirmation != nil },
              set:{ if !$0 { model.healthConfirmation = nil } }),presenting:model.healthConfirmation) { target in
            Button("取消",role:.cancel) {}
            Button("开始检查") { model.checkChannel(target) }
        } message: { target in
            Text("将向 \(target.base) 发送 \(target.options.count) 次「Reply only OK.」，每个模型一次，可能产生费用。不会发送写作内容。")
        }
    }
}

struct AIBudgetEditor: View {
    @ObservedObject var usage: AIUsageModel
    var body: some View {
        DisclosureGroup("预算与提醒 · 全部模型") {
            VStack(alignment:.leading,spacing:9) {
                line("今日", binding:$usage.budgetDraft, stats:usage.today(), limit:usage.dailyBudget, monthly:false)
                line("本月", binding:$usage.monthlyDraft, stats:usage.thisMonth(), limit:usage.monthlyBudget, monthly:true)
                Text("按已填单价和返回的 token 估算。仅能统计现有记录，服务商账单为准。"
                     + (usage.history.enabled ? "启用月预算后，本机汇总最多保留 31 天。" : "当前仅统计本次启动后的请求。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Text(usage.budgetMessage.isEmpty ? "达到 80% 和 100% 时提醒，仍可发送请求。" : usage.budgetMessage)
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical,6)
        }
    }
    private func line(_ name: String, binding: Binding<String>, stats: AIUsageStats, limit: Double?, monthly: Bool) -> some View {
        VStack(alignment:.leading, spacing:4) {
            HStack {
                Text(name)
                TextField("预算（美元）",text:binding).frame(width:103)
                Button("保存") { usage.setBudget(binding.wrappedValue,monthly:monthly) }
                if limit != nil {
                    Button("关闭") { usage.setBudget("",monthly:monthly) }.buttonStyle(.borderless)
                }
                Spacer()
                Text(String(format:"已估 US$%.4f",stats.estimated) + " · \(stats.count - stats.estimates) 次未知")
                    .font(.caption).monospacedDigit()
            }
            if let limit {
                ProgressView(value:min(1,stats.estimated / limit)).tint(GlideStyle.accent)
            }
        }
    }
}

struct AIBudgetWarning: View {
    @ObservedObject var usage: AIUsageModel
    let open: () -> Void
    var body: some View {
        Group { if let message = usage.budgetWarning {
            HStack {
                Label(message,systemImage:"bell").lineLimit(2)
                Spacer()
                Button("查看用量",action:open).buttonStyle(.borderless)
            }.font(.caption)
        } }.onReceive(NotificationCenter.default.publisher(for:.NSCalendarDayChanged)) { _ in usage.refreshDay() }
    }
}
