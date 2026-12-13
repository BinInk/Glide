import Foundation

func checkLocalTextTools() throws {
    let zone = TimeZone(secondsFromGMT:28_800)!
    let value = try LocalTextTime("1767225600123",zone:zone)
    precondition(value.local == "2026-01-01 08:00:00.123 +08:00")
    precondition(value.utc == "2026-01-01T00:00:00.123Z" && value.seconds == "1767225600.123")
    for input in [value.utc,value.local,value.seconds] {
        let parsed = try LocalTextTime(input,zone:zone)
        precondition(parsed.milliseconds == value.milliseconds)
    }
    let epoch = try LocalTextTime("1970-01-01 08:00",zone:zone)
    let first = try LocalTextTime("0001-01-01T00:00:00Z",zone:zone)
    let last = try LocalTextTime("253402300799999",zone:zone)
    precondition(!last.localAvailable && last.utc == "9999-12-31T23:59:59.999Z")
    let before = try LocalTextTime("-1",unit:.milliseconds,zone:zone)
    let negative = try LocalTextTime(before.seconds,zone:zone)
    let short = try LocalTextTime("1000",unit:.milliseconds,zone:zone)
    precondition(epoch.milliseconds == 0 && first.milliseconds == -62135596800000)
    precondition(before.utc == "1969-12-31T23:59:59.999Z" && negative.milliseconds == -1)
    precondition(short.utc == "1970-01-01T00:00:01.000Z")
    let ny = TimeZone(identifier:"America/New_York")!
    for invalid in ["2026-02-29","2026-03-08 02:15:00","2026-11-01 01:10:00","0.0001",
                    "9223372036854775807", "1e5", "2026-01-01 00:00:00 +05:99"] {
        do { _ = try LocalTextTime(invalid,zone:ny); preconditionFailure("Invalid time accepted") }
        catch { }
    }
    let a = try LocalTextTime("2026-11-01 01:10:00 -04:00",zone:ny)
    let b = try LocalTextTime("2026-11-01 01:10:00 -05:00",zone:ny)
    precondition(b.milliseconds - a.milliseconds == 3_600_000)
    let input = #"{"id":123456789012345678901234567890,"id":-0.12e+15,"v":"a b\" cd \\  / 里"}"#
    let pretty = try TextOperation.json.apply(to:input)
    let compact = try TextOperation.compactJSON.apply(to:pretty)
    precondition(input == compact)
    let model = TextToolsModel()
    for mode in [TextOperation.encode64,.encodeURL,.compactJSON] {
        let text = mode == .compactJSON ? pretty : "🖋 工作坊 · e\u{301} / +?=\r\n"
        model.open(mode); model.source = text; model.process()
        precondition(model.result != nil && model.result != text)
        model.reverse()
        precondition(model.result?.utf8.elementsEqual(text.utf8) == true)
    }
    model.uuidCount = 10
    model.open(.uuid)
    let ids = model.result!.split(separator:"\n")
    precondition(Set(ids).count == 10 && ids.allSatisfy { UUID(uuidString:String($0)) != nil })
    model.open(.timestamp)
    model.timestamp = "1767225600123"
    precondition(model.timeValue?.utc == value.utc)
    model.source = "来自图片的文本"
    precondition(model.mode == .unique && model.result == nil)
    model.open(.encode64)
    model.source = String(repeating:"图文资料",count:30_000)
    model.process()
    precondition(model.working)
    model.source = "重新输入"
    model.open(.sha)
    model.process()
    let hash = try TextOperation.sha.apply(to:"重新输入")
    precondition(!model.working && model.result == hash)
    let long = String(repeating:"中文", count:30_000)
    model.open(.encode64); model.source = long; model.process()
    let deadline = Date().addingTimeInterval(5)
    while model.working && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
    precondition(!model.working && model.truncated && model.preview.utf8.count <= 32_768)
    precondition(model.result == Data(long.utf8).base64EncodedString())
    print("PASS: timestamp precision, timezone and DST, lossless JSON minify, URL/Base64 reverse, UUID batch and background text processing")
}
