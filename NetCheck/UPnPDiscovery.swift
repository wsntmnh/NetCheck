import Foundation
import Darwin

/// SSDP / UPnP 发现：能问出设备的友好名、厂商、型号，比只探端口准确得多
final class UPnPDiscovery {
    struct Info {
        var friendlyName = ""
        var manufacturer = ""
        var model = ""
        var server = ""
        var serviceType = ""
        var location = ""
    }

    private let queue = DispatchQueue(label: "netcheck.ssdp", qos: .utility)

    func start(seconds: TimeInterval, completion: @escaping ([String: Info]) -> Void) {
        queue.async {
            let replies = Self.search(seconds: seconds)
            var result: [String: Info] = [:]
            for (host, reply) in replies {
                var info = Info()
                info.server = reply.server
                info.serviceType = reply.st
                info.location = reply.location
                if let xml = Self.fetch(location: reply.location) {
                    info.friendlyName = Self.tag("friendlyName", xml: xml) ?? ""
                    info.manufacturer = Self.tag("manufacturer", xml: xml) ?? ""
                    info.model = Self.tag("modelName", xml: xml) ?? ""
                }
                result[host] = info
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: - 广播搜索

    private static func search(seconds: TimeInterval)
        -> [String: (location: String, server: String, st: String)] {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [:] }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(1900).bigEndian
        guard inet_pton(AF_INET, "239.255.255.250", &addr.sin_addr) == 1 else { return [:] }

        var ttl: Int32 = 2
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<Int32>.size))

        let request = "M-SEARCH * HTTP/1.1\r\n"
            + "HOST: 239.255.255.250:1900\r\n"
            + "MAN: \"ssdp:discover\"\r\n"
            + "MX: 1\r\n"
            + "ST: ssdp:all\r\n\r\n"
        let payload = Array(request.utf8)

        for _ in 0..<2 {
            withUnsafePointer(to: &addr) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    _ = sendto(fd, payload, payload.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            usleep(90_000)
        }

        var result: [String: (location: String, server: String, st: String)] = [:]
        let deadline = Date().addingTimeInterval(seconds)
        var buffer = [UInt8](repeating: 0, count: 4096)

        while Date() < deadline {
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, 250) > 0 else { continue }

            var sender = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = buffer.withUnsafeMutableBytes { raw -> Int in
                withUnsafeMutablePointer(to: &sender) { sp in
                    sp.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        recvfrom(fd, raw.baseAddress, raw.count, 0, sa, &length)
                    }
                }
            }
            guard received > 0,
                  let text = String(bytes: buffer[0..<received], encoding: .isoLatin1) else { continue }

            let location = headerValue("location", in: text) ?? ""
            let server = headerValue("server", in: text) ?? ""
            let st = headerValue("st", in: text) ?? ""
            guard !location.isEmpty, let host = URL(string: location)?.host, !host.isEmpty else { continue }
            if result[host] == nil {
                result[host] = (location, server, st)
            }
        }
        return result
    }

    private static func headerValue(_ key: String, in text: String) -> String? {
        for line in text.split(separator: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            if parts[0].trimmingCharacters(in: .whitespaces).lowercased() == key {
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    // MARK: - 设备描述

    private final class Box {
        var text: String?
    }

    private static func fetch(location: String) -> String? {
        guard let url = URL(string: location) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.8
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: request) { data, _, _ in
            if let data {
                box.text = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1)
            }
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 2.4)
        guard let text = box.text else { return nil }
        return String(text.prefix(30_000))
    }

    private static func tag(_ name: String, xml: String) -> String? {
        guard let open = xml.range(of: "<\(name)>"),
              let close = xml.range(of: "</\(name)>", range: open.upperBound..<xml.endIndex) else { return nil }
        let value = xml[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}