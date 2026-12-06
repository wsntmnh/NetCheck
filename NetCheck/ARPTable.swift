import Foundation
import Darwin

/// 读系统 ARP 表拿 IP → MAC。iOS 没有公开接口，只能走 sysctl 的 PF_ROUTE 路由表这条老路
/// （Darwin 没把这些常量暴露给 Swift，数值在这里自己定义）。探测过的设备才会留下记录，
/// 必须在扫完之后读。
enum ARPTable {
    // sys/sysctl.h、sys/socket.h、net/route.h
    private static let ctlNet: Int32 = 4
    private static let pfRoute: Int32 = 17
    private static let netRTFlags: Int32 = 2
    private static let rtfLLInfo: Int32 = 0x400
    private static let afLink: UInt8 = 18
    /// sizeof(struct rt_msghdr)：36 字节头 + 56 字节 rt_metrics
    private static let headerSize = 92

    static func snapshot() -> [String: String] {
        var mib: [Int32] = [ctlNet, pfRoute, 0, AF_INET, netRTFlags, rtfLLInfo]
        var needed = 0
        guard sysctl(&mib, 6, nil, &needed, nil, 0) == 0, needed > 0 else { return [:] }

        var buffer = [UInt8](repeating: 0, count: needed)
        guard sysctl(&mib, 6, &buffer, &needed, nil, 0) == 0 else { return [:] }

        var result: [String: String] = [:]
        var offset = 0
        let total = min(needed, buffer.count)

        while offset + headerSize <= total {
            let length = Int(buffer[offset]) | Int(buffer[offset + 1]) << 8
            guard length > headerSize, offset + length <= total else { break }

            let addrs = Int32(buffer[offset + 12])
                | Int32(buffer[offset + 13]) << 8
                | Int32(buffer[offset + 14]) << 16
                | Int32(buffer[offset + 15]) << 24

            var cursor = offset + headerSize
            var index = 0
            var ip: String?
            var mac: String?

            while index < 8 && cursor + 2 <= offset + length {
                let mask = Int32(1) << Int32(index)
                index += 1
                guard addrs & mask != 0 else { continue }

                let saLen = Int(buffer[cursor])
                let family = buffer[cursor + 1]

                if family == sa_family_t(AF_INET), mask == 1, cursor + 8 <= total {
                    let octets = (cursor + 4..<cursor + 8).map { String(buffer[$0]) }
                    ip = octets.joined(separator: ".")
                } else if family == afLink, mask == 2, cursor + 8 <= total {
                    let nameLen = Int(buffer[cursor + 5])
                    let addrLen = Int(buffer[cursor + 6])
                    if addrLen == 6, cursor + 8 + nameLen + 6 <= total {
                        let start = cursor + 8 + nameLen
                        let text = (start..<start + 6)
                            .map { String(format: "%02x", buffer[$0]) }
                            .joined(separator: ":")
                        if text != "00:00:00:00:00:00", text != "ff:ff:ff:ff:ff:ff" {
                            mac = text
                        }
                    }
                }

                let step = max(saLen, 4)
                cursor += (step + 3) & ~3
            }

            if let ip, let mac, result[ip] == nil {
                result[ip] = mac
            }
            offset += length
        }
        return result
    }

    /// 第二字节的 bit1 是「本地管理」标志，置位说明是随机化地址（iPhone 的私有 Wi-Fi 地址之类）
    static func isRandom(_ mac: String) -> Bool {
        let parts = mac.split(separator: ":")
        guard parts.count == 3, let first = UInt8(parts[1], radix: 16) else { return false }
        return first & 0x02 != 0
    }

    static func vendor(_ mac: String) -> String? {
        let key = String(mac.replacingOccurrences(of: ":", with: "").uppercased().prefix(6))
        return oui[key]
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