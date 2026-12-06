import Foundation
import Darwin

/// 当前 Wi-Fi 的网络参数：本机 IP、掩码、推算出的网关。
enum NetworkInfo {
    struct Snapshot {
        var ip: String?
        var netmask: String?
        var interfaceName: String?
        var gateway: String?
        var gatewayIsGuess: Bool = true
    }

    static func current() -> Snapshot {
        var snap = Snapshot()
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return snap }
        defer { freeifaddrs(ifaddrPtr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let flags = Int32(p.pointee.ifa_flags)
            if let addr = p.pointee.ifa_addr,
               (flags & IFF_UP) != 0,
               (flags & IFF_LOOPBACK) == 0,
               addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: p.pointee.ifa_name)
                // 优先 en0（Wi-Fi），其它接口只在还没拿到时兜底
                if name == "en0" || snap.ip == nil {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                                   &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        snap.ip = String(cString: host)
                        snap.interfaceName = name
                    }
                    if let maskPtr = p.pointee.ifa_netmask {
                        var m = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        if getnameinfo(maskPtr, socklen_t(maskPtr.pointee.sa_len),
                                       &m, socklen_t(m.count), nil, 0, NI_NUMERICHOST) == 0 {
                            snap.netmask = String(cString: m)
                        }
                    }
                }
            }
            ptr = p.pointee.ifa_next
        }

        if let ip = snap.ip, let mask = snap.netmask,
           let gateway = guessGateway(ip: ip, mask: mask) {
            snap.gateway = gateway
        }
        return snap
    }

    /// 网关基本等于「网络号 + 1」，家用路由几乎都这样；后面探测不到会再试 .254
    static func guessGateway(ip: String, mask: String) -> String? {
        guard let ipNum = ipv4ToUInt(ip), let maskNum = ipv4ToUInt(mask) else { return nil }
        let network = ipNum & maskNum
        guard maskNum != 0 else { return nil }
        return uintToIPv4(network | 1)
    }

    /// 同一网段的 .254 备选
    static func alternateGateway(ip: String, mask: String) -> String? {
        guard let ipNum = ipv4ToUInt(ip), let maskNum = ipv4ToUInt(mask) else { return nil }
        let network = ipNum & maskNum
        let hostBits = ~maskNum
        guard hostBits > 1 else { return nil }
        return uintToIPv4(network | (hostBits & ~1))
    }

    static func ipv4ToUInt(_ text: String) -> UInt32? {
        var value: UInt32 = 0
        let parts = text.split(separator: ".")
        guard parts.count == 4 else { return nil }
        for part in parts {
            guard let byte = UInt32(part), byte < 256 else { return nil }
            value = (value << 8) | byte
        }
        return value
    }

    static func uintToIPv4(_ value: UInt32) -> String {
        let a = (value >> 24) & 0xFF, b = (value >> 16) & 0xFF
        let c = (value >> 8) & 0xFF, d = value & 0xFF
        return "\(a).\(b).\(c).\(d)"
    }
}