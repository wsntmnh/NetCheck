import Foundation
import Darwin

/// 读本机内核里的 ARP 缓存（IPv4），拿到同一局域网设备的 MAC
/// 原理：sysctl(CTL_NET, PF_ROUTE, ..., NET_RT_FLAGS, RTF_LLINFO)
enum ARPTable {
    /// 内核路由表里的 RTF_LLINFO 项就是 ARP 缓存，不依赖 iOS SDK 的 net/route.h
    private static let rtflLinfo: Int32 = 0x400

    static func entries() -> [String: String] {
        guard let data = dump() else { return [:] }

        var result: [String: String] = [:]
        var offset = 0

        while offset + 32 <= data.count {
            let messageLength = Int(data[offset]) | (Int(data[offset + 1]) << 8)
            guard messageLength >= 40, offset + messageLength <= data.count else { break }

            // rtm_addrs 在 rt_msghdr 偏移 12
            let addrs = Int32(data[offset + 12]) | (Int32(data[offset + 13]) << 8)
                | (Int32(data[offset + 14]) << 16) | (Int32(data[offset + 15]) << 24)

            if let parsed = parseMessage(data, offset: offset, length: messageLength, addrs: addrs),
               !parsed.mac.isEmpty, parsed.mac != "00:00:00:00:00:00",
               !parsed.ip.hasPrefix("0."), !parsed.ip.hasPrefix("127.") {
                result[parsed.ip] = parsed.mac
            }
            offset += messageLength
        }
        return result
    }

    /// 地址区紧跟头部，头部长度随平台变化，这里试几个候选值，用 sa_len/sa_family 自校验
    private static func addressBase(_ data: [UInt8], offset: Int, length: Int) -> Int? {
        for candidate in [88, 92, 96, 84, 100, 80] {
            let index = offset + candidate
            guard index + 8 <= offset + length else { continue }
            if data[index] == 16, data[index + 1] == 2 { return index }   // sockaddr_in
            if data[index] == 20, data[index + 1] == 18 { return index }  // sockaddr_dl
        }
        return nil
    }

    private static func parseMessage(_ data: [UInt8], offset: Int, length: Int, addrs: Int32)
        -> (ip: String, mac: String)? {
        guard let base = addressBase(data, offset: offset, length: length) else { return nil }
        let end = offset + length
        var cursor = base
        var ip: String?
        var mac: String?

        for bit in 0..<8 where (addrs & Int32(1 << bit)) != 0 {
            guard cursor + 2 <= end else { break }
            let size = Int(data[cursor])
            guard size > 0 else { break }

            if bit == 0, size >= 8 {
                ip = "\(data[cursor + 4]).\(data[cursor + 5]).\(data[cursor + 6]).\(data[cursor + 7])"
            } else if bit == 1, size >= 8 {
                let nameLength = Int(data[cursor + 5])
                let addressLength = Int(data[cursor + 6])
                if addressLength == 6, cursor + 8 + nameLength + 6 <= end {
                    let start = cursor + 8 + nameLength
                    mac = (0..<6).map { String(format: "%02X", data[start + $0]) }.joined(separator: ":")
                }
            }
            cursor += (size + 3) & ~3
        }

        guard let ip, let mac else { return nil }
        return (ip, mac)
    }

    private static func dump() -> [UInt8]? {
        // NET_RT_FLAGS = 5，iOS SDK 不导出这个宏，直接写值
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, 5, rtflLinfo]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size + 1024)
        var actual = size + 1024
        guard sysctl(&mib, u_int(mib.count), &buffer, &actual, nil, 0) == 0, actual > 0 else { return nil }
        return Array(buffer[0..<min(actual, buffer.count)])
    }

    /// 手机开「私有 Wi-Fi 地址」时 MAC 的第二位是 2/6/A/E
    static func isRandom(_ mac: String) -> Bool {
        let parts = mac.split(separator: ":")
        guard parts.count == 6, let first = UInt8(parts[0], radix: 16) else { return false }
        return first & 0x02 != 0
    }
}

/// 用 MAC 前 3 字节（OUI）猜厂商，纯本地表，不联网
enum MACVendor {
    private static let table: [String: String] = [
        // Apple
        "000393": "Apple", "000A27": "Apple", "000A95": "Apple", "001B63": "Apple",
        "001EC2": "Apple", "001FF3": "Apple", "0023DF": "Apple", "002500": "Apple",
        "0026BB": "Apple", "3C0754": "Apple", "68AB1E": "Apple", "8C8590": "Apple",
        "A483E7": "Apple", "D0817A": "Apple", "F01898": "Apple", "040CCE": "Apple",
        "5CF938": "Apple", "784F43": "Apple", "9C04EB": "Apple", "B817C2": "Apple",
        "DC2B2A": "Apple", "F45C89": "Apple", "ACBC32": "Apple", "6C19C0": "Apple",
        "84FCFE": "Apple", "503237": "Apple", "2078F0": "Apple", "34C059": "Apple",
        // 三星
        "0012FB": "Samsung", "001599": "Samsung", "001632": "Samsung", "342387": "Samsung",
        "5C0A5B": "Samsung", "781FDB": "Samsung", "8C7712": "Samsung", "C0BDD1": "Samsung",
        "E8508B": "Samsung", "F49F54": "Samsung", "001D25": "Samsung", "38AA3C": "Samsung",
        // 华为 / 荣耀
        "00E0FC": "华为", "04BD88": "华为", "20F3A3": "华为", "4846FB": "华为",
        "5C7D5E": "华为", "70723C": "华为", "8853D4": "华为", "ACE215": "华为",
        "D07AB5": "华为", "F49FF3": "华为", "001882": "华为", "04F938": "华为",
        // 小米 / 红米
        "009EC8": "小米", "04CF8C": "小米", "286C07": "小米", "34CE00": "小米",
        "508F4C": "小米", "640980": "小米", "7811DC": "小米", "8CBEBE": "小米",
        "F0B429": "小米", "2082C0": "小米", "742344": "小米", "98FAE3": "小米",
        // OPPO / vivo
        "5C1A6F": "OPPO", "7C11CB": "OPPO", "94652D": "OPPO", "C0EEFB": "OPPO",
        "3C2EF9": "vivo", "5001D9": "vivo", "843838": "vivo", "E45AA2": "vivo",
        // 路由器 / 网络设备
        "001D0F": "TP-Link", "14CC20": "TP-Link", "30B5C2": "TP-Link", "50C7BF": "TP-Link",
        "54A703": "TP-Link", "60E327": "TP-Link", "A42BB0": "TP-Link", "C025E9": "TP-Link",
        "EC086B": "TP-Link", "F4F26D": "TP-Link", "3460F9": "TP-Link", "98DAC4": "TP-Link",
        "000FE2": "H3C", "3C8C40": "H3C", "70F96D": "H3C", "002389": "H3C",
        "00000C": "Cisco", "001AA1": "Cisco", "001B0C": "Cisco", "002545": "Cisco",
        "2C3F38": "Cisco", "5897BD": "Cisco", "70CA9B": "Cisco", "F02929": "Cisco",
        "00095B": "Netgear", "00146C": "Netgear", "204E7F": "Netgear", "2CB05D": "Netgear",
        "4494FC": "Netgear", "A040A0": "Netgear", "C03F0E": "Netgear", "E46F13": "Netgear",
        "001BFC": "ASUS", "001FC6": "ASUS", "04D4C4": "ASUS", "08606E": "ASUS",
        "1C872C": "ASUS", "2C56DC": "ASUS", "38D547": "ASUS", "AC220B": "ASUS",
        "D850E6": "ASUS", "F832E4": "ASUS",
        "00055D": "D-Link", "000D88": "D-Link", "00179A": "D-Link", "14D64D": "D-Link",
        "1C7EE5": "D-Link", "28107B": "D-Link", "78321B": "D-Link", "B8A386": "D-Link",
        "C8BE19": "D-Link", "F07D68": "D-Link",
        "C83A35": "Tenda", "0495E6": "Tenda", "502B73": "Tenda", "C006C3": "Tenda",
        "D83214": "Tenda",
        "000AEB": "水星", "0C722C": "水星", "50642B": "水星", "A0F3C1": "水星",
        "0418D6": "Ubiquiti", "245A4C": "Ubiquiti", "788A20": "Ubiquiti", "F09FC2": "Ubiquiti",
        "000C42": "MikroTik", "4C5E0C": "MikroTik", "6C3B6B": "MikroTik", "744D28": "MikroTik",
        // 摄像头 / 智能家居
        "4419B6": "海康威视", "4CBD8F": "海康威视", "54C415": "海康威视", "5803FB": "海康威视",
        "A41437": "海康威视", "BCAD28": "海康威视", "C056E3": "海康威视", "C42F90": "海康威视",
        "E0CA3C": "海康威视", "2857BE": "海康威视", "8CE748": "海康威视",
        "3CEF8C": "大华", "4C11BF": "大华", "9002A9": "大华", "A0BD1D": "大华",
        "B44C3B": "大华", "E0508B": "大华", "38AF29": "大华", "9C1463": "大华",
        "240AC4": "乐鑫", "246F28": "乐鑫", "30AEA4": "乐鑫", "3C71BF": "乐鑫",
        "5CCF7F": "乐鑫", "68C63A": "乐鑫", "840D8E": "乐鑫", "8CAAB5": "乐鑫",
        "A4CF12": "乐鑫", "AC67B2": "乐鑫", "B4E62D": "乐鑫", "C44F33": "乐鑫",
        "CC50E3": "乐鑫", "DC4F22": "乐鑫", "ECFABC": "乐鑫", "F4CFA2": "乐鑫",
        // NAS / 电脑
        "001132": "群晖 Synology", "9009D0": "群晖 Synology", "00089B": "威联通 QNAP",
        "245EBE": "威联通 QNAP",
        "001B21": "Intel", "3C970E": "Intel", "8C1645": "Intel", "A4BB6D": "Intel",
        "E4A471": "Intel", "F8633F": "Intel", "00E04C": "Realtek",
        "B827EB": "树莓派", "DCA632": "树莓派", "E45F01": "树莓派", "28CDC1": "树莓派",
        // 电视 / 音箱 / 游戏机
        "3C5AB4": "Google", "546009": "Google", "F4F5D8": "Google", "A47733": "Google",
        "1CF29A": "Google",
        "44650D": "Amazon", "6837E9": "Amazon", "74C246": "Amazon", "A002DC": "Amazon",
        "F0272D": "Amazon", "0C47C9": "Amazon",
        "0013A9": "Sony", "30F9ED": "Sony", "78843C": "Sony", "FC0FE6": "Sony",
        "001C62": "LG", "2C54CF": "LG", "58A2B5": "LG", "A816B2": "LG", "C4366C": "LG",
        "000E58": "Sonos", "5CAAFD": "Sonos", "B8E937": "Sonos",
        "0009BF": "Nintendo", "58BDA3": "Nintendo", "98B6E9": "Nintendo",
        // 打印机
        "000085": "Canon", "888717": "Canon", "001E0B": "HP", "3CD92B": "HP",
        "9CB654": "HP", "000048": "Epson", "44D244": "Epson", "008077": "Brother"
    ]

    static func vendor(for mac: String) -> String? {
        let key = mac.replacingOccurrences(of: ":", with: "")
        guard key.count >= 6 else { return nil }
        return table[String(key.prefix(6)).uppercased()]
    }

    /// 从厂商再猜一次类型，比只靠端口准
    static func kind(for mac: String) -> LANDevice.Kind? {
        guard let name = vendor(for: mac) else { return nil }
        if ["海康威视", "大华", "乐鑫"].contains(name) { return .camera }
        if ["TP-Link", "H3C", "Cisco", "Netgear", "ASUS", "D-Link", "Tenda", "水星",
            "Ubiquiti", "MikroTik"].contains(name) { return .router }
        if ["Apple", "三星", "华为", "小米", "OPPO", "vivo"].contains(name) { return .phone }
        if ["群晖 Synology", "威联通 QNAP", "Intel", "Realtek", "树莓派"].contains(name) { return .computer }
        if ["Sony", "LG", "Sonos", "Google", "Nintendo"].contains(name) { return .tv }
        if ["Amazon"].contains(name) { return .cast }
        if ["Canon", "HP", "Epson", "Brother"].contains(name) { return .printer }
        return nil
    }
}