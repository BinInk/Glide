import Foundation

/// A deliberately small grammar. Text from the search field is never executed.
struct QuickCalculation: Equatable {
    let value: String
    let unit: String
    let rounded: Bool
    var title: String { (rounded ? "≈ " : "") + value + (unit.isEmpty ? "" : " " + unit) }

    private typealias Unit = (family: String, factor: Decimal, symbol: String)
    private static let units: [String:Unit] = {
        var result = [String:Unit]()
        func add(_ group: String, _ factor: String, _ name: String, _ aliases: String...) {
            let item = (group,Decimal(string:factor,locale:Locale(identifier:"en_US_POSIX"))!,name)
            for label in [name] + aliases { result[label.lowercased()] = item }
        }
        add("length","1","m","米"); add("length","1000","km","公里","千米")
        add("length","0.01","cm","厘米"); add("length","0.001","mm","毫米")
        add("length","0.0254","in","英寸","inch","inches"); add("length","0.3048","ft","英尺","foot","feet")
        add("length","1609.344","mi","英里","mile","miles")
        add("mass","1","kg","公斤","千克"); add("mass","0.001","g","克")
        add("mass","0.5","斤"); add("mass","0.45359237","lb","磅","lbs")
        add("time","1","s","秒"); add("time","0.001","ms","毫秒"); add("time","60","min","分","分钟")
        add("time","3600","h","小时","时"); add("time","86400","d","天")
        add("bytes","1","B","字节"); add("bytes","1000","kB"); add("bytes","1000000","MB")
        add("bytes","1000000000","GB"); add("bytes","1000000000000","TB")
        add("bytes","1024","KiB"); add("bytes","1048576","MiB")
        add("bytes","1073741824","GiB"); add("bytes","1099511627776","TiB")
        add("temp","1","°C","c","摄氏度","℃"); add("temp","1","°F","f","华氏度","℉")
        return result
    }()

    static func parse(_ input: String) -> Self? {
        guard input.utf8.count <= 200 else { return nil }
        var raw = input.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard let first = raw.first, "0123456789(.=-+（−".contains(first) else { return nil }
        var explicit = false
        if raw.hasPrefix("=") { raw.removeFirst(); explicit = true }
        let normalized = raw.replacingOccurrences(of:"×",with:"*").replacingOccurrences(of:"÷",with:"/")
            .replacingOccurrences(of:"−",with:"-").replacingOccurrences(of:"（",with:"(").replacingOccurrences(of:"）",with:")")
        let separators = ["->","转","换算成","→","to"]
        for separator in separators where normalized.contains(separator) {
            let parts = normalized.components(separatedBy:separator)
            guard parts.count == 2 else { return nil }
            let lhs = parts[0].trimmingCharacters(in:.whitespaces)
            let number = lhs.prefix { "0123456789+.-".contains($0) }
            let source = lhs.dropFirst(number.count).trimmingCharacters(in:.whitespaces)
            let dest = parts[1].trimmingCharacters(in:.whitespaces)
            guard !number.isEmpty, let a = units[source], let b = units[dest], a.family == b.family else { return nil }
            var parser = Expression(String(number))
            guard let n = try? parser.literalValue() else { return nil }
            let value: Decimal
            if a.family == "temp" && a.symbol != b.symbol {
                value = a.symbol == "°C" ? n * 9 / 5 + 32 : (n - 32) * 5 / 9
            } else { value = n * a.factor / b.factor }
            return make(value,unit:b.symbol)
        }
        var parser = Expression(normalized)
        guard let answer = try? parser.sum(0), parser.finished, parser.operations > 0 || explicit else { return nil }
        return make(answer,unit:"",approximate:parser.inexact)
    }

    private static func make(_ answer:Decimal, unit:String, approximate:Bool = false) -> Self? {
        guard !answer.isNaN else { return nil }
        var answer = answer, short = Decimal()
        NSDecimalRound(&short,&answer,12,.plain)
        if short == 0 && answer != 0 { short = answer }
        return Self(value:NSDecimalNumber(decimal:short).stringValue,unit:unit,rounded:approximate || short != answer)
    }

    private struct Expression {
        enum Invalid: Error { case value }
        let chars:[Character]
        var i = 0
        var operations = 0
        var inexact = false
        init(_ text:String) { chars = Array(text) }
        mutating func space() { while i < chars.count && chars[i].isWhitespace { i += 1 } }
        var finished: Bool { mutating get { space(); return i == chars.count } }
        mutating func eat(_ c:Character) -> Bool {
            space()
            guard i < chars.count && chars[i] == c else { return false }
            i += 1; return true
        }
        mutating func number() throws -> Decimal {
            space()
            let start = i
            var digits = 0, dot = false
            while i < chars.count {
                if chars[i] == "." && !dot { dot = true }
                else if "0123456789".contains(chars[i]) { digits += 1 }
                else { break }
                i += 1
            }
            guard (1...38).contains(digits),
                  let amount = Decimal(string:String(chars[start..<i]),locale:Locale(identifier:"en_US_POSIX")) else { throw Invalid.value }
            return amount
        }
        mutating func literalValue() throws -> Decimal {
            let negative = eat("-")
            if !negative { _ = eat("+") }
            let value = try number()
            guard finished else { throw Invalid.value }
            return negative ? -value : value
        }
        mutating func factor(_ depth:Int) throws -> Decimal {
            guard depth < 16 else { throw Invalid.value }
            let negative = eat("-")
            if !negative { _ = eat("+") }
            var n: Decimal
            if eat("(") {
                n = try sum(depth+1)
                guard eat(")") else { throw Invalid.value }
            } else { n = try number() }
            if eat("%") { n = try calculate(n,100,"/") }
            return negative ? -n : n
        }
        mutating func calculate(_ a:Decimal,_ b:Decimal,_ op:Character) throws -> Decimal {
            var x = a, y = b, z = Decimal()
            let status: Decimal.CalculationError
            switch op {
            case "*": status = NSDecimalMultiply(&z,&x,&y,.plain)
            case "/":
                guard b != 0 else { throw Invalid.value }
                status = NSDecimalDivide(&z,&x,&y,.plain)
            case "+": status = NSDecimalAdd(&z,&x,&y,.plain)
            default: status = NSDecimalSubtract(&z,&x,&y,.plain)
            }
            if status == .lossOfPrecision { inexact = true }
            else if status != .noError { throw Invalid.value }
            operations += 1
            return z
        }
        mutating func product(_ depth:Int) throws -> Decimal {
            var n = try factor(depth)
            while eat("*") || eat("/") {
                let op = chars[i-1], b = try factor(depth)
                n = try calculate(n,b,op)
            }
            return n
        }
        mutating func sum(_ depth:Int) throws -> Decimal {
            var n = try product(depth)
            while eat("+") || eat("-") {
                let op = chars[i-1], b = try product(depth)
                n = try calculate(n,b,op)
            }
            return n
        }
    }
}
