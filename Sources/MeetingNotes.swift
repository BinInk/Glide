import Foundation

/// Extractive, offline highlights: keep important original sentences intact.
struct MeetingNotes: Equatable {
    let summary: [String]
    let todos: [String]
    static func clock(_ raw: Double) -> String {
        let s = raw.isFinite ? Int(min(86_400_000,max(0,raw))) : 0
        return String(format:"%02d:%02d:%02d",s/3600,s/60%60,s%60)
    }

    private static let stamps = try! NSRegularExpression(pattern:#"^\s*\[\d{1,4}:\d\d:\d\d\]\s*"#)
    private static let endings = try! NSRegularExpression(pattern:#"(?<=[。！？!?；;])|(?<=\.)\s+"#)
    private static let tasks = try! NSRegularExpression(pattern:#"待办|下一步|跟进|请.{0,20}(确认|安排|整理|完成|准备|提交|发|记录|检查|更新)|负责|需要|截至|截止|之前|前(完成|交付)|\b(todo|action items?|please|need to|will|due (on|by)|follow up)\b"#,options:.caseInsensitive)
    private static let decisions = try! NSRegularExpression(pattern:#"决定|确定|结论|同意|目标|风险|通过|重点|达成|确认|计划|\b(decided|agreed|decision|goal|risk|approved|conclusion|plan)\b"#,options:.caseInsensitive)

    init(_ text:String) {
        var important = [String](), other = [String](), actions = [String]()
        var seen = Set<String>()
        for line in text.components(separatedBy:.newlines) {
            let plain = Self.stamps.stringByReplacingMatches(in:line,range:NSRange(line.startIndex...,in:line),withTemplate:"")
            let parts = Self.endings.stringByReplacingMatches(in:plain,range:NSRange(plain.startIndex...,in:plain),withTemplate:"\n")
            for item in parts.components(separatedBy:.newlines) {
                let s = item.trimmingCharacters(in:.whitespaces)
                guard !s.isEmpty && seen.insert(s).inserted else { continue }
                let range = NSRange(s.startIndex...,in:s)
                let actionable = Self.tasks.firstMatch(in:s,range:range) != nil
                if actionable { actions.append(s); continue }
                if Self.decisions.firstMatch(in:s,range:range) != nil { important.append(s) }
                else if s.count > 3 { other.append(s) }
            }
        }
        summary = Array((important + other).prefix(5))
        todos = actions
    }
    func markdown(completed:Set<String>) -> String {
        var sections = [String]()
        if !summary.isEmpty { sections.append("## 重点原文\n\n" + summary.map { "- " + $0 }.joined(separator:"\n")) }
        if !todos.isEmpty { sections.append("## 待办候选\n\n" + todos.map { (completed.contains($0) ? "- [x] " : "- [ ] ") + $0 }.joined(separator:"\n")) }
        return sections.joined(separator:"\n\n")
    }
    func document(transcript:String,completed:Set<String> = []) -> String {
        ["# 会议记录",markdown(completed:completed),"## 逐字稿",transcript].filter { !$0.isEmpty }.joined(separator:"\n\n") + "\n"
    }

    static func save(_ text:String,at file:URL) throws {
        // New names only. This also protects a recording from accidental overwrite.
        try Data(text.utf8).write(to:file,options:.withoutOverwriting)
    }
}
