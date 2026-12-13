import AppKit
import Foundation
import CoreText
import PDFKit

private final class AIExpansionVault: AISecretStore {
    var values = [UUID:String]()
    let service = "Glide.ExpansionFixture"
    func get(_ id: UUID) throws -> String {
        guard let value = values[id] else { throw AIError("未找到测试凭据。") }
        return value
    }
    func set(_ value: String, for id: UUID) throws { values[id] = value }
    func remove(_ id: UUID) throws { values[id] = nil }
}

private final class AIExpansionProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var requests = [(String,String)]()
    static func history() -> [(String,String)] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private func bytes() -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data(), bytes = [UInt8](repeating:0,count:4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&bytes,maxLength:bytes.count)
            guard n > 0 else { break }
            data.append(contentsOf:bytes.prefix(n))
        }
        return data
    }
    override func startLoading() {
        guard let url = request.url, let client, ["fixture.invalid","127.0.0.1"].contains(url.host),
              request.httpMethod == "POST", let body = bytes(),
              let payload = try? JSONSerialization.jsonObject(with:body) as? [String:Any],
              let name = payload["model"] as? String,
              let text = (payload["messages"] as? [[String:String]])?.first?["content"] else {
            fatalError("unexpected fixture request")
        }
        Self.lock.lock(); Self.requests.append((name,text)); Self.lock.unlock()
        guard name != "slow" else { return }
        let bad = name == "bad"
        let response = HTTPURLResponse(url:url,statusCode:bad ? 429 : 200,httpVersion:nil,headerFields:nil)!
        let result: [String:Any] = bad
            ? ["error":["message":"REMOTE_CANARY"]]
            : ["choices":[["message":["content":"reply-" + name]]], "usage":["prompt_tokens":20,"completion_tokens":5]]
        client.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:result))
        client.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func checkAIExpansion(in scratch: URL) throws {
    func wait(_ label: String, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(6)
        while !condition() && Date() < until { RunLoop.main.run(until:Date().addingTimeInterval(0.008)) }
        precondition(condition(),label)
    }
    let suite = "Glide.AI.Expansion." + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    let vault = AIExpansionVault()
    let board = NSPasteboard.withUniqueName()
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [AIExpansionProtocol.self]
    let session = URLSession(configuration:config)
    defer { session.invalidateAndCancel(); board.releaseGlobally(); prefs.removePersistentDomain(forName:suite) }
    func make() -> AIChannelsModel {
        AIChannelsModel(preferences:prefs,vault:vault,session:session,board:board)
    }
    let model = make()
    model.beginAdding(.ollama)
    model.draft.model = "local"; model.extraModelIDs = ["bad"]; model.save()
    let local = model.active!
    model.beginAdding(.custom)
    model.draft.base = "https://fixture.invalid/v1"; model.draft.name = "Remote"; model.newKey = "fixture-secret"
    model.draft.model = "remote"; model.extraModelIDs = ["slow"]; model.save()
    let remote = model.active!
    model.routing.preferLocal = true
    model.prepareWriting("target",action:.translate)
    precondition(model.writingProfile?.model == "local" && model.active?.model == "remote")
    model.bind(.code,id:remote.id)
    model.applyWritingAction(.code)
    precondition(model.writingProfile?.model == "remote" && model.prompt == AIWritingAction.code.prompt("target"))
    let restored = make()
    restored.prepareWriting("target",action:.code)
    precondition(restored.writingProfile?.id == remote.id && restored.routing.preferLocal)
    let initialCount = AIExpansionProtocol.history().count
    let privateText = "Authorization: Bearer PRIVATE_CANARY_123456"
    model.prepareWriting(privateText)
    model.send()
    precondition(!model.working && model.privacy.matches > 0 && !model.privacy.masked.contains("PRIVATE_CANARY"))
    model.writingOverride = remote.id
    model.send(allowOriginal:true)
    precondition(!model.working && AIExpansionProtocol.history().count == initialCount)
    model.send()
    model.prompt = model.privacy.masked
    model.send()
    wait("masked writing") { !model.working }
    precondition(AIExpansionProtocol.history().last?.0 == "remote" && model.result == "reply-remote")
    let items = model.templates
    items.draft.name = "复述"; items.draft.body = "中文复述 {{文本}}"
    precondition(items.save() && make().templates.items.count == 1)
    items.edit(items.items.first)
    items.draft.name = "重写"
    precondition(items.save() && items.items.count == 1)
    model.prepareWriting("工作汇报")
    model.usePrompt(items.items[0])
    precondition(model.prompt == "中文复述 工作汇报")
    items.remove(items.items[0].id)
    items.draft.name = "测试"; items.draft.body = privateText
    precondition(!items.save() && make().templates.items.isEmpty)
    let meter = model.usage
    meter.editPricing(local)
    meter.inputRate = "4"; meter.outputRate = "4"; meter.savePricing(local)
    meter.setBudget("0.00012")
    model.checkChannel(local)
    wait("health queue") { model.checking == nil && model.healthProgress.isEmpty }
    let failedID = local.options[1].id
    precondition(model.lastFailures[failedID]?.message.contains("429") == true)
    precondition(model.lastFailures[failedID]?.diagnostic.contains("REMOTE_CANARY") == false)
    precondition(model.checks[local.id]?.elapsed != nil && meter.count == 3)
    precondition(model.active == remote && model.prompt == "中文复述 工作汇报")
    precondition(AIExpansionProtocol.history().suffix(2).allSatisfy { $0.1 == "Reply only OK." })
    precondition(meter.budgetWarning?.contains("80%") == true)
    precondition(make().usage.dailyBudget == meter.dailyBudget && make().usage.today().count == 0)
    let comparison = model.comparison
    comparison.selection = [local.id,failedID,remote.id]
    comparison.prompt = privateText
    comparison.start(model)
    precondition(!comparison.working && comparison.privacy.matches > 0)
    comparison.prompt = "shared"
    comparison.start(model)
    wait("parallel replies") { !comparison.working }
    precondition(comparison.rows.count == 3 && comparison.rows[0].reply == "reply-local" && comparison.rows[1].message.contains("429"))
    precondition(comparison.rows[2].reply == "reply-remote" && meter.count == 6)
    precondition(meter.budgetWarning?.contains("已达到") == true && meter.today().estimates == 2)
    precondition(AIExpansionProtocol.history().suffix(3).allSatisfy { $0.1 == "shared" })
    meter.setBudget("0.00018",monthly:true)
    precondition(meter.budgetWarning?.contains("本月") == true && make().usage.monthlyBudget == 0.00018)
    precondition(meter.history.retentionDays == 31)
    let calendar = Calendar.current
    let end = calendar.date(from:DateComponents(year:2026,month:12,day:31,hour:12))!
    let first = calendar.date(byAdding:.day,value:-30,to:end)!
    var buckets = AIUsageHistory(prefs,now:end)
    let firstReceipt = AIRequestReceipt(model:"early",elapsed:1,data:nil,success:true,date:first)
    buckets.record(AIUsageDetail(receipt:firstReceipt,group:"id",estimate:1),now:end)
    let report = AIUsageSummary(buckets:buckets.buckets,length:31,selected:nil,now:end)
    precondition(report.days.count == 31 && report.days.first?.stats.count == 1 && report.totals.estimated == 1)
    meter.setBudget("",monthly:true)
    precondition(meter.monthlyBudget == nil && meter.history.retentionDays == 30)
    comparison.selection = [local.id,remote.options[1].id]
    comparison.start(model)
    wait("one comparison reply") { comparison.rows.first?.finished == true }
    comparison.cancel()
    RunLoop.main.run(until:Date().addingTimeInterval(0.06))
    precondition(!comparison.working && comparison.rows.first?.reply == "reply-local" && meter.count == 7)
    precondition(comparison.rows.last?.message.contains("已取消") == true)
    precondition(!AIExpansionProtocol.history().contains { $0.1.contains("PRIVATE_CANARY") })
    let knowledge = model.knowledge
    let root = scratch.appendingPathComponent("知识库-" + UUID().uuidString)
    let folder = root.appendingPathComponent("子目录")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let md = folder.appendingPathComponent("会议.md")
    try Data("会议摘要\nGlide 讨论与本地检索".utf8).write(to:md)
    try Data("Glide 文件".utf8).write(to:root.appendingPathComponent("笔记.txt"))
    try Data("Glide 隐藏".utf8).write(to:root.appendingPathComponent(".隐藏.md"))
    try FileManager.default.createSymbolicLink(at:root.appendingPathComponent("忽略链接.txt"),withDestinationURL:md)
    let pdf = root.appendingPathComponent("示例.pdf")
    var bounds = CGRect(x:0,y:0,width:300,height:150)
    let context = CGContext(pdf as CFURL,mediaBox:&bounds,nil)!
    context.beginPDFPage(nil)
    context.textPosition = CGPoint(x:30,y:60)
    let line = NSAttributedString(string:"Glide PDF fixture",attributes:[.font:NSFont.systemFont(ofSize:18)])
    CTLineDraw(CTLineCreateWithAttributedString(line),context)
    context.endPDFPage(); context.closePDF()
    let before = AIExpansionProtocol.history().count
    knowledge.select(root)
    knowledge.query = "Glide"
    knowledge.search()
    wait("local MD TXT PDF") { !knowledge.searching }
    precondition(knowledge.excerpts.count == 3,knowledge.note + " " + knowledge.excerpts.map(\.source).description)
    precondition(knowledge.excerpts.contains { $0.source.contains("第 1 页") })
    let excerpt = knowledge.excerpts.first { $0.source.contains("会议.md") }!
    knowledge.toggle(excerpt.id)
    knowledge.question = "讨论什么？"
    knowledge.preview(in:model)
    precondition(model.prompt.contains("子目录/会议.md · 第 2 行") && model.prompt.contains("本地检索") && !model.prompt.contains(root.path))
    precondition(model.section == .writing && !model.working && AIExpansionProtocol.history().count == before)
    try Data("替换".utf8).write(to:md, options:.atomic)
    knowledge.preview(in:model)
    precondition(knowledge.note.contains("变化"))
    knowledge.search(); knowledge.select(nil)
    precondition(knowledge.excerpts.isEmpty && !knowledge.searching && knowledge.question.isEmpty)
    model.delete(remote.id)
    model.prepareWriting("new content",action:.code)
    model.send()
    precondition(model.writingProfile == nil && !model.working)
    print("PASS: AI action routes, local preference, safe prompt reuse and redaction, health queue, daily + month-to-date warnings, comparison billing/cancel, cited local MD TXT PDF")
}
