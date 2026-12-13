import Foundation

/// Keep the integer millisecond value all the way to presentation. In particular,
/// -1 ms is one millisecond before the epoch, not a positive fractional second.
struct LocalTextTime {
    enum Unit: String, CaseIterable {
        case auto = "自动", seconds = "秒", milliseconds = "毫秒", local = "本地日期", utc = "UTC 日期"
    }
    let milliseconds: Int64
    let interpreted: Unit
    let local: String
    let utc: String
    let localAvailable: Bool
    var seconds: String {
        let ticks = abs(milliseconds)
        return (milliseconds < 0 ? "-" : "") + String(ticks / 1000)
            + (ticks % 1000 == 0 ? "" : String(format: ".%03d", Int(ticks % 1000)))
    }

    init(_ input: String, unit: Unit = .auto, zone: TimeZone = .current) throws {
        guard input.utf8.count <= 120 else { throw Self.invalid }
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = raw.drop(while: { $0 == "-" || $0 == "+" })
        let numeric = !digits.isEmpty && digits.allSatisfy { $0.isNumber || $0 == "." }
        let detected: Unit
        if unit != .auto { detected = unit }
        else if numeric {
            // Present the guess and allow an explicit override for small/legacy timestamps.
            detected = !digits.contains(".") && digits.count >= 12 ? .milliseconds : .seconds
        } else { detected = raw.hasSuffix("Z") ? .utc : .local }
        let value: Int64
        switch detected {
        case .seconds:
            let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count), let seconds = Int64(parts[0]),
                  (-62135596800...253402300799).contains(seconds) else { throw Self.invalid }
            var fraction: Int64 = 0
            if parts.count == 2 {
                guard (1...3).contains(parts[1].count), parts[1].allSatisfy(\.isNumber),
                      let number = Int64(parts[1]) else { throw Self.invalid }
                fraction = number * [100,10,1][parts[1].count-1]
            }
            value = seconds * 1000 + (raw.hasPrefix("-") ? -fraction : fraction)
        case .milliseconds:
            guard let number = Int64(raw) else { throw Self.invalid }
            value = number
        case .local, .utc:
            value = try Self.readDate(raw, fallback:detected == .utc ? Self.gmt : zone)
        case .auto: throw Self.invalid
        }
        guard (-62135596800000...253402300799999).contains(value) else { throw Self.invalid }
        milliseconds = value
        interpreted = detected
        let remainder = (value % 1000 + 1000) % 1000
        let date = Date(timeIntervalSince1970:Double((value - remainder) / 1000))
        utc = Self.format(date, fraction:Int(remainder), zone:Self.gmt, utc:true)
        let localMilliseconds = value + Int64(zone.secondsFromGMT(for:date)) * 1000
        localAvailable = (-62135596800000...253402300799999).contains(localMilliseconds)
        local = localAvailable ? Self.format(date, fraction:Int(remainder), zone:zone, utc:false) : "本地时间超出年份范围"
    }

    private static let gmt = TimeZone(secondsFromGMT:0)!
    private static var invalid: DocumentToolError {
        .message("请输入秒、整数毫秒或有效日期。小数秒最多 3 位，年份 0001 至 9999。")
    }
    private static func dateFormat(zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.calendar = Calendar(identifier:.gregorian)
        formatter.gregorianStartDate = Date.distantPast.addingTimeInterval(-86400 * 365)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.isLenient = false
        formatter.timeZone = zone
        return formatter
    }
    private static func readDate(_ raw: String, fallback: TimeZone) throws -> Int64 {
        let parser = try NSRegularExpression(pattern:#"^([0-9]{4})-([0-9]{2})-([0-9]{2})(?:[ T]([0-9]{2}):([0-9]{2})(?::([0-9]{2})(?:\.([0-9]{1,3}))?)?)?(?: ?(Z|[+-][0-9]{2}:?[0-9]{2}(?::[0-9]{2})?))?$"#)
        guard let match = parser.firstMatch(in:raw,range:NSRange(raw.startIndex...,in:raw)) else { throw invalid }
        func field(_ i: Int) -> String {
            guard let range = Range(match.range(at:i), in:raw) else { return "" }
            return String(raw[range])
        }
        let suffix = field(8)
        var zone = fallback
        if suffix == "Z" { zone = gmt }
        else if !suffix.isEmpty {
            let digits = suffix.dropFirst().filter { $0 != ":" }
            let seconds = digits.count == 6 ? Int(digits.suffix(2)) ?? 60 : 0
            guard let hours = Int(digits.prefix(2)), let minutes = Int(digits.dropFirst(2).prefix(2)), minutes < 60, seconds < 60,
                  let offset = TimeZone(secondsFromGMT:(hours * 3600 + minutes * 60 + seconds) * (suffix.hasPrefix("-") ? -1 : 1)) else { throw invalid }
            zone = offset
        }
        let day = [field(1),field(2),field(3)].joined(separator:"-")
        let time = (4...6).map { field($0).isEmpty ? "00" : field($0) }.joined(separator:":")
        let civil = day + " " + time
        let formatter = dateFormat(zone:zone)
        guard field(1) != "0000", let date = formatter.date(from:civil), formatter.string(from:date) == civil else { throw invalid }
        if suffix.isEmpty, let transition = zone.nextDaylightSavingTimeTransition(after:date.addingTimeInterval(-86400)),
           abs(transition.timeIntervalSince(date)) <= 86400 {
            let shift = zone.secondsFromGMT(for:transition.addingTimeInterval(-1)) - zone.secondsFromGMT(for:transition)
            if shift > 0 && date >= transition.addingTimeInterval(-Double(shift)) && date < transition.addingTimeInterval(Double(shift)) {
                throw DocumentToolError.message("本地时间重复，请在日期末尾加上时区偏移，如 -07:00。")
            }
        }
        let fraction = Int64((field(7) + "000").prefix(3)) ?? 0
        return Int64(date.timeIntervalSince1970.rounded()) * 1000 + fraction
    }
    private static func format(_ date: Date, fraction: Int, zone: TimeZone, utc: Bool) -> String {
        let civil = dateFormat(zone:zone).string(from:date) + String(format:".%03d",fraction)
        if utc { return civil.replacingOccurrences(of:" ",with:"T") + "Z" }
        let offset = zone.secondsFromGMT(for:date)
        return civil + (offset < 0 ? " -" : " +") + String(format:"%02d:%02d",abs(offset)/3600,abs(offset)%3600/60)
            + (offset % 60 != 0 ? String(format:":%02d",abs(offset)%60) : "")
    }
}
