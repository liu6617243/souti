import Foundation
import CoreGraphics

struct ParsedQuery {
    var stemRaw: String = ""
    var stemNorm: String = ""
    var stemBigrams: [String: Int] = [:]
    var stemTotal: Int = 0
    var options: [String] = []
    var optionLetters: [String] = []
    var optionNorms: [String] = []
    var optionBigrams: [[String: Int]] = []
    var optionTotals: [Int] = []
}

struct MatchResult {
    let question: Question
    let score: Double
    let stemScore: Double
    let optionScore: Double
    let margin: Double
    let answerLetters: String
    let answerLines: [String]
    let typeLabel: String
    let note: String
}

struct SearchOutcome {
    let results: [MatchResult]
    let bestScore: Double
    let secondScore: Double
}

enum Matcher {
    private static let startPatterns: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: "^\\s*[（(\\[]\\s*([A-Ha-h])\\s*[）)\\]]\\s*(.+)$"),
        try! NSRegularExpression(pattern: "^\\s*([A-Ha-h])\\s*[.、．:：,，]\\s*(.+)$"),
        try! NSRegularExpression(pattern: "^\\s*([A-Ha-h])\\s+(.+)$")
    ]
    private static let innerPattern = try! NSRegularExpression(pattern: "\\s+([A-Ha-h])\\s*[.、．:：,，]\\s*")
    private static let numberPrefix = try! NSRegularExpression(pattern: "^\\s*\\d{1,3}\\s*[.、．)）]\\s*")

    static func splitOptionLine(_ line: String) -> [(String, String)] {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        var firstLetter: String?
        var firstRest: String?
        for rx in startPatterns {
            if let m = rx.firstMatch(in: line, range: full), m.numberOfRanges >= 3 {
                firstLetter = ns.substring(with: m.range(at: 1)).uppercased()
                firstRest = ns.substring(with: m.range(at: 2))
                break
            }
        }
        guard let fl = firstLetter, let fr = firstRest else { return [] }
        var out: [(String, String)] = []
        let restNS = fr as NSString
        let restRange = NSRange(location: 0, length: restNS.length)
        let ms = innerPattern.matches(in: fr, range: restRange)
        var lastEnd = 0
        var lastLetter = fl
        for m in ms {
            let seg = restNS.substring(with: NSRange(location: lastEnd, length: m.range.location - lastEnd)).trimmingCharacters(in: .whitespaces)
            out.append((lastLetter, seg))
            lastLetter = restNS.substring(with: m.range(at: 1)).uppercased()
            lastEnd = m.range.location + m.range.length
        }
        let tail = restNS.substring(from: lastEnd).trimmingCharacters(in: .whitespaces)
        out.append((lastLetter, tail))
        return out.filter { !$0.1.isEmpty }
    }

    private static let noiseWords: Set<String> = [
        "5G", "4G", "LTE", "WI-FI", "WIFI",
        "返回", "取消", "提交", "交卷", "下一题", "上一题", "确认", "关闭", "完成",
        "答题卡", "单选题", "多选题", "判断题", "填空题", "简答题", "不定项选择题",
        "单选", "多选", "判断", "不定项",
        "收藏", "笔记", "已掌握", "未掌握", "易错题", "错题", "错题本", "看答案", "查看答案",
        "解析", "纠错", "报错", "分享", "设置", "全部", "已做", "未做", "背题", "练习",
        "展开", "收起", "正确选择", "你的选择", "正确答案", "参考答案", "我的答案",
        "答对", "答错", "已答", "未答", "提交答案", "现在", "刚刚"
    ]

    private static func isNoise(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        let up = t.uppercased()
        if t.range(of: "^\\d{1,2}[:：]\\d{2}([:：]\\d{2})?$", options: .regularExpression) != nil { return true }
        if t.range(of: "^\\d{1,3}%$", options: .regularExpression) != nil { return true }
        if t.range(of: "^\\d+\\s*/\\s*\\d+$", options: .regularExpression) != nil { return true }
        if t.range(of: "^第?\\s*\\d+\\s*题$", options: .regularExpression) != nil { return true }
        if t.range(of: "^\\d+(\\.\\d+)?\\s*分$", options: .regularExpression) != nil { return true }
        if t.range(of: "^\\d+(\\s+\\d+)+$", options: .regularExpression) != nil { return true }
        if t.range(of: "^\\d+\\.\\d+%?$", options: .regularExpression) != nil { return true }
        if t.range(of: "^\\d{1,2}$", options: .regularExpression) != nil { return true }
        if t.range(of: "^答案\\s*[:：]", options: .regularExpression) != nil { return true }
        // 会议/题库类 App 的界面文字：标题栏、题号进度、信号图标、页码数字、关闭按钮
        if t.range(of: "作答详情|答题详情|题目详情|试卷详情", options: .regularExpression) != nil { return true }
        if t.range(of: "^[<>＜＞《》‹›«»、|]+.*详情", options: .regularExpression) != nil { return true }
        if t.range(of: "^第?\\s*\\d+\\s*/\\s*\\d+\\s*题?$", options: .regularExpression) != nil { return true }
        if t.range(of: "^[•·\\-\\s]*[lI|]+\\s*\\d?\\s*[lI|]*\\s*[lI|]?\\s*(4G|5G|LTE)?$", options: .regularExpression) != nil { return true }
        if t.range(of: "^[•·\\-\\s]*[lI|]+\\s*[lI|]*\\s*(4G|5G|LTE)$", options: .regularExpression) != nil { return true }
        if t.range(of: "^\\d+\\s*\\S{1,4}\\s*[（(]\\s*\\d+\\s*[）)]$", options: .regularExpression) != nil { return true }
        if t.range(of: "^(展开|展开V|展升)", options: .regularExpression) != nil && t.count <= 6 { return true }
        if ["X", "x", "×", "✕", "✖", "×", "✗"].contains(t) { return true }
        if t.count <= 1 { return true }
        if t.range(of: "^(单选|多选|判断|填空|简答|不定项)题?\\s*[（(].*[）)]$", options: .regularExpression) != nil { return true }
        if t.range(of: "^[A-Ha-h]\\s*[.、．]\\s*[A-Ha-h]\\s*[.、．]", options: .regularExpression) != nil { return true }
        if t.contains("置信") { return true }
        if noiseWords.contains(up) { return true }
        if t.contains("倒计时") || t.contains("剩余时间") { return true }
        return false
    }

    private static func isNoiseLine(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        if isNoise(t) { return true }
        let tokens = t.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if tokens.count >= 2 && tokens.allSatisfy({ isNoise($0) || loneOptionLetter($0) != nil }) { return true }
        return false
    }

    /// 顶部通知横幅的文字：可能是「答案：B」「单选 · 置信 0.55」，也可能是横幅里那行选项「B. 50kg/m」
    private static func isBannerLine(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        if t.range(of: "^(答案|单选|多选|判断|填空)[\\s:：·]", options: .regularExpression) != nil { return true }
        if t.contains("置信") { return true }
        if t == "现在" || t == "刚刚" { return true }
        return false
    }

    private static func isResultLabel(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for k in ["正确选择", "你的选择", "正确答案", "参考答案", "我的答案", "答对", "答错"] where t.contains(k) {
            return true
        }
        return false
    }

    private static func isCJKChar(_ ch: Character) -> Bool {
        guard ch.unicodeScalars.count == 1, let sc = ch.unicodeScalars.first else { return false }
        return sc.value >= 0x4E00 && sc.value <= 0x9FA5
    }

    /// 括号填空符的位置：题干通常在填空符之前，选项不会出现在括号之前。
    private static func blankIndex(_ s: String) -> Int? {
        guard let r = s.range(of: "[（(【]\\s*[）)】]", options: .regularExpression) else { return nil }
        return s.distance(from: s.startIndex, to: r.lowerBound)
    }

    /// 新题干的判断：括号填空符之前的那段文字，是否在上一行（已并入的选项/上一段）里出现过。
    /// 出现过 = OCR 把题干的尾巴粘到了选项行末尾，本行是「上一行的续行」；
    /// 没出现过 = 本行是带括号的新题干，应归到题干而不是续到选项后面。
    private static func stemBlankContext(_ stemLines: [String]) -> String? {
        guard let last = stemLines.last, let bi = blankIndex(last) else { return nil }
        let prefix = String(last.prefix(bi))
        let norm = TextNormalizer.normalize(prefix)
        return norm.count >= 2 ? norm : nil
    }

    private static func mergedTailContext(_ options: [(String, String)]) -> String? {
        guard let last = options.last else { return nil }
        let norm = TextNormalizer.normalize(last.1)
        return norm.count >= 2 ? norm : nil
    }

    private static func looksLikeNewStem(_ rowText: String, stemLines: [String], options: [(String, String)]) -> Bool {
        guard let bi = blankIndex(rowText), bi > 0 else { return false }
        let prefixNorm = TextNormalizer.normalize(String(rowText.prefix(bi)))
        guard prefixNorm.count >= 2 else { return false }
        let contexts = [stemBlankContext(stemLines), mergedTailContext(options)].compactMap { $0 }
        for ctx in contexts where ctx.contains(prefixNorm) || prefixNorm.contains(ctx) {
            return false
        }
        return true
    }

    private static func isWatermarkPattern(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 3 && t.count <= 24 else { return false }
        let seps: [Character] = ["-", "—", "–", "·", "•", "_", "|"]
        guard let sepIdx = t.firstIndex(where: { seps.contains($0) }) else { return false }
        let left = t[..<sepIdx].trimmingCharacters(in: .whitespaces)
        let right = t[t.index(after: sepIdx)...].trimmingCharacters(in: .whitespaces)
        guard !left.isEmpty, !right.isEmpty else { return false }
        return left.allSatisfy(isCJKChar) && right.allSatisfy(isCJKChar)
    }

    private static func stripOptionPrefix(_ letter: String, _ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let up = t.uppercased()
        let chars = Array(up)
        if chars.count >= 2, String(chars[0]) == letter,
           [".", "、", "．", ":", "：", ",", "，", " "].contains(String(chars[1])) {
            return String(t.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return t
    }

    private static let watermarkFragmentPattern = try! NSRegularExpression(
        pattern: "[\\u4e00-\\u9fa5]{1,10}\\s*[-—–·•_|]\\s*[\\u4e00-\\u9fa5]{1,12}"
    )

    /// 去掉混在行内的水印片段（中文-中文 形状），整行都是该片段时不处理，交给频次判定，避免误删正常题干。
    private static func stripWatermark(_ s: String) -> String {
        var t = s
        for _ in 0..<3 {
            let ns = t as NSString
            let range = NSRange(location: 0, length: ns.length)
            guard let m = watermarkFragmentPattern.firstMatch(in: t, range: range) else { break }
            let frag = ns.substring(with: m.range)
            if frag.count > 16 { break }
            let rest = ns.replacingCharacters(in: m.range, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.isEmpty { break }
            t = rest
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct OCRRow {
        var topEdge: CGFloat
        var center: CGFloat
        var lines: [OCRLine]
    }

    private static func groupRows(_ lines: [OCRLine]) -> [OCRRow] {
        let sorted = lines.sorted { ($0.top + $0.height / 2) < ($1.top + $1.height / 2) }
        var rows: [OCRRow] = []
        for l in sorted {
            let c = l.top + l.height / 2
            if var last = rows.last {
                let h = max(last.lines.map { $0.height }.max() ?? l.height, l.height)
                if abs(c - last.center) <= h * 0.6 {
                    last.lines.append(l)
                    last.topEdge = min(last.topEdge, l.top)
                    rows[rows.count - 1] = last
                    continue
                }
            }
            rows.append(OCRRow(topEdge: l.top, center: c, lines: [l]))
        }
        return rows
    }

    private static func loneOptionLetter(_ s: String) -> String? {
        var core = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let trims: Set<Character> = ["(", ")", "（", "）", "[", "]", "【", "】", ".", "、", "．", ":", "：", ",", "，", " "]
        while let f = core.first, trims.contains(f) { core.removeFirst() }
        while let l = core.last, trims.contains(l) { core.removeLast() }
        if core.isEmpty { return nil }
        let up = core.uppercased()
        if up.count == 1, let ch = up.first, ch >= "A" && ch <= "H" { return String(ch) }
        if core.count == 1, let sc = core.unicodeScalars.first {
            let v = sc.value
            if v >= 0x24B6 && v <= 0x24CF { return String(UnicodeScalar(UInt8(65 + Int(v - 0x24B6)))) }
            if v >= 0x2460 && v <= 0x2467 { return String(UnicodeScalar(UInt8(65 + Int(v - 0x2460)))) }
        }
        return nil
    }

    private static func isJudgeWord(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return ["正确", "错误", "对", "错", "√", "×", "✓", "✗"].contains(t)
    }

    static func parse(lines: [OCRLine]) -> ParsedQuery {
        var q = ParsedQuery()
        var filtered: [OCRLine] = []
        for l in lines {
            let t = l.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            if l.top < 0.03 || l.top > 0.97 { continue }
            if isWatermarkPattern(t) { continue }
            // 顶部通知横幅（答案：X / B.50kg/m / 单选 · 置信 0.55）整段丢弃，防止混进题干或选项
            if l.top < 0.16 && isBannerLine(t) { continue }
            filtered.append(l)
        }

        // 水印通用过滤：同一段文字在整张图里重复出现 >= 2 次，且不是选项行
        var freq: [String: Int] = [:]
        for l in filtered {
            let k = TextNormalizer.normalize(l.text)
            if !k.isEmpty { freq[k, default: 0] += 1 }
        }
        filtered = filtered.filter { l in
            let k = TextNormalizer.normalize(l.text)
            let count = freq[k] ?? 0
            if count >= 2 && k.count <= 12 && splitOptionLine(l.text).isEmpty {
                return false
            }
            return true
        }

        let rows = groupRows(filtered)
        var stemLines: [String] = []
        var stemClosed = false
        var options: [(String, String)] = []
        var pendingLetter: String?
        var inResult = false

        for row in rows {
            if inResult { continue }
            let rowLines = row.lines.sorted { $0.left < $1.left }
            let texts = rowLines.map { stripWatermark($0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { !$0.isEmpty }
            if texts.isEmpty { continue }
            if texts.allSatisfy({ isNoiseLine($0) }) { continue }
            if texts.contains(where: { isResultLabel($0) }) {
                // 选项还没收全时，结果区文字也可能是同屏的其他界面内容，先按行内噪声处理；
                // 只有已经收过 >=2 个选项，才认定进入结果区并截断后续行。
                if options.count >= 2 {
                    inResult = true
                    continue
                }
                continue
            }

            // 行首是独立的选项字母（如圆圈「A」与右侧文本分成两个 OCR 框）
            if let first = rowLines.first, let letter = loneOptionLetter(first.text) {
                let restRaw = rowLines.dropFirst()
                    .map { stripWatermark($0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                if restRaw.isEmpty {
                    if pendingLetter == nil { pendingLetter = letter }
                    continue
                }
                if !isNoiseLine(restRaw) {
                    options.append((letter, stripOptionPrefix(letter, restRaw)))
                    stemClosed = true
                    pendingLetter = nil
                    continue
                }
            }

            let rowText = texts.joined(separator: " ")

            // 上一行只有选项字母，本行作为它的选项文本
            if let pl = pendingLetter {
                if loneOptionLetter(rowText) == nil && !isNoiseLine(rowText) {
                    options.append((pl, stripOptionPrefix(pl, rowText)))
                    stemClosed = true
                    pendingLetter = nil
                    continue
                }
                pendingLetter = nil
            }

            let tokens = rowText.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if tokens.count >= 2 && tokens.allSatisfy({ isJudgeWord($0) }) {
                options = tokens.enumerated().map {
                    (String(UnicodeScalar(UInt8(65 + min($0.offset, 7)))), $0.element)
                }
                stemClosed = true
                continue
            }

            // 选项之后单独出现的「正确/错误」是答题结果标签，不是新选项
            if stemClosed && options.count >= 2 && isJudgeWord(rowText) && rowText.count <= 2 {
                inResult = true
                continue
            }

            let parts = splitOptionLine(rowText)
            if !parts.isEmpty {
                // OCR 有时把题干的尾巴（含括号填空）粘到选项行的末尾，例如
                // 「A.55kg/m 正线及辅助线采用（ ）kg/m钢轨。」。
                // 若该选项行的首选项文本里含「括号填空 + 后文」，且括号前的片段不太长，
                // 就把括号前的文字留作选项内容，括号起的部分当新题干。
                var stemTaken = false
                if parts.count == 1, let bi = blankIndex(parts[0].1), bi > 0 {
                    let seg = parts[0].1
                    let before = String(seg.prefix(bi))
                    let after = String(seg.dropFirst(bi))
                    let beforeNorm = TextNormalizer.normalize(before)
                    if beforeNorm.count >= 2 && beforeNorm.count <= 12 && !after.isEmpty {
                        let beforeShare = Double(beforeNorm.count) / Double(max(TextNormalizer.normalize(seg).count, 1))
                        if beforeShare <= 0.6 {
                            let prefixOnly = stripOptionPrefix(parts[0].0, before)
                            options.append((parts[0].0, prefixOnly))
                            if !stemLines.isEmpty {
                                // 已有题干（行内含完整题干的情形），只把剩余部分补回题干
                                stemLines[stemLines.count - 1] = stemLines[stemLines.count - 1] + " " + after
                            } else {
                                stemLines.append(after)
                            }
                            stemClosed = true
                            stemTaken = true
                        }
                    }
                }
                if !stemTaken {
                    for (lt, tx) in parts {
                        options.append((lt, stripOptionPrefix(lt, tx)))
                    }
                    stemClosed = true
                }
            } else if !stemClosed {
                var t = rowText
                if stemLines.isEmpty {
                    let ns = t as NSString
                    let r = numberPrefix.firstMatch(in: t, range: NSRange(location: 0, length: ns.length))
                    if let r = r { t = ns.substring(from: r.range.length) }
                }
                if !t.isEmpty && !isNoiseLine(t) && !isBannerLine(t) { stemLines.append(t) }
            } else if !options.isEmpty {
                // 选项行之后的这一行：可能是上一选项的续行，也可能是「带括号的新题干」。
                // 括号前的文字在上一行/题干里出现过 → 续行；没出现过 → 新题干。
                if looksLikeNewStem(rowText, stemLines: stemLines, options: options) {
                    stemLines.append(rowText)
                    stemClosed = false
                    options = []
                } else {
                    let last = options[options.count - 1]
                    options[options.count - 1] = (last.0, last.1 + rowText)
                }
            }
        }
        if options.isEmpty {
            var sl = stemLines
            var judgeOpts: [String] = []
            while let last = sl.last, isJudgeWord(last) {
                judgeOpts.insert(last, at: 0)
                sl.removeLast()
            }
            if judgeOpts.count >= 2 {
                stemLines = sl
                options = judgeOpts.enumerated().map {
                    (String(UnicodeScalar(UInt8(65 + min($0.offset, 7)))), $0.element)
                }
            }
        }
        q.stemRaw = stemLines.joined(separator: " ")
        q.stemNorm = TextNormalizer.normalize(q.stemRaw)
        q.stemBigrams = TextNormalizer.bigrams(q.stemNorm)
        q.stemTotal = TextNormalizer.total(q.stemBigrams)
        q.options = options.map { $0.1 }
        q.optionLetters = options.map { $0.0 }
        q.optionNorms = q.options.map { TextNormalizer.normalize($0) }
        q.optionBigrams = q.optionNorms.map { TextNormalizer.bigrams($0) }
        q.optionTotals = q.optionBigrams.map { TextNormalizer.total($0) }
        return q
    }

    static func makeResult(question: Question, query: ParsedQuery, score: Double, stemScore: Double, optionScore: Double, margin: Double) -> MatchResult {
        let kind = QuestionNormalizer.typeKind(question)
        let typeLabel: String
        switch kind {
        case "judge": typeLabel = "判断"
        case "multiple": typeLabel = "多选"
        default: typeLabel = "单选"
        }
        var letters = ""
        var lines: [String] = []
        var note = ""

        if kind == "judge" {
            let ansText = QuestionNormalizer.judgeText(question.answer)
            var letter = ""
            if !query.optionNorms.isEmpty {
                for (i, qn) in query.optionNorms.enumerated() where QuestionNormalizer.judgeEquivalent(qn, ansText) {
                    letter = String(UnicodeScalar(UInt8(65 + min(i, 25))))
                    break
                }
            }
            letters = letter
            lines = [letter.isEmpty ? ansText : "\(letter). \(ansText)"]
        } else {
            var bankIdxs: [Int] = []
            let bankLetters = QuestionNormalizer.extractLetters(question.answer)
            for ch in bankLetters {
                if let a = ch.asciiValue {
                    let i = Int(a) - 65
                    if i >= 0 && i < question.options.count && !bankIdxs.contains(i) { bankIdxs.append(i) }
                }
            }
            if bankIdxs.isEmpty && !question.options.isEmpty {
                let ansNorm = TextNormalizer.normalize(question.answer)
                if !ansNorm.isEmpty {
                    let ab = TextNormalizer.bigrams(ansNorm)
                    let at = TextNormalizer.total(ab)
                    var bi = -1
                    var bs = 0.0
                    for (j, o) in question.options.enumerated() {
                        let ob = TextNormalizer.bigrams(TextNormalizer.normalize(o))
                        let d = TextNormalizer.dice(ab, at, ob, TextNormalizer.total(ob))
                        if d > bs { bs = d; bi = j }
                    }
                    if bi >= 0 && bs >= 0.5 { bankIdxs = [bi] }
                }
            }
            bankIdxs.sort()
            if bankIdxs.isEmpty {
                let fallback = question.answerText.isEmpty ? question.answer : question.answerText
                lines = [fallback]
            } else {
                var mapped: [(Int, Int)] = []
                for bi in bankIdxs {
                    let bankText = question.options[bi]
                    var oi = bi
                    if !query.optionNorms.isEmpty {
                        let bb = TextNormalizer.bigrams(TextNormalizer.normalize(bankText))
                        let bt = TextNormalizer.total(bb)
                        var bj = -1
                        var bd = 0.0
                        for (j, qn) in query.optionNorms.enumerated() {
                            let qb = TextNormalizer.bigrams(qn)
                            let d = TextNormalizer.dice(bb, bt, qb, TextNormalizer.total(qb))
                            if d > bd { bd = d; bj = j }
                        }
                        if bj >= 0 && bd >= 0.45 {
                            oi = bj
                        } else if bi < query.options.count {
                            oi = bi
                        } else if bj >= 0 {
                            oi = bj
                        } else {
                            oi = -1
                        }
                    }
                    mapped.append((oi, bi))
                }
                if query.optionNorms.isEmpty {
                    note = "截图未识别到选项，按题库顺序给出"
                } else if query.options.count != question.options.count {
                    note = "选项数不一致(截图\(query.options.count)/题库\(question.options.count))"
                }
                mapped.sort { $0.0 < $1.0 }
                var seen = Set<Int>()
                var ls = ""
                for (oi, bi) in mapped {
                    let bankText = question.options[bi]
                    if oi >= 0 && oi < query.options.count {
                        if seen.contains(oi) { continue }
                        seen.insert(oi)
                        let letter = String(UnicodeScalar(UInt8(65 + min(oi, 25))))
                        ls.append(letter)
                        lines.append("\(letter). \(query.options[oi])")
                    } else {
                        let letter = String(UnicodeScalar(UInt8(65 + min(max(bi, 0), 25))))
                        ls.append(letter)
                        lines.append("\(letter). \(bankText)")
                    }
                }
                letters = ls
                if lines.isEmpty {
                    let fallback = question.answerText.isEmpty ? question.answer : question.answerText
                    lines = [fallback]
                }
            }
        }

        if margin < 0.03 && score < 0.98 {
            note = note.isEmpty ? "存疑" : note + "｜存疑"
        }
        return MatchResult(question: question, score: score, stemScore: stemScore, optionScore: optionScore, margin: margin, answerLetters: letters, answerLines: lines, typeLabel: typeLabel, note: note)
    }

    static func format(_ r: MatchResult) -> String {
        var s = "答案：" + (r.answerLetters.isEmpty ? (r.answerLines.first ?? "") : r.answerLetters) + "\n"
        s += r.answerLines.joined(separator: "\n") + "\n"
        s += "\(r.typeLabel)｜置信 \(String(format: "%.2f", r.score))"
        if !r.note.isEmpty { s += "｜" + r.note }
        return s
    }

    static func notificationTitle(_ r: MatchResult) -> String {
        let core = r.answerLetters.isEmpty ? (r.answerLines.first ?? "") : r.answerLetters
        return (r.note.contains("存疑") ? "存疑｜答案：" : "答案：") + core
    }

    static func notificationBody(_ r: MatchResult) -> String {
        var b = r.answerLines.joined(separator: "\n")
        b += "\n\(r.typeLabel) · 置信 \(String(format: "%.2f", r.score))"
        if !r.note.isEmpty && !r.note.contains("存疑") { b += " · " + r.note }
        return b
    }
}

final class BankIndex {
    let questions: [Question]
    private let stemBigrams: [[String: Int]]
    private let stemTotals: [Int]
    private let optionBigrams: [[[String: Int]]]
    private let optionTotals: [[Int]]

    init(questions: [Question]) {
        self.questions = questions
        var sb: [[String: Int]] = []
        var st: [Int] = []
        var ob: [[[String: Int]]] = []
        var ot: [[Int]] = []
        sb.reserveCapacity(questions.count)
        st.reserveCapacity(questions.count)
        ob.reserveCapacity(questions.count)
        ot.reserveCapacity(questions.count)
        for q in questions {
            let b = TextNormalizer.bigrams(TextNormalizer.normalize(q.q))
            sb.append(b)
            st.append(TextNormalizer.total(b))
            var o: [[String: Int]] = []
            var t: [Int] = []
            for opt in q.options {
                let x = TextNormalizer.bigrams(TextNormalizer.normalize(opt))
                o.append(x)
                t.append(TextNormalizer.total(x))
            }
            ob.append(o)
            ot.append(t)
        }
        self.stemBigrams = sb
        self.stemTotals = st
        self.optionBigrams = ob
        self.optionTotals = ot
    }

    func search(_ query: ParsedQuery, threshold: Double) -> SearchOutcome {
        guard !questions.isEmpty else { return SearchOutcome(results: [], bestScore: 0, secondScore: 0) }
        let hasQOpts = !query.optionBigrams.isEmpty
        var bestIdx = -1
        var bestScore = 0.0
        var secondScore = 0.0
        var bestStem = 0.0
        var bestOpt = 0.0
        for i in questions.indices {
            let s = TextNormalizer.dice(query.stemBigrams, query.stemTotal, stemBigrams[i], stemTotals[i])
            var o = 0.0
            if hasQOpts {
                let bankOpts = optionBigrams[i]
                if !bankOpts.isEmpty {
                    var sum = 0.0
                    for (qi, qb) in query.optionBigrams.enumerated() {
                        var m = 0.0
                        for (bi, bb) in bankOpts.enumerated() {
                            let d = TextNormalizer.dice(qb, query.optionTotals[qi], bb, optionTotals[i][bi])
                            if d > m { m = d }
                        }
                        sum += m
                    }
                    o = sum / Double(query.optionBigrams.count)
                }
            }
            let score = hasQOpts ? 0.7 * s + 0.3 * o : s
            if bestIdx < 0 || score > bestScore {
                secondScore = bestScore
                bestScore = score
                bestIdx = i
                bestStem = s
                bestOpt = o
            } else if score > secondScore {
                secondScore = score
            }
        }
        guard bestIdx >= 0, bestScore >= threshold else {
            return SearchOutcome(results: [], bestScore: max(bestScore, 0), secondScore: max(secondScore, 0))
        }
        let margin = bestScore - max(secondScore, 0)
        let r = Matcher.makeResult(question: questions[bestIdx], query: query, score: bestScore, stemScore: bestStem, optionScore: bestOpt, margin: margin)
        return SearchOutcome(results: [r], bestScore: bestScore, secondScore: max(secondScore, 0))
    }
}
