import Foundation
import Network
import CoreTelephony

/// 一张 SIM 卡的公开信息
struct CarrierSlot: Identifiable, Equatable {
    var id: String
    var name: String
    var tech: String
    var mccmnc: String
    var country: String

    var summary: String {
        [name, tech].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct PathEvent: Identifiable {
    let id = UUID()
    var date: Date
    var text: String
}

/// 当前出口与 SIM 情况
struct CellularSnapshot: Equatable {
    var pathDescription = "读取中…"
    var isCellular = false
    var isConstrained = false
    var isExpensive = false
    var carriers: [CarrierSlot] = []

    var dataMode: String {
        if isConstrained { return "低数据模式" }
        if isExpensive { return "计流量/计时网络" }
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
}

/// 历史记录
struct CellularRecord: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var grade: String
    var level: Int
    var avg: Double
    var jitter: Double
    var loss: Double
    var carrier: String
    var download: Double?
    var upload: Double?
}

final class CellularMonitor: ObservableObject {
    @Published private(set) var snapshot = CellularSnapshot()
    @Published private(set) var isMeasuring = false
    @Published private(set) var quality: CellularQuality?

    // 实时监测
    @Published private(set) var isMonitoring = false
    @Published private(set) var liveSamples: [Double?] = []
    @Published private(set) var liveLoss = 0
    @Published private(set) var liveTotal = 0

    // 连接事件
    @Published private(set) var events: [PathEvent] = []

    // DNS 对比 / 测速
    @Published private(set) var dnsResults: [DNSResult] = []
    @Published private(set) var isTestingDNS = false
    @Published private(set) var speed: SpeedResult?
    @Published private(set) var isSpeedTesting = false

    // 历史
    @Published private(set) var history: [CellularRecord] = []

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "netcheck.cellular")
    private let liveQueue = DispatchQueue(label: "netcheck.cellular.live")
    private var liveTimer: DispatchSourceTimer?
    private var lastPath = ""

    init() {
        loadHistory()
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
                if self.lastPath != description {
                    self.lastPath = description
                    self.events.insert(PathEvent(date: Date(), text: "切换到 \(description)"), at: 0)
                    if self.events.count > 12 { self.events.removeLast() }
                }
            }
        }
        monitor.start(queue: queue)
        refreshCarriers()
    }

    deinit {
        liveTimer?.cancel()
    }

    // MARK: - SIM

    func refreshCarriers() {
        let info = CTTelephonyNetworkInfo()
        var slots: [CarrierSlot] = []

        if let providers = info.serviceSubscriberCellularProviders {
            let radios = info.serviceCurrentRadioAccessTechnology ?? [:]
            for key in providers.keys.sorted() {
                guard let carrier = providers[key] else { continue }
                let name = carrier.carrierName ?? ""
                let mcc = carrier.mobileCountryCode ?? ""
                let mnc = carrier.mobileNetworkCode ?? ""
                let country = carrier.isoCountryCode ?? ""
                let tech = Self.techName(radios[key] ?? "")
                if name.isEmpty && tech.isEmpty { continue }
                slots.append(CarrierSlot(id: key,
                                         name: name.isEmpty ? "未知运营商" : name,
                                         tech: tech,
                                         mccmnc: mcc.isEmpty ? "—" : "\(mcc)-\(mnc)",
                                         country: country.isEmpty ? "—" : country))
            }
        }

        if slots.isEmpty {
            slots.append(CarrierSlot(id: "none", name: "未读取到 SIM", tech: "无卡或飞行模式", mccmnc: "—", country: "—"))
        }
        snapshot.carriers = slots
    }

    // MARK: - 单次测量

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
                self.appendHistory(result)
            }
        }
    }

    // MARK: - 实时监测

    func startLiveMonitor(duration: TimeInterval = 30) {
        guard !isMonitoring else { return }
        isMonitoring = true
        liveSamples = []
        liveLoss = 0
        liveTotal = 0

        let ticks = Int(duration)
        var index = 0
        let timer = DispatchSource.makeTimerSource(queue: liveQueue)
        timer.schedule(deadline: .now(), repeating: 1.0)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if index >= ticks {
                timer.cancel()
                DispatchQueue.main.async { self.isMonitoring = false }
                return
            }
            index += 1
            let sample = Ping.tcp(host: "223.5.5.5", port: 443, count: 1, interval: 0, timeout: 0.9)
            let value = sample.times.first
            DispatchQueue.main.async {
                self.liveSamples.append(value)
                self.liveTotal += 1
                if value == nil { self.liveLoss += 1 }
            }
        }
        liveTimer = timer
        timer.resume()
    }

    func stopLiveMonitor() {
        liveTimer?.cancel()
        liveTimer = nil
        isMonitoring = false
    }

    // MARK: - DNS 与测速

    func testDNS() {
        guard !isTestingDNS else { return }
        isTestingDNS = true
        DispatchQueue.global(qos: .userInitiated).async {
            let results = DNSTester.test()
            DispatchQueue.main.async {
                self.dnsResults = results.sorted { ($0.ms ?? .greatestFiniteMagnitude) < ($1.ms ?? .greatestFiniteMagnitude) }
                self.isTestingDNS = false
            }
        }
    }

    func runSpeed() {
        guard !isSpeedTesting else { return }
        isSpeedTesting = true
        speed = nil
        Task {
            let result = await SpeedTest.run()
            await MainActor.run {
                self.speed = result
                self.isSpeedTesting = false
                if !self.history.isEmpty {
                    self.history[0].download = result.download
                    self.history[0].upload = result.upload
                    self.saveHistory()
                }
            }
        }
    }

    // MARK: - 历史

    private func appendHistory(_ result: CellularQuality) {
        let record = CellularRecord(date: Date(),
                                    grade: result.grade,
                                    level: result.level,
                                    avg: result.sample.avg,
                                    jitter: result.sample.stddev,
                                    loss: result.sample.lossRate,
                                    carrier: snapshot.carriers.first?.summary ?? "—",
                                    download: nil,
                                    upload: nil)
        history.insert(record, at: 0)
        if history.count > 20 { history.removeLast() }
        saveHistory()
    }

    private func saveHistory() {
        guard let data = try? JSONEncoder().encode(history) else { return }
        UserDefaults.standard.set(data, forKey: "netcheck.cellular.history")
    }

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: "netcheck.cellular.history"),
              let list = try? JSONDecoder().decode([CellularRecord].self, from: data) else { return }
        history = list
    }

    // MARK: - 评级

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
            advice = "丢包或延迟已经很严重。先看是不是在地下室、电梯这类屏蔽环境；打开飞行模式 10 秒再关闭，会重新搜网。"
        case 1:
            advice = "信号偏弱，典型表现是延迟高、抖动大。尽量靠窗或往外走几步；把 5G 改成「5G 自动」或 4G，弱覆盖下 4G 往往更稳。"
        case 2:
            advice = "能用，但看视频、开会可能有小卡顿。抖动偏大时手动锁 4G，通常比在 5G 边缘反复切换更省电也更稳。"
        case 3:
            advice = "信号不错，日常使用没问题。"
        default:
            advice = "信号很好，延迟和抖动都低。"
        }

        var finalAdvice = advice
        if let dns, dns > 300 {
            finalAdvice += " DNS 解析偏慢（\(Int(dns)) ms），可以在下面比一下几家公共 DNS。"
        }

        return CellularQuality(sample: sample,
                               dnsMs: dns,
                               level: level,
                               grade: grades[level],
                               advice: finalAdvice)
    }

    static func techName(_ raw: String) -> String {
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