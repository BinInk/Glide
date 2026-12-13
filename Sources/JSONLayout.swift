import Foundation

/// Formats the original JSON tokens. Parsing numbers through NSNumber would round
/// large identifiers, and a dictionary would discard repeated member names.
struct JSONLayout {
    private let bytes: [UInt8]
    private var cursor = 0
    private var output: [UInt8] = []

    init(_ text: String) { bytes = Array(text.utf8) }

    mutating func formatted() throws -> String {
        try value(depth: 0)
        skipSpaces()
        guard cursor == bytes.count else { throw failure("值后面还有多余内容") }
        return String(decoding: output, as: UTF8.self)
    }

    private var next: UInt8? { cursor < bytes.count ? bytes[cursor] : nil }
    private func failure(_ reason: String) -> NSError {
        let prefix = String(decoding: bytes[..<cursor], as: UTF8.self)
        let lines = prefix.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        let location = "第 \(lines.count) 行、第 \((lines.last?.count ?? 0) + 1) 列"
        return NSError(domain: "MacKit.JSON", code: 1,
                       userInfo: [NSLocalizedDescriptionKey: "\(location)：\(reason)。"])
    }
    private mutating func skipSpaces() {
        while let byte = next, byte == 32 || byte == 10 || byte == 13 || byte == 9 { cursor += 1 }
    }
    private mutating func newline(_ depth: Int) {
        output.append(10)
        output.append(contentsOf: repeatElement(32, count: depth * 2))
    }
    private mutating func value(depth: Int) throws {
        skipSpaces()
        guard let byte = next else { throw failure("需要一个 JSON 值") }
        switch byte {
        case UInt8(ascii: "{"), UInt8(ascii: "["): try container(depth: depth, object: byte == UInt8(ascii: "{"))
        case UInt8(ascii: "\""): try string()
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): try number()
        case UInt8(ascii: "t"): try literal("true")
        case UInt8(ascii: "f"): try literal("false")
        case UInt8(ascii: "n"): try literal("null")
        default: throw failure("需要字符串、数字、布尔值、null、数组或对象")
        }
    }
    private mutating func container(depth: Int, object: Bool) throws {
        guard depth < 512 else { throw failure("嵌套层数超过 512") }
        let closing: UInt8 = object ? UInt8(ascii: "}") : UInt8(ascii: "]")
        output.append(bytes[cursor])
        cursor += 1
        skipSpaces()
        if next == closing { cursor += 1; output.append(closing); return }
        while true {
            newline(depth + 1)
            if object {
                guard next == UInt8(ascii: "\"") else { throw failure("对象的键需要双引号") }
                try string()
                skipSpaces()
                guard next == UInt8(ascii: ":") else { throw failure("键后缺少冒号") }
                cursor += 1
                output.append(contentsOf: ": ".utf8)
            }
            try value(depth: depth + 1)
            skipSpaces()
            if next == closing { break }
            guard next == UInt8(ascii: ",") else { throw failure("缺少逗号或结束括号") }
            cursor += 1
            output.append(UInt8(ascii: ","))
            skipSpaces()
        }
        newline(depth)
        output.append(closing)
        cursor += 1
    }
    private mutating func literal(_ word: String) throws {
        guard bytes[cursor...].starts(with: word.utf8) else { throw failure("无效的 JSON 值") }
        output.append(contentsOf: word.utf8)
        cursor += word.utf8.count
    }
    private mutating func string() throws {
        let start = cursor
        cursor += 1
        while let byte = next {
            cursor += 1
            if byte == UInt8(ascii: "\"") { output.append(contentsOf: bytes[start..<cursor]); return }
            guard byte >= 32 else { throw failure("字符串里出现了未转义的控制字符") }
            if byte == UInt8(ascii: "\\") {
                guard let escape = next else { throw failure("转义序列不完整") }
                cursor += 1
                if escape == UInt8(ascii: "u") {
                    for _ in 0..<4 {
                        guard let hex = next, (48...57).contains(hex) || (65...70).contains(hex) || (97...102).contains(hex)
                        else { throw failure("Unicode 转义需要四位十六进制数字") }
                        cursor += 1
                    }
                } else if !"\"\\/bfnrt".utf8.contains(escape) {
                    throw failure("无效的转义字符")
                }
            }
        }
        throw failure("字符串缺少结束引号")
    }
    private mutating func digits() throws {
        let start = cursor
        while let byte = next, (48...57).contains(byte) { cursor += 1 }
        guard cursor > start else { throw failure("此处需要数字") }
    }
    private mutating func number() throws {
        let start = cursor
        if next == UInt8(ascii: "-") { cursor += 1 }
        if next == UInt8(ascii: "0") { cursor += 1 } else { try digits() }
        if next == UInt8(ascii: ".") { cursor += 1; try digits() }
        if next == UInt8(ascii: "e") || next == UInt8(ascii: "E") {
            cursor += 1
            if next == UInt8(ascii: "+") || next == UInt8(ascii: "-") { cursor += 1 }
            try digits()
        }
        output.append(contentsOf: bytes[start..<cursor])
    }
}
