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

    var displayName: String { name ?? kind.rawValue }
}

/// 扫描同一 Wi-Fi 下的设备：先听 Bonjour 广播拿名字，再逐个地址试探常见端口
final class LANScanner: ObservableObject {
    @Published private(set) var devices: [LANDevice] = []
    @Published private(set) var isScanning = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var stage = "点「扫描」发现同一个 Wi-Fi 下的设备"
    @Published private(set) var subnet = ""

    private var lookup: BonjourLookup?

    /// 家用设备上最常见的一批端口，命中三个就停，控制总耗时
    private static let probePorts: [Int] = [80, 443, 22, 62078, 445, 5000, 7000,
                                            9100, 631, 554, 8008, 8009, 8080, 139, 515]

    func scan() {
        guard !isScanning else { return }
        let snapshot = NetworkInfo.current()
        guard let ip = snapshot.ip, let mask = snapshot.netmask,
              let hosts = Self.hostList(ip: ip, mask: mask) else {
            stage = "没连上 Wi-Fi，先连 Wi-Fi 再扫"
            return
        }

        isScanning = true
        devices = []
        progress = 0
        subnet = "\(ip) · \(mask)"
        stage = "正在听局域网里的服务广播…"

        let lookup = BonjourLookup()
        self.lookup = lookup
        lookup.start(seconds: 3.0) { [weak self] mapping in
            guard let self else { return }
            self.stage = "扫描 \(hosts.count) 个地址…"
            self.runTCPScan(hosts: hosts, gateway: snapshot.gateway, serviceMap: mapping)
        }
    }

    private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    private func runTCPScan(hosts: [String],
                            gateway: String?,
                            serviceMap: [String: (name: String, type: String)]) {
        let lock = NSLock()
        let results = Box<[String: [Int]]>([:])
        let group = DispatchGroup()
        let semaphore = DispatchSemaphore(value: 40)
        let total = max(hosts.count, 1)
        let finished = Box(0)

        for host in hosts {
            semaphore.wait()
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let ports = LANScanner.openPorts(host: host)
                lock.lock()
                if !ports.isEmpty { results.value[host] = ports }
                lock.unlock()
                DispatchQueue.main.async {
                    finished.value += 1
                    self.progress = min(1, Double(finished.value) / Double(total))
                }
                semaphore.signal()
                group.leave()
            }
        }

        group.notify(queue: .main) {
            var list: [LANDevice] = []
            for (host, ports) in results.value {
                let service = serviceMap[host]
                list.append(LANDevice(ip: host,
                                      name: service?.name,
                                      ports: ports,
                                      kind: LANScanner.kind(ports: ports, service: service?.type)))
            }
            // 网关即使没开任何常见端口也要列出来
            if let gateway, !list.contains(where: { $0.ip == gateway }) {
                list.append(LANDevice(ip: gateway,
                                      name: serviceMap[gateway]?.name ?? "路由器",
                                      ports: [],
                                      kind: .router))
            }
            list.sort { (NetworkInfo.ipv4ToUInt($0.ip) ?? 0) < (NetworkInfo.ipv4ToUInt($1.ip) ?? 0) }

            self.devices = list
            self.isScanning = false
            self.progress = 1
            if list.count <= 1 && list.allSatisfy({ $0.kind == .router }) {
                self.stage = "只看到网关，可能开了「访客网络隔离」"
            } else {
                self.stage = "发现 \(list.count) 台设备"
            }
        }
    }

    // MARK: - 地址枚举

    /// 只扫本机所在的 /24，掩码再大也不往外扩，避免几十秒的无效扫描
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

    static func openPorts(host: String) -> [Int] {
        var open: [Int] = []
        for port in probePorts {
            if canConnect(host: host, port: port, timeout: 0.30) {
                open.append(port)
                if open.count >= 3 { break }
            }
        }
        return open
    }

    private static func canConnect(host: String, port: Int, timeout: TimeInterval) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port)).bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return false }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let ready = poll(&descriptor, 1, Int32(timeout * 1000))
        guard ready > 0 else { return false }

        var soError: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &length)
        return soError == 0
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
        if ports.contains(9100) || ports.contains(631) || ports.contains(515) { return .printer }
        if ports.contains(5000) || ports.contains(7000) || ports.contains(8008) || ports.contains(8009) { return .tv }
        if ports.contains(445) || ports.contains(139) { return .computer }
        if ports.contains(554) { return .camera }
        if ports.contains(22) { return .computer }
        if ports.contains(80) || ports.contains(443) || ports.contains(8080) { return .camera }
        return .unknown
    }
}

/// 用 Bonjour 摸一圈局域网，拿到「名字 + 服务类型」，后面和 IP 对上号
final class BonjourLookup: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private var browsers: [NetServiceBrowser] = []
    private var services: [NetService] = []
    private var mapping: [String: (name: String, type: String)] = [:]
    private var completion: (([String: (name: String, type: String)]) -> Void)?
    private var finished = false

    private static let types = ["_http._tcp.", "_airplay._tcp.", "_raop._tcp.", "_googlecast._tcp.",
                                "_ipp._tcp.", "_smb._tcp.", "_ssh._tcp.", "_hap._tcp.", "_printer._tcp."]

    func start(seconds: TimeInterval, completion: @escaping ([String: (name: String, type: String)]) -> Void) {
        self.completion = completion
        let browser = NetServiceBrowser()
        browser.delegate = self
        browsers.append(browser)
        for type in Self.types {
            browser.searchForServices(ofType: type, inDomain: "local.")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        browsers.forEach { $0.stop() }
        services.forEach { $0.stop() }
        browsers.removeAll()
        services.removeAll()
        completion?(mapping)
        completion = nil
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        service.resolve(withTimeout: 1.5)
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