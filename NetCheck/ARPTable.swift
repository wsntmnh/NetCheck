import Foundation
import Darwin

/// 读系统 ARP 表拿 IP → MAC。iOS 不给公开接口，只能走 sysctl 路由表这条老路，
/// 探测过的设备才会在表里留下记录，所以必须在扫完之后读。
enum ARPTable {
    static func snapshot() -> [String: String] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, RTF_LLINFO]
        var needed = 0
        guard sysctl(&mib, 6, nil, &needed, nil, 0) == 0, needed > 0 else { return [:] }

        var buffer = [UInt8](repeating: 0, count: needed)
        guard sysctl(&mib, 6, &buffer, &needed, nil, 0) == 0 else { return [:] }

        var result: [String: String] = [:]
        buffer.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            let headerSize = MemoryLayout<rt_msghdr>.size

            while offset + headerSize <= needed {
                let header = base.advanced(by: offset)
                    .assumingMemoryBound(to: rt_msghdr.self).pointee
                let length = Int(header.rtm_msglen)
                guard length > headerSize else { break }

                var cursor = offset + headerSize
                var mask: Int32 = 1
                var index = 0
                var ip: String?
                var mac: String?

                while index < 8 && cursor + 2 <= offset + length {
                    defer {
                        mask <<= 1
                        index += 1
                    }
                    guard header.rtm_addrs & mask != 0 else { continue }

                    let saPtr = base.advanced(by: cursor).assumingMemoryBound(to: sockaddr.self)
                    let saLen = Int(saPtr.pointee.sa_len)
                    let family = saPtr.pointee.sa_family
                    let step = max(saLen, 4)
                    defer { cursor += (step + 3) & ~3 }

                    if family == sa_family_t(AF_INET), index == 0 {
                        let addr = base.advanced(by: cursor)
                            .assumingMemoryBound(to: sockaddr_in.self).pointee
                        var value = addr.sin_addr
                        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                        if inet_ntop(AF_INET, &value, &text, socklen_t(INET_ADDRSTRLEN)) != nil {
                            ip = String(cString: text)
                        }
                    } else if index == 1 && family == sa_family_t(AF_LINK) {
                        let bytes = base.advanced(by: cursor).assumingMemoryBound(to: UInt8.self)
                        let nameLen = Int(bytes[5])
                        let addrLen = Int(bytes[6])
                        if addrLen == 6 {
                            let octets = (0..<6).map { String(format: "%02x", bytes[8 + nameLen + $0]) }
                            let text = octets.joined(separator: ":")
                            if text != "00:00:00:00:00:00", text != "ff:ff:ff:ff:ff:ff" {
                                mac = text
                            }
                        }
                    }
                }

                if let ip, let mac, result[ip] == nil {
                    result[ip] = mac
                }
                offset += length
            }
        }
        return result
    }

    /// 第二字节的 bit1 是「本地管理」标志，置位说明是随机化地址（iPhone 私有 Wi-Fi 地址之类）
    static func isRandom(_ mac: String) -> Bool {
        let parts = mac.split(separator: ":")
        guard parts.count == 3, let first = UInt8(parts[1], radix: 16) else { return false }
        return first & 0x02 != 0
    }

    static func vendor(_ mac: String) -> String? {
        let key = mac.replacingOccurrences(of: ":", with: "").uppercased().prefix(6)
        return oui[String(key)]
    }

    private static let oui: [String: String] = [
        // Apple
        "3C15C2": "Apple", "A483E7": "Apple", "F01898": "Apple", "04D3CF": "Apple",
        "688AB1": "Apple", "8C8590": "Apple", "001B63": "Apple", "3CAB8E": "Apple",
        "703EAC": "Apple", "5CF938": "Apple", "8866A5": "Apple", "90B0ED": "Apple",
        "9801A7": "Apple", "ACBC32": "Apple", "D0817A": "Apple", "F8FFC2": "Apple",
        "147DDA": "Apple", "1C36BB": "Apple", "2078F0": "Apple", "28CFE9": "Apple",
        "3090AB": "Apple", "34AB37": "Apple", "406C8F": "Apple", "4860BC": "Apple",
        "4C57CA": "Apple", "58B035": "Apple", "600308": "Apple", "64B9E8": "Apple",
        "6C19C0": "Apple", "74E1B6": "Apple", "784F43": "Apple", "7CD1C3": "Apple",
        "843835": "Apple", "8C8EF2": "Apple", "9C04EB": "Apple", "A45E60": "Apple",
        "A82066": "Apple", "B03495": "Apple", "B817C2": "Apple", "C01ADA": "Apple",
        "C4B301": "Apple", "C82A14": "Apple", "D89695": "Apple", "E0B9BA": "Apple",
        "E4CE8F": "Apple", "EC852F": "Apple", "F0DBE2": "Apple", "F45C89": "Apple",
        // 手机 / 电脑
        "8C7712": "Samsung", "3423BA": "Samsung", "5C0A5B": "Samsung",
        "781DFA": "Samsung", "B479A7": "Samsung",
        "00E0FC": "Huawei", "4846FB": "Huawei", "5C7D5E": "Huawei",
        "8C34FD": "Huawei", "200BC7": "Huawei", "7054F5": "Huawei",
        "640980": "Xiaomi", "7811DC": "Xiaomi", "8CBEBE": "Xiaomi",
        "F0B429": "Xiaomi", "508F4C": "Xiaomi", "7C49EB": "Xiaomi",
        "001B21": "Intel", "3C970E": "Intel", "8C1645": "Intel",
        "001422": "Dell", "B82A72": "Dell", "1866DA": "Dell",
        "3CD92B": "HP", "9CB654": "HP",
        "0013A9": "Sony", "FC0FE6": "Sony",
        // 网络设备
        "50C7BF": "TP-Link", "A8574E": "TP-Link", "14CC20": "TP-Link",
        "6032B1": "TP-Link", "98DAC4": "TP-Link", "C025E9": "TP-Link",
        "1C872C": "ASUS", "2C56DC": "ASUS", "04D4C4": "ASUS", "38D547": "ASUS",
        "204E7F": "Netgear", "A040A0": "Netgear", "2C3033": "Netgear",
        "245A4C": "Ubiquiti", "44D9E7": "Ubiquiti", "784558": "Ubiquiti",
        "001132": "Synology", "245EBE": "QNAP",
        // 智能家居 / 物联网
        "240AC4": "Espressif", "5CCF7F": "Espressif", "84F3EB": "Espressif",
        "30AEA4": "Espressif", "A4CF12": "Espressif", "7C9EBD": "Espressif",
        "8CAAB5": "Espressif", "600194": "Espressif",
        "4419B6": "Hikvision", "C056E3": "Hikvision", "4CBD8F": "Hikvision",
        "3CEF8C": "Dahua", "E0508B": "Dahua", "4C11BF": "Dahua",
        "5CAAFD": "Sonos", "949F3E": "Sonos", "7828CA": "Sonos",
        "B0A737": "Roku", "D83134": "Roku", "CC6DA0": "Roku",
        "44650D": "Amazon", "6837E9": "Amazon", "74C246": "Amazon", "F0272D": "Amazon",
        "F4F5E8": "Google", "1CF29A": "Google", "3C5AB4": "Google", "6CADF8": "Google",
        "B827EB": "Raspberry Pi", "DCA632": "Raspberry Pi", "E45F01": "Raspberry Pi",
        // 虚拟化
        "005056": "VMware", "080027": "VirtualBox", "525400": "QEMU"
    ]
}