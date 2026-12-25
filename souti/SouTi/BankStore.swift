import Foundation
import CryptoKit

struct BankMeta: Codable, Equatable {
    var count: Int
    var single: Int
    var multiple: Int
    var judge: Int
    var updatedAt: Date
    var source: String
    var sha256: String
}

enum BankError: LocalizedError {
    case unsupportedFormat
    case emptyResult
    case decodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: return "仅支持 .xlsx"
        case .emptyResult: return "没有解析到有效题目"
        case .decodeFailed(let m): return m
        }
    }
}

final class BankStore {
    static let shared = BankStore()
    private let lock = NSLock()
    private var _questions: [Question] = []
    private var _index: BankIndex?
    private var _meta: BankMeta?
    private var _mtime: Date?
    private var _loaded = false
    private let fm = FileManager.default

    private var docsDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    var bankURL: URL { docsDir.appendingPathComponent("题库.json") }
    var metaURL: URL { docsDir.appendingPathComponent("题库.meta.json") }

    private func mtimeOfBank() -> Date? {
        (try? fm.attributesOfItem(atPath: bankURL.path))?[.modificationDate] as? Date
    }

    func reloadIfNeeded() {
        lock.lock()
        reloadLocked()
        lock.unlock()
    }

    var questions: [Question] {
        lock.lock()
        reloadLocked()
        let v = _questions
        lock.unlock()
        return v
    }

    var index: BankIndex? {
        lock.lock()
        reloadLocked()
        let v = _index
        lock.unlock()
        return v
    }

    var meta: BankMeta? {
        lock.lock()
        reloadLocked()
        let v = _meta
        lock.unlock()
        return v
    }

    private func reloadLocked() {
        let m = mtimeOfBank()
        if _loaded && m == _mtime { return }
        _loaded = true
        _mtime = m
        guard let data = try? Data(contentsOf: bankURL),
              let qs = try? JSONDecoder().decode([Question].self, from: data),
              !qs.isEmpty else {
            _questions = []
            _index = nil
            _meta = nil
            return
        }
        _questions = qs
        _index = BankIndex(questions: qs)
        if let md = try? Data(contentsOf: metaURL),
           let meta = try? JSONDecoder().decode(BankMeta.self, from: md),
           meta.count == qs.count {
            _meta = meta
        } else {
            _meta = BankStore.buildMeta(questions: qs, data: data, source: "本地题库", updatedAt: m ?? Date())
        }
    }

    private static func buildMeta(questions: [Question], data: Data, source: String, updatedAt: Date) -> BankMeta {
        var single = 0, multiple = 0, judge = 0
        for q in questions {
            switch QuestionNormalizer.typeKind(q) {
            case "judge": judge += 1
            case "multiple": multiple += 1
            default: single += 1
            }
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return BankMeta(count: questions.count, single: single, multiple: multiple, judge: judge, updatedAt: updatedAt, source: source, sha256: digest)
    }

    static func parse(data: Data) throws -> [Question] {
        guard data.count >= 2 && data[data.startIndex] == 0x50 && data[data.startIndex + 1] == 0x4B else {
            throw BankError.decodeFailed("不是有效的 .xlsx 文件")
        }
        guard let grid = XLSXReader.firstSheet(data: data) else {
            throw BankError.decodeFailed("xlsx 解析失败")
        }
        let qs = ExcelImporter.questions(from: grid)
        if qs.isEmpty { throw BankError.decodeFailed("xlsx 中没有解析到题目") }
        return qs
    }

    @discardableResult
    func replace(data: Data, source: String) throws -> BankMeta {
        let parsed = try BankStore.parse(data: data)
        let cleaned = parsed.map { QuestionNormalizer.normalizeQuestion($0) }.filter { !$0.q.isEmpty }
        guard !cleaned.isEmpty else { throw BankError.emptyResult }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let bankData = try encoder.encode(cleaned)
        let meta = BankStore.buildMeta(questions: cleaned, data: bankData, source: source, updatedAt: Date())
        let metaData = try JSONEncoder().encode(meta)

        lock.lock()
        defer { lock.unlock() }
        if !fm.fileExists(atPath: docsDir.path) {
            try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)
        }
        try bankData.write(to: bankURL, options: .atomic)
        try metaData.write(to: metaURL, options: .atomic)
        _questions = cleaned
        _index = BankIndex(questions: cleaned)
        _meta = meta
        _mtime = mtimeOfBank()
        _loaded = true
        return meta
    }

    @discardableResult
    func importFile(url: URL) throws -> BankMeta {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return try replace(data: data, source: url.lastPathComponent)
    }

    /// 把当前题库导出为 .xlsx，写入临时目录并返回可分享的文件地址。
    func exportXLSXFile() throws -> URL {
        let qs = questions
        guard !qs.isEmpty else { throw BankError.emptyResult }
        let data = XLSXWriter.makeXLSX(questions: qs)
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyyMMdd-HHmm"
        let name = "题库-\(f.string(from: Date())).xlsx"
        let dir = fm.temporaryDirectory.appendingPathComponent("souti-export", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let url = dir.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }
}
