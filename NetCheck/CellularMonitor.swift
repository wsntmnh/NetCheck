import Foundation
import Network
import CoreTelephony

/// 当前出口与 SIM 情况
struct CellularSnapshot: Equatable {
    var pathDescription = "读取中…"
    var isCellular = false
    var isConstrained = false
    var isExpensive = false
    var carriers: [String] = []

    var dataMode: String {
        if isConstrained { return "低数据模式已开启" }
        if isExpensive { return "计时/计流量网络" }
        return "普通"
    }
}

/// 一次信号质量测量结果
struct CellularQuality {
    var sample: LatencySample
    var dnsMs: Double?
    var level: Int      // 0…4 格
    var grade: String
    var advice: String
    var measuredAt = Date()

    var levelText: String { "\(level)/4" }
}

final class CellularMonitor: ObservableObject {
    @Published private(set) var snapshot = CellularSnapshot()
    @Published private(set) var isMeasuring = false
    @Published private(set) var quality: CellularQuality?

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "netcheck.cellular")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let description: String
            if path.status != .satisfied {
                description = "无网络"
            } else if path.usesInterfaceType(.cellular) {
                description = "蜂窝数据"
            } else if path.usesInterfaceType(.wifi) {
                description = "Wi-Fi"
            } else if path.usesInterfaceType(.wiredEthernet) {
                description = "有线网络"
            } else {
                description = "其他接口"
            }
            let cellular = path.usesInterfaceType(.cellular)
            let constrained = path.isConstrained
            let expensive = path.isExpensive

            DispatchQueue.main.async {
                guard let self else { return }
                self.snapshot.pathDescription = description
                self.snapshot.isCellular = cellular
                self.snapshot.isConstrained = constrained
                self.snapshot.isExpensive = expensive
                self.refreshCarriers()
            }
        }
        monitor.start(queue: queue)
        refreshCarriers()
    }

    /// 运营商与制式；双卡会把两张卡都列出来
    func refreshCarriers() {
        let info = CTTelephonyNetworkInfo()
        var list: [String] = []

        if let providers = info.serviceSubscriberCellularProviders {
            let radios = info.serviceCurrentRadioAccessTechnology ?? [:]
            for key in providers.keys.sorted() {
                guard let carrier = providers[key] else { continue }
                let name = carrier.carrierName ?? ""
                let tech = Self.techName(radios[key] ?? "")
                let parts = [name, tech].filter { !$0.isEmpty && $0 != "--" }
                if !parts.isEmpty {
                    list.append(parts.joined(separator: " · "))
                }
            }
        }

        snapshot.carriers = list.isEmpty ? ["未读取到 SIM（可能无卡或飞行模式）"] : list
    }

    /// 测量一次：TCP 往返 12 次 + DNS 解析，据此判断信号强弱
    func measure() {
        guard !isMeasuring else { return }
        isMeasuring = true
        quality = nil

        DispatchQueue.global(qos: .userInitiated).async {
            let sample = Ping.tcp(host: "223.5.5.5", port: 443, count: 12,
                                  interval: 0.12, timeout: 1.2)
            let dns = Ping.dnsTime(host: "www.apple.com") ?? Ping.dnsTime(host: "www.baidu.com")
            let result = Self.grade(sample: sample, dns: dns)

            DispatchQueue.main.async {
                self.quality = result
                self.isMeasuring = false
            }
        }
    }

    private static func grade(sample: LatencySample, dns: Double?) -> CellularQuality {
        let avg = sample.avg
        let jitter = sample.stddev
        let loss = sample.lossRate

        var level = 4
        if sample.times.isEmpty || loss > 0.25 || avg > 260 {
            level = 0
        } else if loss > 0.08 || avg > 170 || jitter > 70 {
            level = 1
        } else if avg > 105 || jitter > 40 {
            level = 2
        } else if avg > 60 || jitter > 20 {
            level = 3
        }

        let grades = ["几乎断网", "偏弱", "一般", "良好", "优秀"]
        let advice: String
        switch level {
        case 0:
            advice = "丢包或延迟已经很严重。先看是不是在地下室、电梯、电梯井这类屏蔽环境；打开飞行模式 10 秒再关闭，会重新搜网。"
        case 1:
            advice = "信号偏弱，典型表现是延迟高、抖动大。尽量靠近窗户或往外走几步；在设置里把 5G 改成「5G 自动」或 4G，弱覆盖下 4G 往往更稳。"
        case 2:
            advice = "能用，但看视频、开会可能会有小卡顿。抖动偏大时，手动锁 4G 通常比在 5G 边缘反复切换更省电也更稳。"
        case 3:
            advice = "信号不错，日常使用没问题。"
        default:
            advice = "信号很好，延迟和抖动都低。"
        }

        var finalAdvice = advice
        if let dns, dns > 300 {
            finalAdvice += " DNS 解析偏慢（\(Int(dns)) ms），可以在 Wi-Fi/蜂窝设置里换成 223.5.5.5 试试。"
        }

        return CellularQuality(sample: sample,
                               dnsMs: dns,
                               level: level,
                               grade: grades[level],
                               advice: finalAdvice)
    }

    private static func techName(_ raw: String) -> String {
        switch raw {
        case CTRadioAccessTechnologyNR, CTRadioAccessTechnologyNRNSA: return "5G"
        case CTRadioAccessTechnologyLTE: return "4G LTE"
        case CTRadioAccessTechnologyWCDMA, CTRadioAccessTechnologyHSDPA,
             CTRadioAccessTechnologyHSUPA, CTRadioAccessTechnologyCDMAEVDORev0,
             CTRadioAccessTechnologyCDMAEVDORevA, CTRadioAccessTechnologyCDMAEVDORevB,
             CTRadioAccessTechnologyeHRPD: return "3G"
        case CTRadioAccessTechnologyGPRS, CTRadioAccessTechnologyEdge,
             CTRadioAccessTechnologyCDMA1x: return "2G"
        default: return raw.isEmpty ? "" : "未知制式"
        }
    }
}