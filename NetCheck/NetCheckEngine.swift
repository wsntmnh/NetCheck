import Foundation
import Combine

enum CheckLevel {
    case good, warn, bad

    var title: String {
        switch self {
        case .good: return "良好"
        case .warn: return "一般"
        case .bad: return "较差"
        }
    }
}

struct Finding: Identifiable {
    let id = UUID()
    var level: CheckLevel
    var title: String
    var detail: String
}

struct DnsEntry: Identifiable {
    var id: String { host }
    var host: String
    var ms: Double?
}

struct Report {
    var snapshot: NetworkInfo.Snapshot
    var gatewaySample: LatencySample
    var externalSample: LatencySample
    var dnsAverage: Double?
    var dnsDetail: [DnsEntry]
    var score: Int
    var level: CheckLevel
    var headline: String
    var findings: [Finding]
    var suggestions: [String]
    var finishedAt = Date()
}

final class NetCheckEngine: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var stage: String = "准备就绪"
    @Published private(set) var report: Report?

    @MainActor
    func run() async {
        guard !isRunning else { return }
        isRunning = true
        progress = 0
        report = nil

        stage = "读取本机网络参数"
        let snapshot = NetworkInfo.current()
        progress = 0.08

        guard let ip = snapshot.ip, let mask = snapshot.netmask, let gateway = snapshot.gateway else {
            stage = "没有读取到 Wi-Fi 地址"
            let empty = LatencySample(times: [], lost: 40)
            let failed = Report(snapshot: snapshot,
                                gatewaySample: empty,
                                externalSample: empty,
                                dnsAverage: nil,
                                dnsDetail: [],
                                score: 0,
                                level: .bad,
                                headline: "当前没有连上 Wi-Fi，请先连接要排查的网络再测",
                                findings: [Finding(level: .bad, title: "未连接 Wi-Fi",
                                                   detail: "App 只在连着 Wi-Fi 时才能测到网关。用蜂窝数据或没授权本地网络都会是这个结果。")],
                                suggestions: ["连上 Wi-Fi 后重新检测", "如果刚拒绝了「本地网络」权限，去 设置 → 隐私 → 本地网络 里打开"])
            report = failed
            isRunning = false
            return
        }

        // MARK: 网关（无线最后一跳）
        stage = "测网关 \(gateway) · 40 次"
        var gatewaySample = await Task.detached(priority: .userInitiated) {
            Ping.icmp(host: gateway, count: 40, interval: 0.1, timeout: 1.0)
        }.value
        progress = 0.5

        // 主网关全丢时，试同网段的 .254（有些路由不是 .1）
        if gatewaySample.isEmpty,
           let alternative = NetworkInfo.alternateGateway(ip: ip, mask: mask),
           alternative != gateway {
            stage = "换网关 \(alternative) 再试"
            let second = await Task.detached(priority: .userInitiated) {
                Ping.icmp(host: alternative, count: 40, interval: 0.1, timeout: 1.0)
            }.value
            if !second.isEmpty {
                gatewaySample = second
            }
        }

        // MARK: 外网（宽带 / VPN / 运营商）
        stage = "测外网连通 · 20 次"
        let externalSample = await Task.detached(priority: .userInitiated) {
            Ping.tcp(host: "223.5.5.5", port: 443, count: 20, interval: 0.1, timeout: 1.2)
        }.value
        progress = 0.82

        // MARK: DNS
        stage = "测 DNS 解析"
        let dnsHosts = ["www.baidu.com", "www.qq.com", "www.apple.com"]
        let rawDns: [(String, Double?)] = await Task.detached(priority: .userInitiated) {
            dnsHosts.map { host in (host, Ping.dnsTime(host: host)) }
        }.value
        progress = 1

        let successes = rawDns.compactMap { $0.1 }
        let dnsAverage = successes.isEmpty ? nil : successes.reduce(0, +) / Double(successes.count)

        let built = Self.evaluate(snapshot: snapshot,
                                  gateway: gatewaySample,
                                  external: externalSample,
                                  dnsAverage: dnsAverage,
                                  dnsDetail: rawDns)
        stage = "完成"
        report = built
        isRunning = false
    }

    // MARK: - 评估
    @MainActor
    static func evaluate(snapshot: NetworkInfo.Snapshot,
                         gateway: LatencySample,
                         external: LatencySample,
                         dnsAverage: Double?,
                         dnsDetail: [(String, Double?)]) -> Report {
        var findings: [Finding] = []
        var suggestions: [String] = []
        var score = 100.0

        // 1. 网关：这是判断「Wi-Fi 自身有没有问题」的唯一硬指标
        let gateBad = gateway.lossRate > 0.15 || gateway.maxValue > 120 || gateway.spikeCount >= 6
        let gateWarn = !gateBad && (gateway.lossRate > 0 || gateway.maxValue > 60 || gateway.spikeCount >= 2)

        if gateway.isEmpty {
            findings.append(Finding(level: .bad, title: "网关完全不通",
                                    detail: "40 次探测全部失败。可能被路由器隔离（AP 隔离 / 访客网络），也可能是本机网络权限被限制。"))
            suggestions.append("换成主 Wi-Fi 再测；访客网络和酒店网络通常会隔离设备，测不了网关")
            score -= 45
        } else {
            if gateBad {
                findings.append(Finding(level: .bad, title: "无线最后一跳不稳定",
                                        detail: "网关延迟 max \(fmt(gateway.maxValue)) ms、p95 \(fmt(gateway.p95)) ms、抖动 \(fmt(gateway.stddev)) ms，超过 30ms 的尖峰 \(gateway.spikeCount) 次。这一段慢，问题就在 Wi-Fi 本身，不在宽带。"))
                score -= 30
            } else if gateWarn {
                findings.append(Finding(level: .warn, title: "最后一跳有轻微波动",
                                        detail: "网关 max \(fmt(gateway.maxValue)) ms、抖动 \(fmt(gateway.stddev)) ms。日常刷网页没感觉，但打游戏、开会可能会偶尔一顿。"))
                score -= 12
            } else {
                findings.append(Finding(level: .good, title: "无线最后一跳很稳",
                                        detail: "网关平均 \(fmt(gateway.avg)) ms、max \(fmt(gateway.maxValue)) ms、抖动 \(fmt(gateway.stddev)) ms，没有明显尖峰。"))
            }
            if gateway.lossRate > 0 {
                findings.append(Finding(level: gateway.lossRate > 0.15 ? .bad : .warn,
                                        title: "网关丢包 \(Int(gateway.lossRate * 100))%",
                                        detail: "丢包 \(gateway.lost)/\(gateway.sent) 次。无线丢包多半是信号弱、干扰或距离太远。"))
                score -= gateway.lossRate * 40
            }
        }

        // 2. 外网：网关好、外网差 → 宽带/VPN/DNS
        if external.isEmpty {
            findings.append(Finding(level: .warn, title: "外网探测失败",
                                    detail: "对 223.5.5.5:443 的 20 次连接全部失败。如果是校园网/公司网，可能是出网被限制；也可能开着代理把它劫持了。"))
            score -= 20
        } else {
            if external.lossRate > 0.1 || external.p95 > 150 {
                findings.append(Finding(level: .warn, title: "外网链路偏慢",
                                        detail: "外网 p95 \(fmt(external.p95)) ms、丢包 \(Int(external.lossRate * 100))%。网关正常而这一段差，问题在宽带、运营商或代理/VPN。"))
                score -= 15
            } else {
                findings.append(Finding(level: .good, title: "外网链路正常",
                                        detail: "外网平均 \(fmt(external.avg)) ms、p95 \(fmt(external.p95)) ms。"))
            }
        }

        // 3. DNS
        if let dns = dnsAverage {
            if dns > 200 {
                findings.append(Finding(level: .warn, title: "DNS 解析偏慢",
                                        detail: "三个域名平均 \(fmt(dns)) ms。首次打开网页的「白屏等一会儿」多半是它。"))
                suggestions.append("把 DNS 换成 223.5.5.5（阿里）或 119.29.29.29（腾讯），或在路由器上改")
                score -= 12
            } else if dns > 80 {
                findings.append(Finding(level: .warn, title: "DNS 解析一般",
                                        detail: "平均 \(fmt(dns)) ms，能用但不算快。"))
                score -= 5
            } else {
                findings.append(Finding(level: .good, title: "DNS 解析很快",
                                        detail: "平均 \(fmt(dns)) ms。"))
            }
        } else {
            findings.append(Finding(level: .warn, title: "DNS 解析全部失败",
                                    detail: "三个域名都没解析出来，可能 DNS 被拦截或断网。"))
            score -= 15
        }

        // 4. 结论与建议
        var headline = "网络状态良好，卡顿更可能来自服务端或对端"
        var level: CheckLevel = .good

        if gateway.isEmpty {
            headline = "网关完全不通，先检查本地网络权限或路由器隔离"
            level = .bad
            score = min(score, 30)
        } else if gateBad {
            headline = "问题在 Wi-Fi 最后一跳，先别怀疑宽带"
            level = .bad
            suggestions.insert("把路由器 5GHz 固定到 149 信道、频宽 80MHz（别用 auto，auto 常挑到和邻居重叠的 36-64）", at: 0)
            suggestions.insert("关掉 AirDrop / 隔空播放接收、Windows 邻近共享：它们会让网卡周期性跳到别的信道，造成每 0.5 秒一次的延迟尖峰", at: 1)
            suggestions.insert("靠近路由器再看一次上面的抖动数字，判断是不是距离/穿墙导致", at: 2)
            if gateway.spikeCount >= 6 {
                suggestions.append("如果尖峰非常规律（约每半秒一次），基本就是上面那条「跳信道」的特征，不是宽带问题")
            }
        } else if !external.isEmpty && (external.lossRate > 0.1 || external.p95 > 150) {
            headline = "Wi-Fi 没问题，慢在宽带 / VPN / DNS 这一段"
            level = .warn
            suggestions.insert("先把 VPN、加速器、代理全关掉再测一次，对比 p95 变化", at: 0)
            suggestions.insert("用网线直连光猫测同一组数据，排除路由器和无线", at: 1)
            if let dns = dnsAverage, dns > 120 {
                suggestions.append("DNS 换 223.5.5.5 或 119.29.29.29")
            }
        } else if let dns = dnsAverage, dns > 200 {
            headline = "链路正常，但 DNS 拖慢了首次打开"
            level = .warn
        }

        score = max(0, min(100, score))

        if suggestions.isEmpty {
            suggestions.append("这台网络暂时没有明显问题；如果某个 App 仍卡，多半是它自己的服务端慢")
        }
        suggestions.append("iOS 拿不到信道、频宽、邻居 AP 和噪声数据（系统不开放），上面的信道建议属于经验规则，最终仍要在路由器里改并复测")

        return Report(snapshot: snapshot,
                      gatewaySample: gateway,
                      externalSample: external,
                      dnsAverage: dnsAverage,
                      dnsDetail: dnsDetail.map { DnsEntry(host: $0.0, ms: $0.1) },
                      score: Int(score.rounded()),
                      level: level,
                      headline: headline,
                      findings: findings,
                      suggestions: suggestions)
    }

    static func fmt(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}