import Foundation

/// 记录最近一次「OCR 搜题」执行的中间结果，便于在 App 内排查识别/匹配问题。
enum LastRun {
    private static let key = "souti.lastRun"

    static func save(ocrLines: [String], stem: String, options: [String], best: String, score: Double) {
        let text = """
        === 最近一次搜题 ===
        时间：\(ISO8601DateFormatter().string(from: Date()))
        识别行数：\(ocrLines.count)
        --- OCR 原文 ---
        \(ocrLines.joined(separator: "\n"))
        --- 解析 ---
        题干：\(stem)
        选项：\(options.enumerated().map { "\(Character(UnicodeScalar(UInt8(65 + $0.offset)))). \($0.element)" }.joined(separator: " | "))
        --- 匹配 ---
        最高分：\(String(format: "%.3f", score))
        \(best)
        """
        UserDefaults.standard.set(text, forKey: key)
    }

    static var text: String {
        (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var summary: String {
        let t = text
        return t.isEmpty ? "暂无记录" : String(t.prefix(120)).replacingOccurrences(of: "\n", with: " ")
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
