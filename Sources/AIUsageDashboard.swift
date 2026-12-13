import SwiftUI

struct AIUsageDashboard: View {
    @ObservedObject var channels: AIChannelsModel
    @ObservedObject private var usage: AIUsageModel

    init(channels: AIChannelsModel) {
        self.channels = channels
        self.usage = channels.usage
    }

    private var names: [String:String] {
        var map: [String:String] = [:]
        for channel in channels.channels {
            for option in channel.options {
                let wire = option.wire == .chat ? "Chat" : option.wire == .responses ? "Responses" : "Messages"
                map[AIUsageBucket.group(for:option.id)] = channel.name + " / " + option.label + " · " + wire
            }
        }
        return map
    }

    private func groupTitle(_ id: String, in names: [String:String]) -> String {
        if id == AIUsageBucket.group(for:AIUsageModel.draftOption) { return "未保存配置的连接测试" }
        return names[id] ?? "已移除的模型 · " + id.prefix(5)
    }

    // Pricing follows the filter without activating a different channel.
    private var pricingProfile: AIChannel? {
        guard let group = usage.group else { return channels.active }
        for var channel in channels.channels {
            if let option = channel.options.first(where:{ AIUsageBucket.group(for:$0.id) == group }) {
                channel.apply(option)
                return channel
            }
        }
        return nil
    }

    var body: some View {
        let summary = usage.summary()
        let labels = names
        let available = Set(usage.history.buckets.map(\.group)).union(labels.keys)
        VStack(alignment:.leading, spacing:15) {
            HStack(spacing:12) {
                Picker("查看日期",selection:$usage.days) {
                    Text("今天").tag(1)
                    Text("7 天").tag(7)
                    Text("30 天").tag(30)
                    Text("本月").tag(0)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Menu {
                    Button("全部模型") { usage.group = nil }
                    Divider()
                    ForEach(available.sorted { groupTitle($0,in:labels) < groupTitle($1,in:labels) },id:\.self) { id in
                        Button { usage.group = id } label: {
                            if usage.group == id { Label(groupTitle(id,in:labels),systemImage:"checkmark") }
                            else { Text(groupTitle(id,in:labels)) }
                        }
                    }
                } label: {
                    Text(usage.group.map { groupTitle($0,in:labels) } ?? "全部模型")
                        .lineLimit(1).truncationMode(.middle)
                }.frame(maxWidth:205,alignment:.leading).disabled(available.isEmpty)
                Spacer(minLength:0)
                Button { usage.float() } label: {
                    Label("浮窗",systemImage:"rectangle.on.rectangle")
                }.help("浮动显示本次运行的最近一条请求").fixedSize()
            }
            if summary.totals.count == 0 {
                HStack(spacing:12) {
                    Image(systemName:"chart.bar").font(.system(size:19))
                    VStack(alignment:.leading,spacing:4) {
                        Text("所选范围内还没有请求").font(.system(size:13,weight:.medium))
                        Text("在 Glide 中发送消息后，可在这里查看用量和响应时间。").font(.caption)
                    }
                    Spacer()
                    if usage.group != nil { Button("查看全部模型") { usage.group = nil } }
                }.foregroundStyle(.secondary).padding(.vertical,16)
            } else {
                metrics(summary.totals)
                if summary.days.count > 1 {
                    AIUsageTrend(days:summary.days)
                }
                Text(summaryLine(summary.totals)).font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            AIBudgetEditor(usage:usage)
            if let profile = pricingProfile {
                AIPriceEntry(usage:usage,profile:profile)
                Divider()
            }
            if summary.totals.count > 0 {
                details(summary:summary,names:labels)
            }
            HStack {
                Toggle("在本机保留最近 \(usage.history.retentionDays) 天汇总",isOn:Binding(get:{ usage.history.enabled },set:usage.setHistory))
                    .toggleStyle(.switch).controlSize(.small)
                Spacer()
                Button("清空统计…") { usage.confirmClear = true }
                    .disabled(usage.history.buckets.isEmpty)
            }
            Text("仅统计 Glide 写作、对比和连接检查。开启后保存本次及后续的每日汇总。\n不保存正文、密钥或模型名。关闭即删除磁盘统计，保留本次运行数据。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .onAppear { usage.refreshDay() }
        .onReceive(NotificationCenter.default.publisher(for:.NSCalendarDayChanged)) { _ in usage.refreshDay() }
        .alert("清空所有用量统计？",isPresented:$usage.confirmClear) {
            Button("取消",role:.cancel) {}
            Button("清空",role:.destructive) { usage.clearUsage() }
        } message: { Text("移除所有模型的本机汇总和本次运行明细。已填写的单价和余额将保留。") }
    }

    private func metrics(_ s: AIUsageStats) -> some View {
        HStack(alignment:.top,spacing:10) {
            metric("请求",s.count.formatted())
            metric("成功率",s.successRate.map { $0.formatted(.percent.precision(.fractionLength(0...1))) } ?? "—")
            metric("平均耗时",s.average.map { String(format:"%.2f 秒",$0) } ?? "—")
            metric("输入 token",s.inputReports > 0 ? s.input.formatted() : "未报告")
            metric("输出 token",s.outputReports > 0 ? s.output.formatted() : "未报告")
        }
    }

    private func metric(_ name:String, _ value:String) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size:18,weight:.medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65).help(value)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func summaryLine(_ s:AIUsageStats) -> String {
        let tokens = s.incomplete > 0 ? "\(s.incomplete) 次用量不完整，仅合计已报告的 token" : "所有请求均已报告用量"
        let price = s.estimates > 0 ? String(format:"%d 次可估算，共 US$%.6f",s.estimates,s.estimated) : "暂无可估算的费用"
        return tokens + "   ·   " + price
    }

    @ViewBuilder private func details(summary:AIUsageSummary,names:[String:String]) -> some View {
        let groups = summary.groups.keys.sorted { summary.groups[$0]!.count > summary.groups[$1]!.count }
        if usage.group == nil && groups.count > 1 {
            DisclosureGroup("按模型比较") {
                ForEach(groups,id:\.self) { id in
                    if let stats = summary.groups[id] {
                        Button { usage.group = id } label: {
                            HStack(spacing:10) {
                                Text(groupTitle(id,in:names)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength:5)
                                Text("\(stats.count) 次 · 成功 \(stats.succeeded) 次")
                                Text(stats.average.map { String(format:"平均 %.2f 秒",$0) } ?? "—")
                                Image(systemName:"chevron.right")
                            }.font(.callout).monospacedDigit().padding(6)
                        }.buttonStyle(GlideRowStyle())
                    }
                }
            }
            Divider()
        }
        let items = usage.history.details.filter { item in
            (usage.group == nil || usage.group == item.group) && summary.days.contains { Calendar.current.isDate(item.receipt.date,inSameDayAs:$0.id) }
        }
        if !items.isEmpty {
            DisclosureGroup("本次运行明细 · 最近 \(items.count) 条") {
                ForEach(items) { item in
                    HStack(spacing:10) {
                        Text(item.receipt.date.formatted(date:.omitted,time:.standard)).foregroundStyle(.secondary)
                        Text(item.receipt.model).lineLimit(1).truncationMode(.middle).help(item.receipt.model)
                        Spacer(minLength:3)
                        Text("入 " + (item.receipt.input.map(String.init) ?? "—") + "  出 " + (item.receipt.output.map(String.init) ?? "—"))
                        Text(String(format:"%.2f 秒",item.receipt.elapsed))
                        Text(item.receipt.success ? "成功" : "失败").fontWeight(.medium)
                    }.font(.callout).monospacedDigit().padding(.vertical,4)
                    .help(item.receipt.date.formatted() + (item.estimate.map { String(format:"  ·  估算 US$%.6f",$0) } ?? ""))
                }
            }
            Divider()
        }
    }
}

private struct AIUsageTrend: View {
    let days:[AIUsageSummary.Day]
    var body: some View {
        let upper = max(1,days.map(\.stats.count).max() ?? 0)
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text("每日请求")
                Spacer()
                Text("峰值 \(upper) 次")
            }
            HStack(alignment:.bottom,spacing:days.count > 7 ? 4 : 8) {
                ForEach(days) { day in
                    let title = day.id.formatted(date:.abbreviated,time:.omitted) + " · \(day.stats.count) 次，成功 \(day.stats.succeeded) 次"
                    VStack(spacing:0) {
                        Spacer(minLength:0)
                        RoundedRectangle(cornerRadius:2)
                            .fill(GlideStyle.accent.opacity(day.stats.count == 0 ? 0.12 : 0.77))
                            .frame(maxWidth:40)
                            .frame(height:max(2,52*CGFloat(day.stats.count)/CGFloat(upper)))
                    }.frame(maxWidth:.infinity).contentShape(Rectangle()).help(title)
                        .accessibilityElement(children:.ignore).accessibilityLabel(title)
                }
            }.frame(height:52)
            HStack {
                if let first = days.first { Text(first.id.formatted(.dateTime.month().day())) }
                Spacer()
                Text("今天")
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}
