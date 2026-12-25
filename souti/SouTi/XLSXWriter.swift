import Foundation

/// 极简 XLSX 生成器：把题库写成可被本 App 再次导入、也能用 Excel/WPS 打开编辑的 .xlsx。
/// 采用 stored(无压缩) zip + inlineStr，避免依赖压缩库，兼容主流表格软件。
enum XLSXWriter {

    static func makeXLSX(questions: [Question]) -> Data {
        let grid = buildGrid(questions: questions)
        let sheet = sheetXML(from: grid)

        let files: [(String, String)] = [
            ("[Content_Types].xml", contentTypesXML),
            ("_rels/.rels", rootRelsXML),
            ("xl/workbook.xml", workbookXML),
            ("xl/_rels/workbook.xml.rels", workbookRelsXML),
            ("xl/worksheets/sheet1.xml", sheet),
        ]
        return zipStore(files.map { ($0.0, Data($0.1.utf8)) })
    }

    // MARK: - Grid

    private static func typeText(_ type: String, answer: String) -> String {
        switch type.lowercased() {
        case "judge", "判断": return "判断"
        case "multiple", "多选": return "多选"
        default:
            if answer == "正确" || answer == "错误" { return "判断" }
            return "单选"
        }
    }

    private static func buildGrid(questions: [Question]) -> [[String]] {
        let maxOpt = questions.map { $0.options.count }.max() ?? 0
        var header = ["题目", "题型", "答案"]
        header.append(contentsOf: (0..<maxOpt).map { "选项" + letter($0) })
        var rows: [[String]] = [header]
        for q in questions {
            var row = [q.q, typeText(q.type, answer: q.answer), q.answer]
            for _ in 0..<maxOpt { row.append("") }
            for (i, o) in q.options.enumerated() where (3 + i) < row.count {
                row[3 + i] = o
            }
            rows.append(row)
        }
        return rows
    }

    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")

    private static func letter(_ i: Int) -> String {
        var n = i, s = ""
        repeat {
            s = String(alphabet[n % 26]) + s
            n = n / 26 - 1
        } while n >= 0
        return s
    }

    // MARK: - Sheet XML

    private static func colRef(_ i: Int, row: Int) -> String { letter(i) + String(row) }

    private static func esc(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default: out.append(ch)
            }
        }
        return out
    }

    private static func sheetXML(from grid: [[String]]) -> String {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        xml += "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
        for (r, row) in grid.enumerated() {
            let rn = r + 1
            xml += "<row r=\"\(rn)\">"
            for (c, val) in row.enumerated() {
                if val.isEmpty { continue }
                let ref = colRef(c, row: rn)
                xml += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(esc(val))</t></is></c>"
            }
            xml += "</row>"
        }
        xml += "</sheetData></worksheet>"
        return xml
    }

    // MARK: - Package parts

    private static let contentTypesXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
    <Default Extension="xml" ContentType="application/xml"/>
    <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
    <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
    </Types>
    """

    private static let rootRelsXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
    </Relationships>
    """

    private static let workbookXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
    <sheets><sheet name="题库" sheetId="1" r:id="rId1"/></sheets>
    </workbook>
    """

    private static let workbookRelsXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
    </Relationships>
    """

    // MARK: - Zip (stored, no compression)

    private static func u16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff)] }
    private static func u32(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
    }

    private static let crcTable: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            t[i] = c
        }
        return t
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data { c = crcTable[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }

    private static func zipStore(_ files: [(String, Data)]) -> Data {
        var out = [UInt8]()
        var central = [UInt8]()
        let (dosTime, dosDate) = dosDateTime()

        for (name, data) in files {
            let nameBytes = Array(name.utf8)
            let crc = crc32(data)
            let offset = UInt32(out.count)

            // Local file header
            out += u32(0x04034b50)
            out += u16(20)            // version needed
            out += u16(0x0800)        // flags: UTF-8
            out += u16(0)             // method: store
            out += u16(dosTime)
            out += u16(dosDate)
            out += u32(crc)
            out += u32(UInt32(data.count))   // comp size
            out += u32(UInt32(data.count))   // uncomp size
            out += u16(UInt16(nameBytes.count))
            out += u16(0)             // extra len
            out += nameBytes
            out += [UInt8](data)

            // Central directory header
            central += u32(0x02014b50)
            central += u16(20)        // version made by
            central += u16(20)        // version needed
            central += u16(0x0800)    // flags
            central += u16(0)         // method
            central += u16(dosTime)
            central += u16(dosDate)
            central += u32(crc)
            central += u32(UInt32(data.count))
            central += u32(UInt32(data.count))
            central += u16(UInt16(nameBytes.count))
            central += u16(0)         // extra
            central += u16(0)         // comment
            central += u16(0)         // disk start
            central += u16(0)         // internal attrs
            central += u32(0)         // external attrs
            central += u32(offset)
            central += nameBytes
        }

        let cdOffset = UInt32(out.count)
        out += central
        let cdSize = UInt32(central.count)

        // End of central directory
        out += u32(0x06054b50)
        out += u16(0)
        out += u16(0)
        out += u16(UInt16(files.count))
        out += u16(UInt16(files.count))
        out += u32(cdSize)
        out += u32(cdOffset)
        out += u16(0)

        return Data(out)
    }

    private static func dosDateTime() -> (UInt16, UInt16) {
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        let year = max(1980, c.year ?? 2025) - 1980
        let month = c.month ?? 1
        let day = c.day ?? 1
        let hour = c.hour ?? 0
        let minute = c.minute ?? 0
        let second = (c.second ?? 0) / 2
        let dosTime = UInt16((hour << 11) | (minute << 5) | second)
        let dosDate = UInt16((year << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }
}
