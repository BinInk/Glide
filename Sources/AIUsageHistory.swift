import Foundation
import CryptoKit

/// The only persisted unit of history. No request ID, timestamp, message, raw
/// provider name, endpoint or key account is part of the on-disk representation.
struct AIUsageBucket: Codable {
    let day: Date
    let group: String
    var totals = AIUsageStats()

    static func group(for option: UUID) -> String {
        SHA256.hash(data: Data(("Glide.Usage.v1." + option.uuidString).utf8)).prefix(16)
            .map { String(format: "%02x", $0) }.joined()
    }
}

struct AIUsageStats: Codable {
    private(set) var count = 0
    private(set) var succeeded = 0
    private(set) var elapsed = 0.0
    private(set) var input = 0
    private(set) var output = 0
    private(set) var inputReports = 0
    private(set) var outputReports = 0
    private(set) var incomplete = 0
    private(set) var estimated = 0.0
    private(set) var estimates = 0

    var average: Double? { count > 0 ? elapsed / Double(count) : nil }
    var successRate: Double? { count > 0 ? Double(succeeded) / Double(count) : nil }

    init() {}

    init(receipt: AIRequestReceipt, estimate: Double?) {
        count = 1
        succeeded = receipt.success ? 1 : 0
        elapsed = receipt.elapsed
        if let tokens = receipt.input { input = tokens; inputReports = 1 }
        if let tokens = receipt.output { output = tokens; outputReports = 1 }
        incomplete = inputReports == 0 || outputReports == 0 ? 1 : 0
        if let estimate { estimated = estimate; estimates = 1 }
    }

    mutating func add(_ other: Self) {
        // Never narrow a large server counter to a negative token balance.
        func sum(_ a: Int, _ b: Int) -> Int {
            let result = a.addingReportingOverflow(b)
            return result.overflow ? Int.max : result.partialValue
        }
        count = sum(count, other.count)
        succeeded = sum(succeeded, other.succeeded)
        elapsed += other.elapsed
        input = sum(input, other.input)
        output = sum(output, other.output)
        inputReports = sum(inputReports, other.inputReports)
        outputReports = sum(outputReports, other.outputReports)
        incomplete = sum(incomplete, other.incomplete)
        if (estimated + other.estimated).isFinite {
            estimated += other.estimated
            estimates = sum(estimates, other.estimates)
        }
    }
}

struct AIUsageDetail: Identifiable {
    var id: UUID { receipt.id }
    let receipt: AIRequestReceipt
    let group: String
    let estimate: Double?
}

struct AIUsageSummary {
    struct Day: Identifiable {
        let id: Date
        var stats = AIUsageStats()
    }
    var days: [Day]
    var totals = AIUsageStats()
    var groups: [String: AIUsageStats] = [:]

    init(buckets: [AIUsageBucket], length: Int, selected: String?, now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for:now)
        days = (0..<min(31,max(1,length))).reversed().compactMap { offset -> Day? in
            calendar.date(byAdding:.day,value:-offset,to:today).map { Day(id:$0) }
        }
        let indexes = Dictionary(uniqueKeysWithValues: days.enumerated().map { ($1.id, $0) })
        for bucket in buckets {
            guard let index = indexes[calendar.startOfDay(for:bucket.day)] else { continue }
            groups[bucket.group,default:AIUsageStats()].add(bucket.totals)
            guard selected == nil || selected == bucket.group else { continue }
            totals.add(bucket.totals)
            days[index].stats.add(bucket.totals)
        }
    }
}

/// A disabled history never carries data over from a previous launch. Unit prices
/// and hand-entered balances have their own preference keys and lifetime.
struct AIUsageHistory {
    static let monthlyKey = "Glide.AI.MonthlyBudget"
    var retentionDays: Int { prefs.double(forKey:Self.monthlyKey) > 0 ? 31 : 30 }
    mutating func updateRetention() {
        prune(Date())
        persist()
    }
    static let storageKey = "usageDailyTotals.v1"
    static let enabledKey = "keepUsageTotals.v1"
    private let prefs: UserDefaults
    private(set) var enabled: Bool
    private(set) var details = [AIUsageDetail]()
    private(set) var buckets = [AIUsageBucket]()
    private var session = [AIUsageBucket]()
    private var latestDay: Date

    init(_ prefs: UserDefaults, now: Date = Date()) {
        self.prefs = prefs
        latestDay = Calendar.current.startOfDay(for:now)
        enabled = prefs.bool(forKey:Self.enabledKey)
        guard enabled else { prefs.removeObject(forKey:Self.storageKey); return }
        if let data = prefs.data(forKey:Self.storageKey),
           let saved = try? JSONDecoder().decode([AIUsageBucket].self, from:data) {
            buckets = saved
        }
        prune(now)
        persist()
    }

    private mutating func prune(_ now: Date) {
        let calendar = Calendar.current
        latestDay = calendar.startOfDay(for:now)
        guard let cutoff = calendar.date(byAdding:.day, value:1-retentionDays, to:latestDay) else { return }
        buckets.removeAll { $0.day < cutoff }
        session.removeAll { $0.day < cutoff }
        details.removeAll { $0.receipt.date < cutoff }
    }

    mutating func refreshDay(_ now: Date) {
        guard !Calendar.current.isDate(now, inSameDayAs: latestDay) else { return }
        prune(now)
        persist()
    }

    mutating func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        enabled = value
        prefs.set(value,forKey:Self.enabledKey)
        if !enabled {
            buckets = session
            prefs.removeObject(forKey:Self.storageKey)
        }
        persist()
    }

    mutating func clear() {
        buckets.removeAll()
        session.removeAll()
        details.removeAll()
        prefs.removeObject(forKey: Self.storageKey)
    }

    private func persist() {
        guard enabled, !buckets.isEmpty else {
            prefs.removeObject(forKey: Self.storageKey)
            return
        }
        if let encoded = try? JSONEncoder().encode(buckets) {
            prefs.set(encoded, forKey:Self.storageKey)
        }
    }

    mutating func record(_ detail: AIUsageDetail, now: Date) {
        let day = Calendar.current.startOfDay(for:detail.receipt.date)
        let totals = AIUsageStats(receipt:detail.receipt,estimate:detail.estimate)
        func insert(_ target: inout [AIUsageBucket]) {
            if let i = target.lastIndex(where: { $0.group == detail.group && $0.day == day }) {
                target[i].totals.add(totals)
            } else {
                target.append(AIUsageBucket(day:day, group:detail.group, totals:totals))
            }
        }
        insert(&buckets)
        insert(&session)
        details.insert(detail, at:0)
        if details.count > 50 { details.removeLast() }
        prune(now)
        persist()
    }
}
