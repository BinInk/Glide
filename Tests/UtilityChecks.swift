import AppKit
func checkUtilityFlows(_ model: Workbench) throws {
    let payload = "中文，周五 9:30\nhttps://example.invalid/?a=一&b=二"
    let png = try DeskUtilities.png(for: payload)
    let decoded = try DeskUtilities.decode(png)
    precondition(decoded == [payload])
    for (forward, reverse) in [(TextOperation.encode64,TextOperation.decode64),(.encodeURL,.decodeURL)] {
        let encoded = try forward.apply(to:payload)
        let restored = try reverse.apply(to:encoded)
        precondition(restored == payload)
    }
    let yaml = try TextOperation.fromYaml.apply(to:"编号: 123456789012345678901234567890\n标签: [研发, 设计]\n完成: true")
    precondition(yaml.contains("123456789012345678901234567890") && yaml.contains("设计"))
    let document = try TextOperation.toYaml.apply(to:yaml)
    let roundtrip = try TextOperation.fromYaml.apply(to:document)
    precondition(roundtrip == yaml)
    do { _ = try TextOperation.fromYaml.apply(to:"a: &secret 1\nb: *secret"); preconditionFailure("Accepted unsupported anchor") } catch {}
    let hash = try TextOperation.sha.apply(to:"abc")
    let epoch = try TextOperation.millis.apply(to:"1000")
    precondition(hash == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" && epoch == "1970-01-01T00:00:01.000Z")
    let visible = [CGRect(x:0,y:24,width:1201,height:700),CGRect(x:-900,y:-120,width:900,height:1400)]
    let arranged = try WindowPlacement.right.frame(initial:CGRect(x:30,y:30,width:200,height:300),screens:visible)
    let moved = try WindowPlacement.next.frame(initial:arranged,screens:visible)
    precondition(arranged.maxX == 1201 && visible[1].contains(moved))
    let config = Data(#"{"env":{"ANTHROPIC_MODEL":"demo","ANTHROPIC_BASE_URL":"http://localhost:99","ANTHROPIC_API_KEY":"fixture-secret"},"unknown":"keep"}"#.utf8)
    let imported = try AIConfigImport.profile(data:config,filename:"settings.json")
    precondition(imported.wire == .messages && !imported.hasKey && imported.base == "http://localhost:99/v1")
    let sample = "model = \"demo #1\" # keep\nmodel_provider = \"test\"\n[model_providers.test]\nbase_url = \"http://localhost:99/v1\"\nwire_api = \"responses\""
    let responses = try AIConfigImport.profile(data: Data(sample.utf8),filename:"config.toml")
    precondition(responses.model == "demo #1" && responses.wire == .responses)
    let receipt = AIRequestReceipt(model:"demo",elapsed:1.2,data:Data(#"{"usage":{"prompt_tokens":5,"completion_tokens":9}}"#.utf8),success:true)
    precondition(receipt.input == 5 && receipt.output == 9)
    let missing = AIRequestReceipt(model:"demo",elapsed:1,data:nil,success:false)
    precondition(missing.input == nil && missing.output == nil)
    model.toggleCommand(.imageOCR)
    model.recordCommand(.compress)
    model.commandQuery = ""
    precondition(model.searchResults.prefix(2).elementsEqual([.imageOCR,.compress]))
    let data = try JSONEncoder().encode(PortableSettings(model))
    let restored = try JSONDecoder().decode(PortableSettings.self,from:data)
    let activeKeys = try restored.plannedEnabled()
    precondition(activeKeys == model.shortcuts.enabled)
    let keys = try restored.plannedKeys(current:model.shortcuts.keys)
    precondition(keys == model.shortcuts.keys && restored.pinned == [ToolCommand.imageOCR.rawValue])
    var profile = AIChannel()
    profile.name = "fixture"
    model.channels.usage.inputRate = "1"
    model.channels.usage.outputRate = "2"
    model.channels.usage.savePricing(profile)
    model.channels.usage.record(receipt,option:profile.id)
    precondition(model.channels.usage.lastEstimate == 0.000023)
    model.channels.usage.record(missing,option:profile.id)
    precondition(model.channels.usage.lastEstimate == nil)
    let image = AnnotationPractice.image()!
    let flow = model.workflow
    flow.prepare(image,as:.compress)
    flow.kilobytes = "12"
    flow.process()
    let deadline = Date().addingTimeInterval(15)
    while flow.working && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.02)) }
    precondition(flow.sample?.data.count ?? Int.max <= 12000 && flow.sample != nil)
    flow.complete(in:model)
    precondition(model.board.data(forType:.init("public.jpeg")) == flow.sample?.data && !flow.presented)
    flow.prepare(image,as:.ai); flow.process()
    let ocrDeadline = Date().addingTimeInterval(15)
    while flow.working && Date() < ocrDeadline { RunLoop.main.run(until:Date().addingTimeInterval(0.03)) }
    precondition(!flow.text.isEmpty)
    flow.complete(in:model)
    precondition(model.page == .channels && model.channels.prompt.contains("example") && !model.channels.working)
    let fields = try JSONSerialization.jsonObject(with: data) as! [String:Any]
    precondition(Set(fields.keys) == ["version","shortcuts","enabledShortcuts","pinned","annotate","autoPaste"])
}
