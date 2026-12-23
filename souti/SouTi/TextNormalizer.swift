import Foundation

enum TextNormalizer {
    static func normalize(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s.lowercased() {
            let scalars = ch.unicodeScalars
            guard scalars.count == 1, let u = scalars.first else { continue }
            var v = u.value
            if v >= 0xFF01 && v <= 0xFF5E { v -= 0xFEE0 }
            else if v == 0x3000 { v = 0x20 }
            let keep = (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x30 && v <= 0x39) || (v >= 0x61 && v <= 0x7A)
            if keep, let sc = Unicode.Scalar(v) {
                out.unicodeScalars.append(sc)
            }
        }
        return out
    }

    static func bigrams(_ s: String) -> [String: Int] {
        let chars = Array(s)
        var map: [String: Int] = [:]
        if chars.isEmpty { return map }
        if chars.count == 1 {
            map[String(chars[0])] = 1
            return map
        }
        for i in 0..<(chars.count - 1) {
            let k = String(chars[i]) + String(chars[i + 1])
            map[k, default: 0] += 1
        }
        return map
    }

    static func total(_ m: [String: Int]) -> Int {
        var t = 0
        for (_, v) in m { t += v }
        return t
    }

    static func dice(_ a: [String: Int], _ ta: Int, _ b: [String: Int], _ tb: Int) -> Double {
        if ta == 0 || tb == 0 { return 0 }
        var inter = 0
        if a.count <= b.count {
            for (k, v) in a { if let w = b[k] { inter += min(v, w) } }
        } else {
            for (k, v) in b { if let w = a[k] { inter += min(v, w) } }
        }
        return 2.0 * Double(inter) / Double(ta + tb)
    }

    static func dice(_ a: [String: Int], _ b: [String: Int]) -> Double {
        dice(a, total(a), b, total(b))
    }
}
