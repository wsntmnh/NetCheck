import Foundation

/// 一次上下行测速结果（Mbps）
struct SpeedResult {
    var download: Double?
    var upload: Double?
    var downloadBytes: Int = 0
    var uploadBytes: Int = 0
    var note: String = ""
}

/// 流量测速：下载 3MB、上传 1MB，端点是 Cloudflare 的公开测速接口
enum SpeedTest {
    private static let downURL = "https://speed.cloudflare.com/__down?bytes=3000000"
    private static let upURL = "https://speed.cloudflare.com/__up"

    static func run(downloadBytes: Int = 3_000_000, uploadBytes: Int = 1_000_000) async -> SpeedResult {
        var result = SpeedResult()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)

        // 下载
        if let url = URL(string: "https://speed.cloudflare.com/__down?bytes=\(downloadBytes)") {
            let start = Date()
            if let (data, response) = try? await session.data(from: url),
               let http = response as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty {
                let seconds = max(Date().timeIntervalSince(start), 0.05)
                result.download = Double(data.count) * 8 / 1_000_000 / seconds
                result.downloadBytes = data.count
            }
        }

        // 上传
        if let url = URL(string: upURL) {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let payload = Data(count: uploadBytes)
            let start = Date()
            if let (_, response) = try? await session.upload(for: request, from: payload),
               let http = response as? HTTPURLResponse, http.statusCode < 400 {
                let seconds = max(Date().timeIntervalSince(start), 0.05)
                result.upload = Double(payload.count) * 8 / 1_000_000 / seconds
                result.uploadBytes = payload.count
            }
        }

        if result.download == nil && result.upload == nil {
            result.note = "测速端点没响应，可能当前网络限制了该服务，换 Wi-Fi 或稍后再试。"
        } else if result.upload == nil {
            result.note = "上传没测成功，下行数据仍然有效。"
        }
        return result
    }
}