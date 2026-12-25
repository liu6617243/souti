import Foundation

private struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
    init(_ s: String) { self.stringValue = s }
}

struct Question: Codable, Hashable, Identifiable {
    var q: String
    var nq: String
    var options: [String]
    var answer: String
    var answerText: String
    var type: String

    var id: String { q + "|" + answer + "|" + options.joined(separator: "|") }

    enum CodingKeys: String, CodingKey {
        case q, nq, options, answer, type
        case answerText = "answer_text"
    }

    init(q: String, nq: String = "", options: [String] = [], answer: String = "", answerText: String = "", type: String = "single") {
        self.q = q
        self.nq = nq
        self.options = options
        self.answer = answer
        self.answerText = answerText
        self.type = type
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        q = Question.firstString(c, ["q", "stem", "question", "题目", "题干", "问题"]) ?? ""
        nq = Question.firstString(c, ["nq"]) ?? ""
        options = Question.firstOptions(c) ?? []
        answer = Question.firstString(c, ["answer", "ans", "答案"]) ?? ""
        answerText = Question.firstString(c, ["answer_text", "answerText"]) ?? ""
        type = Question.firstString(c, ["type", "kind", "题型"]) ?? ""
    }

    private static func firstString(_ c: KeyedDecodingContainer<AnyKey>, _ keys: [String]) -> String? {
        for k in keys {
            if let v = try? c.decodeIfPresent(String.self, forKey: AnyKey(k)) {
                return v
            }
        }
        return nil
    }

    private static func firstOptions(_ c: KeyedDecodingContainer<AnyKey>) -> [String]? {
        for k in ["options", "choices", "选项"] {
            if let arr = try? c.decodeIfPresent([String].self, forKey: AnyKey(k)) {
                return arr
            }
            if let s = try? c.decodeIfPresent(String.self, forKey: AnyKey(k)) {
                let parts = Matcher.splitOptionLine(s)
                if !parts.isEmpty { return parts.map { $0.1 } }
            }
        }
        return nil
    }
}

enum AppSettings {
    private static let d = UserDefaults.standard
    static var threshold: Double {
        get { (d.object(forKey: "threshold") as? Double) ?? 0.5 }
        set { d.set(newValue, forKey: "threshold") }
    }
    /// 是否在「OCR 搜题」执行后显示结果面板；关闭时仅保留顶部通知横幅。
    static var showResultPanel: Bool {
        get {
            if d.object(forKey: "showResultPanel") == nil { return false }
            return d.bool(forKey: "showResultPanel")
        }
        set { d.set(newValue, forKey: "showResultPanel") }
    }
}

enum QuestionNormalizer {
    private static let judgeTrue: Set<String> = ["正确", "对", "√", "✓", "T", "TRUE", "是", "Y", "YES"]
    private static let judgeFalse: Set<String> = ["错误", "错", "×", "✗", "X", "F", "FALSE", "否", "N", "NO"]
    private static let positiveJudge: Set<String> = ["正确", "对", "√", "✓", "是", "T", "TRUE"]
    private static let negativeJudge: Set<String> = ["错误", "错", "×", "✗", "否", "F", "FALSE"]
    private static let seps: Set<Character> = ["、", ",", "，", ".", "。", ";", "；", "/", "|", " ", "\t", "\n"]

    static func extractLetters(_ s: String) -> String {
        var out = ""
        for ch in s.uppercased() {
            if ch >= "A" && ch <= "H" { out.append(ch) }
            else if seps.contains(ch) { continue }
            else { return "" }
        }
        return out
    }

    static func normalizeAnswer(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "" }
        for p in ["正确答案", "参考答案", "答案", "选项"] where t.hasPrefix(p) {
            t = String(t.dropFirst(p.count))
            break
        }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "：:、.。 ").union(.whitespacesAndNewlines))
        let up = t.uppercased()
        if judgeTrue.contains(up) { return "正确" }
        if judgeFalse.contains(up) { return "错误" }
        let ls = extractLetters(up)
        if !ls.isEmpty { return ls }
        return t
    }

    static func judgeText(_ a: String) -> String {
        let s = a.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if judgeTrue.contains(s) { return "正确" }
        if judgeFalse.contains(s) { return "错误" }
        return a
    }

    static func judgeEquivalent(_ a: String, _ b: String) -> Bool {
        let x = a.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let y = b.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if x == y { return true }
        if positiveJudge.contains(x) && positiveJudge.contains(y) { return true }
        if negativeJudge.contains(x) && negativeJudge.contains(y) { return true }
        return false
    }

    static func normalizeType(_ raw: String, answer: String, options: [String]) -> String {
        let t = raw.lowercased()
        if t.contains("judge") || t.contains("判断") { return "judge" }
        if t.contains("multi") || t.contains("多选") || t.contains("多项") || t.contains("不定项") { return "multiple" }
        if t.contains("single") || t.contains("单选") || t.contains("单项") { return "single" }
        if answer == "正确" || answer == "错误" { return "judge" }
        if extractLetters(answer).count > 1 { return "multiple" }
        if options.isEmpty && extractLetters(answer).isEmpty { return "judge" }
        return "single"
    }

    static func typeKind(_ q: Question) -> String {
        let t = q.type.lowercased()
        if t.contains("judge") || t.contains("判断") { return "judge" }
        if t.contains("multi") || t.contains("多") { return "multiple" }
        if t.contains("single") || t.contains("单") { return "single" }
        if q.answer == "正确" || q.answer == "错误" { return "judge" }
        if extractLetters(q.answer).count > 1 { return "multiple" }
        return "single"
    }

    static func fillAnswerText(_ q: Question) -> Question {
        var out = q
        out.nq = TextNormalizer.normalize(out.q)
        if out.answer == "正确" || out.answer == "错误" {
            out.answerText = out.answer
            return out
        }
        let ls = extractLetters(out.answer)
        if !ls.isEmpty {
            out.answerText = ls.compactMap { ch -> String? in
                let i = Int(ch.asciiValue ?? 65) - 65
                return (i >= 0 && i < out.options.count) ? out.options[i] : nil
            }.joined(separator: " / ")
        } else {
            out.answerText = out.answer
        }
        if out.answerText.isEmpty { out.answerText = out.answer }
        return out
    }

    static func normalizeQuestion(_ q: Question) -> Question {
        var out = q
        out.q = q.q.trimmingCharacters(in: .whitespacesAndNewlines)
        out.nq = TextNormalizer.normalize(out.q)
        out.options = q.options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        out.answer = normalizeAnswer(q.answer)
        out.type = normalizeType(q.type, answer: out.answer, options: out.options)
        return fillAnswerText(out)
    }
}
