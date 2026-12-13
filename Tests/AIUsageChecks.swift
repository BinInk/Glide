import Foundation

func checkAIUsage(in scratch: URL) throws {
    let suite = "Glide.UsageFixture." + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let now = Date()
    let first = UUID(), second = UUID()
    let key = AIUsageHistory.storageKey
    var profile = AIChannel()
    profile.name = "PRIVATE_PROVIDER_CANARY"
    profile.model = "PRIVATE_MODEL_CANARY"
    profile.id = first
    profile.base = "https://test.invalid/v1"
    func receipt(_ body: String, daysAgo: Int = 0, success: Bool = true, elapsed: Double = 1.5) -> AIRequestReceipt {
        AIRequestReceipt(model:profile.name + " / " + profile.model, elapsed:elapsed,
            data:Data(body.utf8), success:success,
            date:Calendar.current.date(byAdding:.day,value:-daysAgo,to:now)!)
    }
    let sample = #"{"message":"PRIVATE_PAYLOAD_CANARY","usage":{"input_tokens":80,"output_tokens":20}}"#
    let partial = #"{"usage":{"prompt_tokens":30}}"#
    let model = AIUsageModel(preferences:prefs)
    precondition(!model.history.enabled && model.summary().totals.average == nil)
    model.editPricing(profile)
    model.inputRate = "2"
    model.outputRate = "4"
    model.balance = "24.25"
    model.savePricing(profile)
    model.record(receipt(sample),option:first)
    precondition(model.lastEstimate == 0.00024)
    profile.selectedModelID = second
    model.editPricing(profile)
    precondition(model.inputRate.isEmpty && model.balance == "24.25")
    model.record(receipt(partial,daysAgo:6,elapsed:3),option:second)
    precondition(model.lastEstimate == nil)
    model.record(receipt("{}",daysAgo:6,success:false,elapsed:4.5),option:second)
    model.record(receipt(sample,daysAgo:7),option:first)
    model.record(receipt(sample,daysAgo:29),option:first)
    model.record(receipt(sample,daysAgo:30),option:first)
    precondition(prefs.data(forKey:key) == nil && AIUsageModel(preferences:prefs).summary().totals.count == 0)

    let weekly = model.summary(now:now)
    precondition(weekly.days.count == 7 && weekly.days.first?.stats.count == 2 && weekly.days.last?.stats.count == 1)
    let totals = weekly.totals
    precondition(totals.count == 3 && totals.succeeded == 2 && totals.average == 3)
    precondition(totals.input == 110 && totals.output == 20 && totals.inputReports == 2 && totals.outputReports == 1)
    precondition(totals.incomplete == 2 && totals.estimates == 1 && totals.estimated == 0.00024)
    precondition(weekly.groups.count == 2)
    model.days = 1
    precondition(model.summary(now:now).totals.count == 1)
    model.days = 30
    precondition(model.summary(now:now).totals.count == 5)
    model.group = AIUsageBucket.group(for:second)
    let filtered = model.summary(now:now).totals
    precondition(filtered.count == 2 && filtered.outputReports == 0 && filtered.successRate == 0.5)
    model.setHistory(true)
    let persisted = try JSONDecoder().decode([AIUsageBucket].self,from:prefs.data(forKey:key)!)
    let payload = String(decoding:prefs.data(forKey:key)!,as:UTF8.self)
    precondition(persisted.count == 4 && !payload.contains("CANARY") && !payload.contains("test.invalid"))
    precondition(!payload.contains(first.uuidString) && !payload.contains(second.uuidString))
    let restored = AIUsageModel(preferences:prefs)
    precondition(restored.history.enabled && restored.history.details.isEmpty && restored.count == 0)
    precondition(restored.summary(now:now).totals.count == 3)
    restored.record(receipt(sample),option:first)
    precondition(restored.summary(now:now).totals.count == 4)
    restored.setHistory(false)
    precondition(prefs.data(forKey:key) == nil && restored.summary(now:now).totals.count == 1)
    precondition(AIUsageModel(preferences:prefs).summary(now:now).totals.count == 0)
    let invalid = receipt(#"{"usage":{"input_tokens":true,"output_tokens":-42}}"#)
    precondition(invalid.input == nil && invalid.output == nil)
    let fractional = receipt(#"{"usage":{"input_tokens":0,"output_tokens":3.2}}"#)
    precondition(fractional.input == 0 && fractional.output == nil)
    for _ in 1...53 { restored.record(invalid, option:second) }
    precondition(restored.history.details.count == 50 && restored.summary(now:now).totals.count == 54)
    restored.setHistory(true)
    restored.clearUsage()
    precondition(prefs.data(forKey:key) == nil && restored.count == 0 && restored.last == nil && restored.lastEstimate == nil)
    precondition(restored.history.details.isEmpty && restored.summary(now:now).totals.count == 0)
    profile.selectedModelID = first
    restored.editPricing(profile)
    precondition(restored.inputRate == "2.0" && restored.balance == "24.25")
    print("PASS: AI usage day/7d/30d, model filters, missing tokens, pricing, bounded session detail, optional anonymous totals, restart and erasure")
}
