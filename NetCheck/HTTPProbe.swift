import Foundation
import Darwin

/// 抓设备网页的标题和 Server 头，以及 SSH 的版本串
enum HTTPProbe {
    struct PageInfo {
        var status: Int?
        var server: String?
        var title: String?
        var redirect: String?
    }

    static func page(host: String, port: Int, timeout: TimeInterval = 1.4) -> PageInfo? {
        guard let fd = LANScanner.connectSocket(host: host, port: port, timeout: 0.45) else { return nil }
        defer { close(fd) }

        let request = "GET / HTTP/1.0\r\nHost: \(host)\r\nUser-Agent: NetCheck/4.0\r\nAccept: */*\r\nConnection: close\r\n\r\n"
        let payload = Array(request.utf8)
        _ = send(fd, payload, payload.count, 0)

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 2048)
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline && data.count < 24_000 {
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&descriptor, 1, 200) <= 0 { break }
            let read = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if read <= 0 { break }
            data.append(contentsOf: buffer[0..<read])
            if let text = String(data: data, encoding: .isoLatin1), text.lowercased().contains("</title>") {
                break
            }
        }

        guard !data.isEmpty else { return nil }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""

        var info = PageInfo()
        info.status = statusCode(text)
        info.server = header("server", in: text)
        info.redirect = header("location", in: text)
        info.title = title(in: text)
        return info
    }

    /// SSH 一连上服务端就发版本串，读一行就能识别设备
    static func banner(host: String, port: Int, timeout: TimeInterval = 1.0) -> String? {
        guard let fd = LANScanner.connectSocket(host: host, port: port, timeout: 0.45) else { return nil }
        defer { close(fd) }

        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, Int32(timeout * 1000)) > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: 256)
        let read = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
        guard read > 0 else { return nil }

        guard let text = String(bytes: buffer[0..<read], encoding: .isoLatin1) else { return nil }
        let first = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first.map(String.init) ?? ""
        let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(80))
    }

    // MARK: - 解析

    private static func statusCode(_ text: String) -> Int? {
        guard let first = text.split(separator: "\r\n").first ?? text.split(separator: "\n").first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        return Int(parts[1])
    }

    private static func header(_ key: String, in text: String) -> String? {
        guard let head = text.components(separatedBy: "\r\n\r\n").first ?? text.components(separatedBy: "\n\n").first else { return nil }
        for line in head.components(separatedBy: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            if parts[0].trimmingCharacters(in: .whitespaces).lowercased() == key {
                let value = parts[1].trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : String(value.prefix(60))
            }
        }
        return nil
    }

    private static func title(in text: String) -> String? {
        let lower = text.lowercased()
        guard let open = lower.range(of: "<title"),
              let start = lower.range(of: ">", range: open.upperBound..<lower.endIndex)?.upperBound,
              let end = lower.range(of: "</title>", range: start..<lower.endIndex) else { return nil }
        let raw = String(text[start..<end.lowerBound])
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return String(raw.prefix(50))
    }
}