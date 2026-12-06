import Foundation
import Darwin

/// 用 NetBIOS 名字服务（UDP 137）问出 Windows 电脑名和工作组
enum NetBIOSLookup {
    struct Result {
        var machine: String?
        var group: String?
    }

    static func query(host: String, timeout: TimeInterval = 0.4) -> Result? {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var tv = timeval(tv_sec: 0, tv_usec: __darwin_suseconds_t(timeout * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(137).bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return nil }

        // 查询节点状态：名字填 "*"，16 字符按 nibble 编码
        var packet = Data([0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        packet.append(0x20)
        packet.append(contentsOf: Array("CK".utf8))       // '*'
        for _ in 0..<15 { packet.append(contentsOf: Array("CA".utf8)) }   // 空格填充
        packet.append(contentsOf: [0x00, 0x00, 0x21, 0x00, 0x01])

        let sent = packet.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return withUnsafePointer(to: &addr) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, base, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: 1200)
        let received = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
        guard received > 12 else { return nil }
        return parse(Array(buffer[0..<received]))
    }

    private static func parse(_ bytes: [UInt8]) -> Result? {
        guard let afterName = skipName(bytes, 12) else { return nil }
        let rdLengthOffset = afterName + 8
        guard rdLengthOffset + 2 <= bytes.count else { return nil }
        var cursor = rdLengthOffset + 2
        guard cursor < bytes.count else { return nil }

        let count = Int(bytes[cursor])
        cursor += 1
        var machine: String?
        var group: String?

        for _ in 0..<count {
            guard cursor + 18 <= bytes.count else { break }
            let nameBytes = Array(bytes[cursor..<(cursor + 15)])
            let suffix = bytes[cursor + 15]
            let flags = Int(bytes[cursor + 16]) << 8 | Int(bytes[cursor + 17])
            cursor += 18

            guard suffix == 0x00 else { continue }
            let name = String(bytes: nameBytes, encoding: .isoLatin1)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard !name.isEmpty, name != "*" else { continue }

            if flags & 0x8000 != 0 {
                if group == nil { group = name }
            } else if machine == nil {
                machine = name
            }
        }

        guard machine != nil || group != nil else { return nil }
        return Result(machine: machine, group: group)
    }

    private static func skipName(_ bytes: [UInt8], _ start: Int) -> Int? {
        var index = start
        while index < bytes.count {
            let length = Int(bytes[index])
            if length == 0 { return index + 1 }
            if length & 0xC0 == 0xC0 { return index + 2 }
            index += 1 + length
        }
        return nil
    }
}