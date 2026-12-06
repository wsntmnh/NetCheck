import Foundation
import Darwin

/// 局域网里被找到的一台设备
struct LANDevice: Identifiable, Equatable {
    enum Kind: String {
        case router = "路由器 / 网关"
        case phone = "iPhone / iPad"
        case computer = "电脑 / NAS"
        case printer = "打印机"
        case tv = "电视 / 音箱"
        case cast = "投屏设备"
        case camera = "摄像头 / 智能设备"
        case unknown = "未知设备"

        var symbol: String {
            switch self {
            case .router: return "wifi.router"
            case .phone: return "iphone"
            case .computer: return "desktopcomputer"
            case .printer: return "printer"
            case .tv: return "appletv"
            case .cast: return "airplayvideo"
            case .camera: return "video"
            case .unknown: return "questionmark.circle"
            }
        }
    }

    var id: String { ip }
    var ip: String
    var name: String?
    var ports: [Int]
    var kind: Kind
    var serviceType: String?
    var latency: Double?
    var hostname: String?       // 反向 DNS
    var netbiosName: String?    // NetBIOS 计算机名
    var workgroup: String?      // NetBIOS 工作组
    var upnpName: String?       // UPnP 友好名
    var upnpVendor: String?     // UPnP 厂商
    var upnpModel: String?      // UPnP 型号
    var httpTitle: String?      // 网页标题
    var httpServer: String?     // HTTP Server 头
    var sshBanner: String?      // SSH 版本串
    var mac: String?            // ARP 表里的物理地址
    var macVendor: String?      // 按 OUI 查到的厂商
    var isNew: Bool = false

    var displayName: String {
        for candidate in [name, upnpName, netbiosName, hostname] {
            if let candidate, !candidate.isEmpty { return candidate }
        }
        return kind.rawValue
    }

    /// 列表里的第二行补充信息
    var detailHint: String {
        if let httpTitle, !httpTitle.isEmpty { return httpTitle }
        if let upnpModel, !upnpModel.isEmpty { return upnpModel }
        if let upnpVendor, !upnpVendor.isEmpty { return upnpVendor }
        return ""
    }

    var latencyText: String {
        guard let latency else { return "—" }
        return String(format: "%.0f ms", latency)
    }
}

/// 扫描同一 Wi-Fi 下的设备：先听 Bonjour 广播拿名字，再并行试探常见端口
final class LANScanner: ObservableObject {
    @Published private(set) var devices: [LANDevice] = []
    @Published private(set) var isScanning = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var stage = "点「扫描」发现同一个 Wi-Fi 下的设备"
    @Published private(set) var subnet = ""
    @Published private(set) var lastScanAt: Date?
    @Published private(set) var newCount: Int = 0
    @Published private(set) var stageDetail = ""

    private var upnpMap: [String: UPnPDiscovery.Info] = [:]
    private var knownBefore: Set<String> = []
    private static let knownKey = "netcheck.lan.known"
    private static let lastScanKey = "netcheck.lan.lastscan"

    private var lookup: BonjourLookup?
    private var cancelled = false
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "netcheck.probe"
        queue.maxConcurrentOperationCount = 32
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// 第一轮只摸这几个最可能应答的端口，先把「有设备」找出来
    private static let quickPorts: [Int] = [80, 443, 445, 62078, 9100, 22, 554]
    /// 第二轮再补充，用来判断设备类型
    private static let extraPorts: [Int] = [21, 23, 53, 139, 515, 631, 1883, 3306, 3389,
                                            5000, 5432, 5900, 7000, 7547, 8008, 8009,
                                            8080, 8123, 9000, 32400]

    func cancel() {
        guard isScanning else { return }
        cancelled = true
        queue.cancelAllOperations()
        lookup?.cancel()
        lookup = nil
        isScanning = false
        stage = "已取消"
    }

    func scan() {
        guard !isScanning else { return }
        let snapshot = NetworkInfo.current()
        guard let ip = snapshot.ip, let mask = snapshot.netmask,
              let hosts = Self.hostList(ip: ip, mask: mask) else {
            stage = "没连上 Wi-Fi，先连 Wi-Fi 再扫"
            return
        }

        cancelled = false
        isScanning = true
        devices = []
        upnpMap = [:]
        newCount = 0
        stageDetail = ""
        progress = 0
        subnet = "\(ip) · \(mask)"
        stage = "正在听 Bonjour 与 UPnP 广播…"
        knownBefore = Set(UserDefaults.standard.stringArray(forKey: Self.knownKey) ?? [])

        let upnp = UPnPDiscovery()
        upnp.start(seconds: 2.3) { [weak self] info in
            self?.upnpMap = info
        }

        let lookup = BonjourLookup()
        self.lookup = lookup
        lookup.start(seconds: 2.5) { [weak self] mapping in
            guard let self, !self.cancelled else { return }
            self.stage = "扫描 \(hosts.count) 个地址…"
            self.runProbe(hosts: hosts, gateway: snapshot.gateway, serviceMap: mapping)
        }
    }

    private func runProbe(hosts: [String],
                          gateway: String?,
                          serviceMap: [String: (name: String, type: String)]) {
        let lock = NSLock()
        let found = Box<[String: (ports: [Int], latency: Double)]>([:])
        let group = DispatchGroup()
        let total = max(hosts.count, 1)
        let finished = Box(0)

        for host in hosts {
            group.enter()
            queue.addOperation { [weak self] in
                guard let self, !self.cancelled else {
                    group.leave()
                    return
                }
                let quick = Self.probe(host: host, ports: Self.quickPorts, timeout: 0.15)
                var ports = quick.ports
                if !quick.ports.isEmpty {
                    // 只有活着的设备才做第二轮，省掉绝大多数等待
                    let extra = Self.probe(host: host, ports: Self.extraPorts, timeout: 0.18)
                    ports.append(contentsOf: extra.ports)
                }

                lock.lock()
                if !ports.isEmpty {
                    found.value[host] = (Array(Set(ports)).sorted(), quick.latency)
                }
                lock.unlock()

                DispatchQueue.main.async {
                    finished.value += 1
                    let ratio = Double(finished.value) / Double(total)
                    // 进度少报几次，别用 254 次刷新拖住界面
                    if ratio - self.progress > 0.005 || ratio >= 1 {
                        self.progress = min(1, ratio)
                    }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self, !self.cancelled else { return }
            self.finish(gateway: gateway, serviceMap: serviceMap, raw: found.value)
        }
    }

    private func finish(gateway: String?,
                        serviceMap: [String: (name: String, type: String)],
                        raw: [String: (ports: [Int], latency: Double)]) {
        var list: [LANDevice] = []
        for (host, info) in raw {
            let service = serviceMap[host]
            let upnp = upnpMap[host]
            list.append(LANDevice(ip: host,
                                  name: service?.name,
                                  ports: info.ports,
                                  kind: Self.kind(ports: info.ports, service: service?.type),
                                  serviceType: service?.type,
                                  latency: info.latency,
                                  hostname: nil,
                                  netbiosName: nil,
                                  workgroup: nil,
                                  upnpName: upnp?.friendlyName.isEmpty == false ? upnp?.friendlyName : nil,
                                  upnpVendor: upnp?.manufacturer.isEmpty == false ? upnp?.manufacturer : nil,
                                  upnpModel: upnp?.model.isEmpty == false ? upnp?.model : nil,
                                  httpTitle: nil,
                                  httpServer: upnp?.server.isEmpty == false ? upnp?.server : nil,
                                  sshBanner: nil))
        }
        if let gateway, !list.contains(where: { $0.ip == gateway }) {
            let upnp = upnpMap[gateway]
            list.append(LANDevice(ip: gateway,
                                  name: serviceMap[gateway]?.name ?? "路由器",
                                  ports: [],
                                  kind: .router,
                                  serviceType: serviceMap[gateway]?.type,
                                  latency: nil,
                                  hostname: nil,
                                  netbiosName: nil,
                                  workgroup: nil,
                                  upnpName: upnp?.friendlyName.isEmpty == false ? upnp?.friendlyName : nil,
                                  upnpVendor: upnp?.manufacturer.isEmpty == false ? upnp?.manufacturer : nil,
                                  upnpModel: upnp?.model.isEmpty == false ? upnp?.model : nil,
                                  httpTitle: nil,
                                  httpServer: upnp?.server.isEmpty == false ? upnp?.server : nil,
                                  sshBanner: nil))
        }
        list.sort { (NetworkInfo.ipv4ToUInt($0.ip) ?? 0) < (NetworkInfo.ipv4ToUInt($1.ip) ?? 0) }

        // 探测过的设备一定会留下 ARP 记录，扫完再读
        let arp = ARPTable.entries()
        var hits = 0
        for index in list.indices {
            guard let mac = arp[list[index].ip] else { continue }
            list[index].mac = mac
            list[index].macVendor = MACVendor.vendor(for: mac)
            hits += 1
        }

        stage = hits > 0 ? "补全设备信息…" : "补全设备信息…（ARP 表未放开）"
        enrich(list)
    }

    /// 对活着的设备补主机名、NetBIOS、网页标题、SSH 版本
    private func enrich(_ list: [LANDevice]) {
        guard !list.isEmpty else {
            commit([], gateway: nil)
            return
        }
        var snapshot = list
        // 别让补全拖太久，最多处理 24 台
        let targets = Array(list.indices.filter { !list[$0].ports.isEmpty }.prefix(24))

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 10
            queue.qualityOfService = .userInitiated
            let lock = NSLock()
            let group = DispatchGroup()

            for index in targets {
                let device = list[index]
                group.enter()
                queue.addOperation {
                    let hostname = Self.reverseName(device.ip)
                    let netbios = NetBIOSLookup.query(host: device.ip)
                    var page: HTTPProbe.PageInfo?
                    if device.ports.contains(80) {
                        page = HTTPProbe.page(host: device.ip, port: 80)
                    } else if device.ports.contains(8080) {
                        page = HTTPProbe.page(host: device.ip, port: 8080)
                    }
                    var banner: String?
                    if device.ports.contains(22) {
                        banner = HTTPProbe.banner(host: device.ip, port: 22)
                    }

                    lock.lock()
                    snapshot[index].hostname = hostname
                    snapshot[index].netbiosName = netbios?.machine
                    snapshot[index].workgroup = netbios?.group
                    snapshot[index].httpTitle = page?.title
                    snapshot[index].httpServer = page?.server ?? snapshot[index].httpServer
                    snapshot[index].sshBanner = banner
                    lock.unlock()
                    group.leave()
                }
            }

            // 反解可能慢，最多等 6 秒，剩下的先显示出去
            _ = group.wait(timeout: .now() + 6)

            lock.lock()
            let result = snapshot
            lock.unlock()

            DispatchQueue.main.async {
                self.commit(result, gateway: nil)
            }
        }
    }

    private func commit(_ list: [LANDevice], gateway: String?) {
        guard !cancelled else { return }
        var final = list
        let arp = ARPTable.entries()
        for index in final.indices {
            guard let mac = arp[final[index].ip] else { continue }
            final[index].mac = mac
            let vendor = MACVendor.vendor(for: mac)
            final[index].macVendor = vendor
            if final[index].kind == .unknown || final[index].kind == .camera,
               let guess = MACVendor.kind(for: mac), guess != final[index].kind {
                final[index].kind = guess
            }
            if final[index].name == nil, let vendor {
                final[index].name = vendor
            }
        }
        var fresh = 0
        for index in final.indices {
            let isNew = !knownBefore.isEmpty && !knownBefore.contains(final[index].ip)
            final[index].isNew = isNew
            if isNew { fresh += 1 }
        }
        devices = final
        newCount = fresh
        isScanning = false
        progress = 1
        lastScanAt = Date()
        UserDefaults.standard.set(final.map(\.ip), forKey: Self.knownKey)
        UserDefaults.standard.set(lastScanAt?.timeIntervalSince1970 ?? 0, forKey: Self.lastScanKey)

        let count = final.count
        stageDetail = final.filter { $0.kind != .router }.count.description + " 台非网关"
        if count == 0 {
            stage = "没扫到设备，可能开了访客网络隔离"
        } else if count == 1 && final[0].kind == .router {
            stage = "只看到网关，可能开了访客网络隔离"
        } else if fresh > 0 {
            stage = "发现 \(count) 台设备，\(fresh) 台是新出现的"
        } else {
            stage = "发现 \(count) 台设备"
        }
    }

    // MARK: - 反向 DNS

    static func reverseName(_ ip: String) -> String? {
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return nil }

        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getnameinfo(sa, socklen_t(MemoryLayout<sockaddr_in>.size),
                            &host, socklen_t(host.count),
                            nil, 0, NI_NAMEREQD)
            }
        }
        guard result == 0 else { return nil }
        let name = String(cString: host)
        guard !name.isEmpty, name != ip else { return nil }
        return String(name.prefix(60))
    }

    /// 导出成纯文本，发给别人或存起来
    func exportText() -> String {
        var lines = ["网络体检 · 本网设备扫描", "子网 \(subnet)", "时间 \(Date().formatted(date: .numeric, time: .standard))", ""]
        for device in devices {
            var parts = ["- \(device.ip)", device.displayName, device.kind.rawValue]
            if !device.ports.isEmpty { parts.append("端口 " + device.ports.map(String.init).joined(separator: ",")) }
            if let mac = device.mac { parts.append("MAC " + mac) }
            if let vendor = device.macVendor { parts.append(vendor) }
            if device.isNew { parts.append("新设备") }
            if let mac = device.mac { parts.append("MAC " + mac) }
            lines.append(parts.joined(separator: " | "))
            if let vendor = device.macVendor, !vendor.isEmpty { lines.append("    厂商（OUI）：\(vendor)") }
            if let title = device.httpTitle, !title.isEmpty { lines.append("    网页标题：\(title)") }
            if let model = device.upnpModel, !model.isEmpty { lines.append("    型号：\(model)") }
            if let vendor = device.upnpVendor, !vendor.isEmpty { lines.append("    厂商：\(vendor)") }
            if let group = device.workgroup, !group.isEmpty { lines.append("    工作组：\(group)") }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 地址枚举

    /// 只扫本机所在的 /24，掩码再大也不往外扩
    static func hostList(ip: String, mask: String) -> [String]? {
        guard let ipValue = NetworkInfo.ipv4ToUInt(ip),
              let maskValue = NetworkInfo.ipv4ToUInt(mask), maskValue != 0 else { return nil }
        let effective = (~maskValue) > 0xFF ? UInt32(0xFFFFFF00) : maskValue
        let network = ipValue & effective
        let broadcast = network | ~effective
        guard broadcast > network + 1 else { return nil }

        var hosts: [String] = []
        var current = network + 1
        while current < broadcast {
            let text = NetworkInfo.uintToIPv4(current)
            if text != ip { hosts.append(text) }
            current += 1
        }
        return hosts
    }

    // MARK: - 端口探测

    static func probe(host: String, ports: [Int], timeout: TimeInterval)
        -> (ports: [Int], latency: Double) {
        var open: [Int] = []
        var latency: Double = 0
        for port in ports {
            let started = Date()
            if canConnect(host: host, port: port, timeout: timeout) {
                open.append(port)
                if latency == 0 {
                    latency = Date().timeIntervalSince(started) * 1000
                }
                if open.count >= 2 { break }
            }
        }
        return (open, latency)
    }

    private static func canConnect(host: String, port: Int, timeout: TimeInterval) -> Bool {
        guard let fd = connectSocket(host: host, port: port, timeout: timeout) else { return false }
        close(fd)
        return true
    }

    /// 建一条能用的连接，调用方负责 close
    static func connectSocket(host: String, port: Int, timeout: TimeInterval) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port)).bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else {
            close(fd)
            return nil
        }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        if result == 0 { return fd }
        guard errno == EINPROGRESS else {
            close(fd)
            return nil
        }

        var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&descriptor, 1, Int32(timeout * 1000)) > 0 else {
            close(fd)
            return nil
        }

        var soError: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &length)
        guard soError == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    // MARK: - 设备类型推断

    static func kind(ports: [Int], service: String?) -> LANDevice.Kind {
        let type = service ?? ""
        if type.contains("airplay") || type.contains("raop") { return .tv }
        if type.contains("googlecast") { return .cast }
        if type.contains("ipp") || type.contains("printer") { return .printer }
        if type.contains("smb") { return .computer }
        if type.contains("ssh") { return .computer }
        if type.contains("hap") { return .camera }

        if ports.contains(62078) { return .phone }
        if ports.contains(32400) { return .tv }
        if ports.contains(8123) || ports.contains(1883) { return .camera }
        if ports.contains(3389) || ports.contains(5900) { return .computer }
        if ports.contains(21) || ports.contains(23) { return .computer }
        if ports.contains(9100) || ports.contains(631) || ports.contains(515) { return .printer }
        if ports.contains(5000) || ports.contains(7000) || ports.contains(8008) || ports.contains(8009) { return .tv }
        if ports.contains(445) || ports.contains(139) { return .computer }
        if ports.contains(554) { return .camera }
        if ports.contains(22) { return .computer }
        if ports.contains(80) || ports.contains(443) || ports.contains(8080) { return .camera }
        return .unknown
    }

    /// 端口用途，详情页用
    static func portName(_ port: Int) -> String {
        switch port {
        case 80: return "HTTP 网页管理"
        case 443: return "HTTPS 网页管理"
        case 22: return "SSH 远程登录"
        case 139: return "NetBIOS 共享"
        case 445: return "SMB 共享 / NAS"
        case 515: return "LPD 打印"
        case 554: return "RTSP 视频流"
        case 631: return "IPP 打印"
        case 5000, 7000: return "AirPlay 投屏"
        case 8008, 8009: return "Chromecast"
        case 8080: return "备用网页端口"
        case 9100: return "原始打印"
        case 21: return "FTP 文件服务"
        case 23: return "Telnet 远程登录"
        case 53: return "DNS 服务"
        case 88: return "Kerberos 认证"
        case 1883: return "MQTT 物联网"
        case 3306: return "MySQL 数据库"
        case 3389: return "Windows 远程桌面"
        case 5432: return "PostgreSQL 数据库"
        case 5900: return "VNC 远程桌面"
        case 7547: return "TR-069 运营商管理"
        case 8081: return "备用网页端口"
        case 8123: return "Home Assistant"
        case 9000: return "NAS / 应用端口"
        case 32400: return "Plex 媒体服务器"
        case 62078: return "iPhone 同步服务"
        default: return "未知服务"
        }
    }

    private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }
}

/// 在独立线程的 RunLoop 里跑 Bonjour，避免占用主线程
final class BonjourLookup: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private var browser: NetServiceBrowser?
    private var services: [NetService] = []
    private var mapping: [String: (name: String, type: String)] = [:]
    private var completion: (([String: (name: String, type: String)]) -> Void)?
    private var thread: Thread?
    private var endAt = Date()
    private var stopped = false

    private static let types = ["_http._tcp.", "_airplay._tcp.", "_raop._tcp.", "_googlecast._tcp.",
                                "_ipp._tcp.", "_smb._tcp.", "_ssh._tcp.", "_hap._tcp.", "_printer._tcp."]

    func start(seconds: TimeInterval, completion: @escaping ([String: (name: String, type: String)]) -> Void) {
        self.completion = completion
        endAt = Date().addingTimeInterval(seconds)

        let thread = Thread { [weak self] in
            guard let self else { return }
            let browser = NetServiceBrowser()
            browser.delegate = self
            self.browser = browser
            for type in Self.types {
                browser.searchForServices(ofType: type, inDomain: "local.")
            }
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                guard let self, Date() >= self.endAt else { return }
                self.stopRunLoop()
            }
            RunLoop.current.add(timer, forMode: .common)
            RunLoop.current.run()
        }
        thread.name = "netcheck.bonjour"
        thread.qualityOfService = .utility
        self.thread = thread
        thread.start()
    }

    func cancel() {
        stopped = true
        stopRunLoop()
    }

    private func stopRunLoop() {
        guard completion != nil else { return }
        browser?.stop()
        browser = nil
        let map = mapping
        let callback = completion
        completion = nil
        DispatchQueue.main.async { callback?(map) }
        CFRunLoopStop(CFRunLoopGetCurrent())
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard !stopped else { return }
        service.delegate = self
        service.resolve(withTimeout: 1.2)
        services.append(service)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let addresses = sender.addresses else { return }
        for data in addresses {
            if let ip = Self.ipv4(from: data) {
                mapping[ip] = (sender.name, sender.type)
                break
            }
        }
    }

    private static func ipv4(from data: Data) -> String? {
        data.withUnsafeBytes { raw -> String? in
            guard let base = raw.baseAddress else { return nil }
            let sa = base.assumingMemoryBound(to: sockaddr.self)
            guard sa.pointee.sa_family == UInt8(AF_INET) else { return nil }
            let addr = base.assumingMemoryBound(to: sockaddr_in.self)
            var value = addr.pointee.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &value, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
            return String(cString: buffer)
        }
    }
}