import Foundation
import Darwin

enum LocalNetwork {
    static func ipv4Addresses() -> [String] {
        var wifi: [String] = []
        var lan: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            defer { ptr = p.pointee.ifa_next }
            let flags = Int32(p.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: p.pointee.ifa_name)
            if isVirtualInterface(name) { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(addr.pointee.sa_len)
            guard getnameinfo(addr, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let s = String(cString: host)
            guard isLAN(s) else { continue }
            if name == "en0" {
                if !wifi.contains(s) { wifi.append(s) }
            } else if !lan.contains(s) {
                lan.append(s)
            }
        }
        return wifi + lan
    }

    private static func isVirtualInterface(_ name: String) -> Bool {
        let prefixes = ["utun", "tun", "tap", "ppp", "ipsec", "gif", "stf", "awdl", "llw", "bridge"]
        for p in prefixes where name.hasPrefix(p) { return true }
        return false
    }

    private static func isLAN(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 100 && parts[1] >= 64 && parts[1] <= 127 { return false }
        if parts[0] == 169 && parts[1] == 254 { return false }
        if parts[0] == 127 { return false }
        return true
    }
}
