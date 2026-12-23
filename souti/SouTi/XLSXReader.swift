import Foundation
import Compression

struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let compSize: Int
        let uncompSize: Int
        let localOffset: Int
    }

    private let data: Data
    private let entries: [String: Entry]

    var names: [String] { Array(entries.keys) }

    init?(data: Data) {
        self.data = data
        guard let eocd = ZipArchive.findEOCD(data) else { return nil }
        let count = Int(ZipArchive.u16(data, eocd + 10))
        let cdOffset = Int(ZipArchive.u32(data, eocd + 16))
        var map: [String: Entry] = [:]
        var p = cdOffset
        for _ in 0..<count {
            guard ZipArchive.u32(data, p) == 0x02014b50 else { break }
            let method = ZipArchive.u16(data, p + 10)
            let compSize = Int(ZipArchive.u32(data, p + 20))
            let uncompSize = Int(ZipArchive.u32(data, p + 24))
            let nameLen = Int(ZipArchive.u16(data, p + 28))
            let extraLen = Int(ZipArchive.u16(data, p + 30))
            let commentLen = Int(ZipArchive.u16(data, p + 32))
            let localOffset = Int(ZipArchive.u32(data, p + 42))
            guard p + 46 + nameLen <= data.count else { break }
            let nameData = data.subdata(in: (p + 46)..<(p + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            map[name] = Entry(name: name, method: method, compSize: compSize, uncompSize: uncompSize, localOffset: localOffset)
            p += 46 + nameLen + extraLen + commentLen
        }
        self.entries = map
    }

    func read(_ name: String) -> Data? {
        guard let e = entries[name] else { return nil }
        let p = e.localOffset
        guard ZipArchive.u32(data, p) == 0x04034b50 else { return nil }
        let nameLen = Int(ZipArchive.u16(data, p + 26))
        let extraLen = Int(ZipArchive.u16(data, p + 28))
        let start = p + 30 + nameLen + extraLen
        let end = start + e.compSize
        guard start >= 0, end <= data.count, end >= start else { return nil }
        let raw = data.subdata(in: start..<end)
        if e.method == 0 { return raw }
        guard e.method == 8, e.uncompSize > 0 else { return nil }
        var out = Data(count: e.uncompSize)
        let written = out.withUnsafeMutableBytes { dst -> Int in
            guard let dp = dst.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return raw.withUnsafeBytes { src -> Int in
                guard let sp = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dp, e.uncompSize, sp, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        if written <= 0 { return nil }
        return out.subdata(in: 0..<written)
    }

    private static func findEOCD(_ d: Data) -> Int? {
        guard d.count >= 22 else { return nil }
        let lower = max(0, d.count - 22 - 65535)
        var i = d.count - 22
        while i >= lower {
            if u32(d, i) == 0x06054b50 { return i }
            i -= 1
        }
        return nil
    }

    private static func u16(_ d: Data, _ o: Int) -> UInt16 {
        guard o >= 0, o + 2 <= d.count else { return 0 }
        let b0 = UInt16(d[d.startIndex + o])
        let b1 = UInt16(d[d.startIndex + o + 1])
        return b0 | (b1 << 8)
    }

    private static func u32(_ d: Data, _ o: Int) -> UInt32 {
        guard o >= 0, o + 4 <= d.count else { return 0 }
        let b0 = UInt32(d[d.startIndex + o])
        let b1 = UInt32(d[d.startIndex + o + 1])
        let b2 = UInt32(d[d.startIndex + o + 2])
        let b3 = UInt32(d[d.startIndex + o + 3])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
}

enum XLSXReader {
    static func firstSheet(data: Data) -> [[String]]? {
        guard let zip = ZipArchive(data: data) else { return nil }
        let shared = parseSharedStrings(zip.read("xl/sharedStrings.xml"))
        let sheets = zip.names.filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }.sorted()
        guard let sn = sheets.contains("xl/worksheets/sheet1.xml") ? "xl/worksheets/sheet1.xml" : sheets.first,
              let sheetData = zip.read(sn) else { return nil }
        return parseSheet(sheetData, shared: shared)
    }

    private static func parseSharedStrings(_ data: Data?) -> [String] {
        guard let data = data else { return [] }
        let p = SharedStringsParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.strings
    }

    private static func parseSheet(_ data: Data, shared: [String]) -> [[String]] {
        let p = SheetParser(shared: shared)
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.parse()
        return p.rows
    }
}

private final class SharedStringsParser: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var current = ""
    private var inSI = false
    private var inT = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "si" {
            inSI = true
            current = ""
        } else if elementName == "t" && inSI {
            inT = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inSI && inT { current += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "t" {
            inT = false
        } else if elementName == "si" {
            strings.append(current)
            inSI = false
        }
    }
}

private final class SheetParser: NSObject, XMLParserDelegate {
    private let shared: [String]
    var rows: [[String]] = []
    private var currentRow: [Int: String] = [:]
    private var cellRef = ""
    private var cellType = ""
    private var inCell = false
    private var inV = false
    private var inT = false
    private var inIS = false
    private var buf = ""

    init(shared: [String]) {
        self.shared = shared
        super.init()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "row":
            currentRow = [:]
        case "c":
            cellRef = attributeDict["r"] ?? ""
            cellType = attributeDict["t"] ?? ""
            inCell = true
            inV = false
            inT = false
            inIS = false
            buf = ""
        case "v":
            if inCell { inV = true; buf = "" }
        case "is":
            if inCell { inIS = true }
        case "t":
            if inCell && inIS { inT = true }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inCell && (inV || inT) { buf += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "v":
            inV = false
        case "t":
            inT = false
        case "is":
            inIS = false
        case "c":
            var val = buf
            if cellType == "s" {
                if let idx = Int(val.trimmingCharacters(in: .whitespacesAndNewlines)), idx >= 0, idx < shared.count {
                    val = shared[idx]
                }
            } else if cellType == "b" {
                val = val == "1" ? "TRUE" : "FALSE"
            }
            let col = SheetParser.columnIndex(cellRef)
            if col >= 0 { currentRow[col] = val }
            inCell = false
            inV = false
            inT = false
            inIS = false
            buf = ""
        case "row":
            if currentRow.isEmpty {
                rows.append([])
            } else {
                let maxCol = currentRow.keys.max() ?? 0
                var arr = [String](repeating: "", count: maxCol + 1)
                for (k, v) in currentRow where k >= 0 && k <= maxCol { arr[k] = v }
                rows.append(arr)
            }
            currentRow = [:]
        default:
            break
        }
    }

    private static func columnIndex(_ ref: String) -> Int {
        var n = 0
        for ch in ref.uppercased() {
            if let a = ch.asciiValue, a >= 65, a <= 90 {
                n = n * 26 + Int(a - 64)
            } else {
                break
            }
        }
        return n - 1
    }
}
