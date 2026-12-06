import Foundation
import Darwin

/// 一条 DNS 服务器测速结果
struct DNSResult: Identifiable {
    let id = UUID()
    var label: String
    var server: String
    var ms: Double?
}

/// 直接给指定 DNS 服务器发查询包，量真实响应时间（不走系统解析器）
enum DNSTester {
    static let servers: [(label: String, server: String)] = [
        ("阿里 DNS", "223.5.5.5"),
        ("腾讯 DNS", "119.29.29.29"),
        ("百度 DNS", "180.76.76.76"),
        ("Cloudflare", "1.1.1.1"),
        ("Google", "8.8.8.8")
    ]

    static func test(name: String = "www.apple.com", timeout: TimeInterval = 1.2) -> [DNSResult] {
        servers.map { item in
            var best: Double?
            for _ in 0..<3 {
                if let rtt = rtt(server: item.server, name: name, timeout: timeout) {
                    best = min(best ?? .greatestFiniteMagnitude, rtt)
                }
            }
            return DNSResult(label: item.label, server: item.server, ms: best)
        }
    }

    private static func rtt(server: String, name: String, timeout: TimeInterval) -> Double? {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(53).bigEndian
        guard inet_pton(AF_INET, server, &addr.sin_addr) == 1 else { return nil }

        var packet: [UInt8] = []
        let id = UInt16.random(in: 1...65535)
        packet += [UInt8(id >> 8), UInt8(id & 0xFF), 0x01, 0x00,
                   0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        for label in name.split(separator: ".") {
            guard label.count < 64 else { return nil }
            packet.append(UInt8(label.count))
            packet += Array(label.utf8)
        }
        packet += [0x00, 0x00, 0x01, 0x00, 0x01]

        let sent = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                sendto(fd, packet, packet.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent > 0 else { return nil }

        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let start = DispatchTime.now().uptimeNanoseconds
        let ready = poll(&descriptor, 1, Int32(timeout * 1000))
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        guard ready > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: 512)
        let received = recv(fd, &buffer, buffer.count, 0)
        guard received > 0 else { return nil }

        // 校验回包 Transaction ID，避免把别人的响应算进来
        guard received >= 2, buffer[0] == UInt8(id >> 8), buffer[1] == UInt8(id & 0xFF) else { return nil }
        return elapsed
    }
}