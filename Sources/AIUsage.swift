import SwiftUI

struct AIRequestReceipt: Identifiable {
    let id = UUID()
    let date: Date
    let model: String
    let elapsed: TimeInterval
    let input: Int?
    let output: Int?
    let success: Bool
    init(model: String, elapsed: TimeInterval, data: Data?, success: Bool, date: Date = Date()) {
        self.date = date
        self.model = model
        self.elapsed = elapsed.isFinite ? max(0,elapsed) : 0
        self.success = success
        let body = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let usage = body?["usage"] as? [String: Any]
        func tokens(_ item: Any?) -> Int? {
            guard let value = item as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  let count = value as? Int, count >= 0 else { return nil }
            return count
        }
        input = tokens(usage?["input_tokens"] ?? usage?["prompt_tokens"])
        output = tokens(usage?["output_tokens"] ?? usage?["completion_tokens"])
    }
}
final class AIUsageModel: ObservableObject {
    // Probes against a modified draft share a separate, unpriced grouping.
    static let draftOption = UUID(uuidString:"EA2F8FEA-B3B9-4027-AF11-E60C8F759471")!
    @Published private(set) var count = 0
    @Published private(set) var last: AIRequestReceipt?
    struct Rates: Codable { let input: Double; let output: Double }
    struct Balance: Codable { let value: Double; let date: Date }
    @Published private(set) var history: AIUsageHistory
    @Published var days = 7
    @Published var group: String?
    @Published var confirmClear = false
    private let prefs: UserDefaults
    @Published private(set) var dailyBudget: Double?
    @Published private(set) var monthlyBudget: Double?
    @Published var monthlyDraft = ""
    @Published var budgetDraft = ""
    @Published var budgetMessage = ""
    func setBudget(_ raw: String, monthly: Bool = false) {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.isEmpty || (Double(line).map { $0.isFinite && $0 > 0 && $0 <= 1e9 } ?? false) else {
            budgetMessage = "请输入正数，留空可关闭提醒。"; return
        }
        let limit = Double(line)
        let key = monthly ? AIUsageHistory.monthlyKey : "Glide.AI.DailyBudget"
        if let limit { prefs.set(limit,forKey:key) }
        else { prefs.removeObject(forKey:key) }
        if monthly {
            monthlyBudget = limit
            monthlyDraft = line
            history.updateRetention()
        } else {
            dailyBudget = limit
            budgetDraft = line
        }
        budgetMessage = limit == nil ? "该提醒已关闭。" : "达到 80% 和 100% 时在 AI 面板提醒。"
    }
    func rate(for id: UUID) -> Rates? { rates[id.uuidString] }
    func today(now: Date = Date()) -> AIUsageStats {
        AIUsageSummary(buckets:history.buckets,length:1,selected:nil,now:now).totals
    }
    func thisMonth(now: Date = Date()) -> AIUsageStats {
        AIUsageSummary(buckets:history.buckets,length:Calendar.current.component(.day,from:now),selected:nil,now:now).totals
    }
    var budgetWarning: String? {
        guard monthlyBudget != nil || dailyBudget != nil else { return nil }
        func line(_ target: String, _ spent: Double, _ limit: Double?) -> String? {
            guard let limit, spent >= limit * 0.8 else { return nil }
            return (spent >= limit ? "已达到" + target + "预算" : target + "预算已用至少 80%") +
                String(format:" · 估算 US$%.4f / %.4f",spent,limit)
        }
        let warnings = [line("今日",today().estimated,dailyBudget),
                        line("本月",thisMonth().estimated,monthlyBudget)].compactMap { $0 }
        return warnings.isEmpty ? nil : warnings.joined(separator:"\n")
    }
    private var rates: [String:Rates]
    @Published private(set) var balances: [String:Balance]
    @Published var inputRate = ""
    @Published var outputRate = ""
    @Published var balance = ""
    @Published var message = ""
    @Published private(set) var lastEstimate: Double?
    init(preferences: UserDefaults) {
        prefs = preferences
        let savedBudget = preferences.double(forKey:"Glide.AI.DailyBudget")
        if savedBudget > 0 && savedBudget.isFinite {
            dailyBudget = savedBudget; budgetDraft = String(savedBudget)
        }
        let month = preferences.double(forKey:AIUsageHistory.monthlyKey)
        if month > 0 && month.isFinite {
            monthlyBudget = month; monthlyDraft = String(month)
        }
        history = AIUsageHistory(preferences)
        rates = preferences.data(forKey:"usageUnitPrices").flatMap { try? JSONDecoder().decode([String:Rates].self,from:$0) } ?? [:]
        balances = preferences.data(forKey:"reportedBalances").flatMap { try? JSONDecoder().decode([String:Balance].self,from:$0) } ?? [:]
    }
    func editPricing(_ profile: AIChannel) {
        let rate = rates[(profile.selectedModelID ?? profile.id).uuidString]
        inputRate = rate.map { String($0.input) } ?? ""
        outputRate = rate.map { String($0.output) } ?? ""
        balance = balances[profile.id.uuidString].map { String($0.value) } ?? ""
        message = ""
    }
    func savePricing(_ profile: AIChannel) {
        let option = (profile.selectedModelID ?? profile.id).uuidString
        let rate: Rates?
        if inputRate.isEmpty && outputRate.isEmpty { rate = nil }
        else {
            guard let a = Double(inputRate), let b = Double(outputRate), a.isFinite, b.isFinite, a >= 0, b >= 0 else { message = "请输入有效的非负单价，或同时留空。"; return }
            rate = Rates(input:a,output:b)
        }
        if balance.isEmpty { balances[profile.id.uuidString] = nil }
        else {
            guard let value = Double(balance), value.isFinite else { message = "请填写有效的余额或留空。"; return }
            if value != balances[profile.id.uuidString]?.value { balances[profile.id.uuidString] = Balance(value:value,date:Date()) }
        }
        rates[option] = rate
        prefs.set(try? JSONEncoder().encode(rates),forKey:"usageUnitPrices")
        prefs.set(try? JSONEncoder().encode(balances),forKey:"reportedBalances")
        message = "已保存本机记录。"
    }
    private var panel: NSPanel?
    func record(_ receipt: AIRequestReceipt, option: UUID) {
        count += 1; last = receipt; lastEstimate = nil
        if let rate = rates[option.uuidString], let input = receipt.input, let output = receipt.output {
            let estimate = (rate.input * Double(input) + rate.output * Double(output)) / 1000000
            if estimate.isFinite { lastEstimate = estimate }
        }
        let detail = AIUsageDetail(receipt:receipt,group:AIUsageBucket.group(for:option),estimate:lastEstimate)
        history.record(detail,now:Date())
    }
    func summary(now: Date = Date()) -> AIUsageSummary {
        let length = days == 0 ? Calendar.current.component(.day,from:now) : days
        return AIUsageSummary(buckets:history.buckets, length:length, selected:group, now:now)
    }
    func refreshDay() {
        history.refreshDay(Date())
        if let group, !history.buckets.contains(where:{ $0.group == group }) { self.group = nil }
    }
    func setHistory(_ enabled: Bool) {
        history.setEnabled(enabled)
        group = nil
    }
    func clearUsage() {
        history.clear()
        count = 0
        last = nil
        lastEstimate = nil
        group = nil
    }
    func float() {
        if panel == nil {
            let window = NSPanel(contentRect: CGRect(x:0,y:0,width:324,height:116), styleMask:[.titled,.closable,.utilityWindow], backing:.buffered,defer:false)
            window.title = "Glide · 本次运行用量"
            window.level = .floating
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: AIUsageView(model:self).padding(12))
            window.center()
            panel = window
        }
        panel?.orderFrontRegardless()
    }
}
struct AIUsageView: View {
    @ObservedObject var model: AIUsageModel
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text("本次运行").foregroundStyle(.secondary)
                Spacer()
                Text("\(model.count) 次请求").fontWeight(.medium)
            }.monospacedDigit()
            if let item = model.last {
                HStack {
                    Text(item.model).font(.system(size:13,weight:.medium)).lineLimit(1).truncationMode(.middle).help(item.model)
                    Spacer(minLength:4)
                    Text((item.success ? "成功" : "失败") + String(format:" · %.2f 秒",item.elapsed)).fixedSize()
                }
                if let cost = model.lastEstimate { Text(String(format:"按本机单价估算 · US$%.6f",cost)) }
                Text("输入 \(item.input.map(String.init) ?? "未知") / 输出 \(item.output.map(String.init) ?? "未知") token")
            } else {
                Text("完成一次请求后，这里会显示模型与用量。").foregroundStyle(.secondary)
            }
        }.font(.caption).frame(maxWidth:.infinity, alignment:.leading)
    }
}
enum AIWritingAction: String, CaseIterable {
    case translate = "翻译成中文", polish = "润色", explain = "解释", summarize = "摘要", code = "代码审查"
    func prompt(_ input: String) -> String {
        let instruction: String
        switch self {
        case .translate: instruction = "翻译成中文，注意保留原文中的变更、时间、地点和数字。只需译文，无需解释。"
        case .polish: instruction = "请重写下文，改用简明得体的书面语。用原文的语言，只返回正文，不添加任何新信息。"
        case .summarize: instruction = "用原文的语言简要概括要点。保留关键数字、决定和待办，不补充原文没有的事实。"
        case .explain: instruction = "请用简明中文解释以下内容，说明关键概念和上下文。不确定的地方请明确指出。"
        case .code: instruction = "请审查下面的代码，按重要性指出可复现的问题、影响及修复建议。"
        }
        return instruction + "\n\n" + input
    }
}


struct AIPriceEntry: View {
    @ObservedObject var usage: AIUsageModel
    let profile: AIChannel
    var body: some View {
        DisclosureGroup("单价与余额记录") {
            VStack(alignment:.leading,spacing:7) {
                Text(profile.name + " · " + (profile.selectedOption?.label ?? profile.model))
                    .font(.callout).lineLimit(1).truncationMode(.middle)
                Text("按每百万 token 填写美元单价，仅对后续请求估算。余额按渠道手动记录。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("输入单价",text:$usage.inputRate); TextField("输出单价",text:$usage.outputRate)
                    TextField("手动余额（美元）",text:$usage.balance)
                    Button("保存") { usage.savePricing(profile) }
                }
                if let balance = usage.balances[profile.id.uuidString] {
                    Text("余额来源 · 手动记录 · " + balance.date.formatted() + String(format:" · US$%.2f",balance.value))
                }
                if !usage.message.isEmpty { Text(usage.message).font(.caption) }
            }.onAppear { usage.editPricing(profile) }
            .onChange(of:profile) { _, changed in usage.editPricing(changed) }
        }
    }
}
