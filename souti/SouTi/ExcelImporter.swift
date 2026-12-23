import Foundation

enum ExcelImporter {
    private static let optionPrefix = try! NSRegularExpression(pattern: "^\\s*([A-Ha-h])\\s*[.、．:：]\\s*\\S")

    static func clean(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "\u{3000}", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        return t.split(whereSeparator: { $0.isWhitespace }).map(String.init).joined(separator: " ")
    }

    private static func looksLikeOption(_ s: String) -> Bool {
        let ns = s as NSString
        return optionPrefix.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static func optionTexts(_ cell: String) -> [String] {
        let parts = Matcher.splitOptionLine(cell)
        if parts.isEmpty { return [cell] }
        return parts.map { $0.1 }
    }

    static func questions(from grid: [[String]]) -> [Question] {
        guard !grid.isEmpty else { return [] }
        var headerRow: Int?
        for (i, row) in grid.prefix(10).enumerated() {
            let joined = row.map { clean($0) }.joined()
            if joined.contains("题目") || joined.contains("题干") || joined.contains("问题") || joined.contains("试题") {
                headerRow = i
                break
            }
        }

        var out: [Question] = []
        if let hr = headerRow {
            let header = grid[hr].map { clean($0).uppercased() }
            var qCol = -1
            var ansCol = -1
            var typeCol = -1
            var optCols: [Int] = []
            for (i, h) in header.enumerated() where !h.isEmpty {
                if h.contains("答案") {
                    ansCol = i
                } else if h.contains("题型") || h.contains("类型") {
                    typeCol = i
                } else if h.contains("选项") || (h.count == 1 && h >= "A" && h <= "H") {
                    optCols.append(i)
                } else if h.contains("题目") || h.contains("题干") || h.contains("问题") || h.contains("试题") {
                    qCol = i
                }
            }
            optCols.sort()
            if qCol < 0 { qCol = 0 }
            if ansCol < 0 {
                for i in 0..<header.count where i != qCol && !optCols.contains(i) && i != typeCol {
                    ansCol = i
                    break
                }
            }
            for row in grid.dropFirst(hr + 1) {
                guard qCol < row.count else { continue }
                let stem = clean(row[qCol])
                if stem.isEmpty || stem == "题目" || stem == "题干" { continue }
                var opts: [String] = []
                for c in optCols where c < row.count {
                    let cell = clean(row[c])
                    if cell.isEmpty { continue }
                    opts.append(contentsOf: optionTexts(cell))
                }
                let ansRaw = (ansCol >= 0 && ansCol < row.count) ? clean(row[ansCol]) : ""
                let typeRaw = (typeCol >= 0 && typeCol < row.count) ? clean(row[typeCol]) : ""
                let ans = QuestionNormalizer.normalizeAnswer(ansRaw)
                let type = QuestionNormalizer.normalizeType(typeRaw, answer: ans, options: opts)
                let q = Question(q: stem, nq: TextNormalizer.normalize(stem), options: opts, answer: ans, answerText: "", type: type)
                out.append(QuestionNormalizer.fillAnswerText(q))
            }
        } else {
            for row in grid {
                let cells = row.map { clean($0) }
                guard let si = cells.firstIndex(where: { !$0.isEmpty }) else { continue }
                let stem = cells[si]
                if stem.isEmpty { continue }
                var opts: [String] = []
                var ansRaw = ""
                for (i, c) in cells.enumerated() where i != si && !c.isEmpty {
                    if looksLikeOption(c) {
                        opts.append(contentsOf: optionTexts(c))
                    } else if ansRaw.isEmpty {
                        ansRaw = c
                    }
                }
                let ans = QuestionNormalizer.normalizeAnswer(ansRaw)
                let type = QuestionNormalizer.normalizeType("", answer: ans, options: opts)
                let q = Question(q: stem, nq: TextNormalizer.normalize(stem), options: opts, answer: ans, answerText: "", type: type)
                out.append(QuestionNormalizer.fillAnswerText(q))
            }
        }
        return out
    }
}
