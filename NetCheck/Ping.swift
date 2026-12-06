import Foundation
import Darwin

/// 一组往返时延样本（毫秒），带长尾统计
struct LatencySample {
    var times: [Double] = []
    var lost: Int = 0

    var sent: Int { times.count + lost }
    var lossRate: Double { sent == 0 ? 0 : Double(lost) / Double(sent) }

    var avg: Double { times.isEmpty ? 0 : times.reduce(0, +) / Double(times.count) }
    var minValue: Double { times.min() ?? 0 }
    var maxValue: Double { times.max() ?? 0 }

    var stddev: Double {
        guard times.count > 1 else { return 0 }
        let mean = avg
        let variance = times.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(times.count - 1)
        return variance.squareRoot()
    }

    /// 95 分位：排序后取 95% 位置
    var p95: Double {
        guard !times.isEmpty else { return 0 }
        let sorted = times.sorted()
        let index = min(sorted.count - 1, Int(Double(sorted.count) * 0.95))
        return sorted[index]
    }

    /// 超过 30ms 的次数：打游戏/开会卡不卡，看这个比看均值准
    var spikeCount: Int { times.filter { $0 > 30 }.count }

    var isEmpty: Bool { times.isEmpty }
}

enum Ping {
    /// ICMP Echo：iOS 沙盒允许非特权 ICMP 数据报套接字，这是最准的往返测量
    static func icmp(host: String, count: Int, interval: TimeInterval = 0.1,
                     timeout: TimeInterval = 1.0) -> LatencySample {
        var target = sockaddr_in()
        target.sin_family = sa_family_t(AF_INET)
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        guard inet_pton(AF_INET, host, &target.sin_addr) == 1 else {
            return LatencySample(times: [], lost: count)
        }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else {
            // 某些网络策略下 ICMP 套接字会被拒，退回 TCP 测速
            return tcp(host: host, port: 80, count: count, interval: interval, timeout: timeout)
        }
        defer { close(fd) }

        var sample = LatencySample()
        for i in 0..<count {
            var packet = [UInt8](repeating: 0, count: 56)
            packet[0] = 8                     // ICMP Echo Request
            packet[1] = 0
            packet[4] = UInt8((i >> 8) & 0xFF)
            packet[5] = UInt8(i & 0xFF)
            packet[6] = UInt8((i >> 8) & 0xFF)
            packet[7] = UInt8(i & 0xFF)
            let checksum = checksumOf(packet)
            packet[2] = UInt8(checksum >> 8)
            packet[3] = UInt8(checksum & 0xFF)

            let start = DispatchTime.now().uptimeNanoseconds
            let sent = withUnsafePointer(to: &target) { pointer -> Int in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                    sendto(fd, packet, packet.count, 0, sockaddrPtr,
                           socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if sent < 0 {
                sample.lost += 1
                continue
            }

            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, Int32(timeout * 1000))
            if ready > 0 {
                var buffer = [UInt8](repeating: 0, count: 512)
                let received = recv(fd, &buffer, buffer.count, 0)
                if received >= 0 {
                    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                    sample.times.append(elapsed)
                } else {
                    sample.lost += 1
                }
            } else {
                sample.lost += 1
            }
            if interval > 0 { Thread.sleep(forTimeInterval: interval) }
        }

        if sample.times.isEmpty {
            return tcp(host: host, port: 80, count: count, interval: interval, timeout: timeout)
        }
        return sample
    }

    /// TCP 握手往返：连不上（RST）也是一次有效的往返，同样能反映链路时延
    static func tcp(host: String, port: UInt16, count: Int,
                    interval: TimeInterval = 0.1, timeout: TimeInterval = 1.0) -> LatencySample {
        var sample = LatencySample()
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else {
            return LatencySample(times: [], lost: count)
        }

        for _ in 0..<count {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            if fd < 0 { sample.lost += 1; continue }
            let flags = fcntl(fd, F_GETFL, 0)
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

            let start = DispatchTime.now().uptimeNanoseconds
            let result = withUnsafePointer(to: &address) { pointer -> Int32 in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                    connect(fd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }

            if result == 0 {
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                sample.times.append(elapsed)
            } else if errno == EINPROGRESS {
                var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let ready = poll(&descriptor, 1, Int32(timeout * 1000))
                if ready > 0 {
                    var soError: Int32 = 0
                    var length = socklen_t(MemoryLayout<Int32>.size)
                    getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &length)
                    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                    // ECONNREFUSED 也说明包往返成功，只有超时才算丢
                    if soError == 0 || soError == ECONNREFUSED {
                        sample.times.append(elapsed)
                    } else {
                        sample.lost += 1
                    }
                } else {
                    sample.lost += 1
                }
            } else {
                sample.lost += 1
            }
            close(fd)
            if interval > 0 { Thread.sleep(forTimeInterval: interval) }
        }
        return sample
    }

    private static func checksumOf(_ data: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var index = 0
        while index + 1 < data.count {
            sum += (UInt32(data[index]) << 8) | UInt32(data[index + 1])
            index += 2
        }
        if index < data.count {
            sum += UInt32(data[index]) << 8
        }
        while sum > 0xFFFF {
            sum = (sum & 0xFFFF) + (sum >> 16)
        }
        return UInt16(~sum & 0xFFFF)
    }

    /// DNS 解析耗时（毫秒），失败返回 nil
    static func dnsTime(host: String) -> Double? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        let start = DispatchTime.now().uptimeNanoseconds
        let status = getaddrinfo(host, "443", &hints, &result)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        if let result = result { freeaddrinfo(result) }
        return status == 0 ? elapsed : nil
    }
}