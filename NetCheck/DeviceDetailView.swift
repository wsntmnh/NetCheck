import SwiftUI
import UIKit
import SafariServices

/// 设备详情：IP、类型、响应、开放端口，以及打开设备页面 / 抓一张摄像头快照
struct DeviceDetailView: View {
    let device: LANDevice

    @Environment(\.dismiss) private var dismiss
    @State private var showBrowser = false
    @State private var snapshot: UIImage?
    @State private var snapshotState = ""      // 空 / "正在尝试…" / 失败原因
    @State private var copied = false

    private var webURL: URL? {
        let port = device.ports.contains(443) ? 443 : (device.ports.contains(80) ? 80 : nil)
        guard let port else { return URL(string: "http://\(device.ip)") }
        let scheme = port == 443 ? "https" : "http"
        return URL(string: "\(scheme)://\(device.ip)")
    }

    private var hasWeb: Bool {
        device.ports.contains(80) || device.ports.contains(443) || device.ports.contains(8080)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    infoCard
                    if hasDeepInfo {
                        deepCard
                    }
                    if device.kind == .camera || device.ports.contains(554) {
                        cameraCard
                    }
                    portCard
                    actionsCard
                    Text("信息来自端口、Bonjour、UPnP、NetBIOS 和系统 ARP 表。ARP 表是 iOS 里唯一能拿到 MAC 的途径，系统版本不同可能返回空；MAC 里的厂商按 OUI 前缀查，随机化地址查不到。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(16)
            }
            .background(Color(red: 0.96, green: 0.97, blue: 0.98).ignoresSafeArea())
            .navigationTitle(device.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .fullScreenCover(isPresented: $showBrowser) {
            if let url = webURL {
                SafariView(url: url)
                    .ignoresSafeArea()
            }
        }
    }

    // MARK: - 头部

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: device.kind.symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tint)
            Text(device.ip)
                .font(.title3.monospaced().weight(.semibold))
            Text(device.kind.rawValue)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 基础信息

    private var infoCard: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                row("名称", device.name ?? "未知（对方没广播名字）")
                Divider()
                row("地址", device.ip)
                Divider()
                row("MAC 地址", device.mac ?? "未读取到（系统未缓存）")
                Divider()
                row("厂商", device.vendor ?? "未知（MAC 不在本地库里）")
                Divider()
                row("类型推断", device.kind.rawValue)
                Divider()
                row("首次响应", device.latencyText)
                Divider()
                row("MAC 地址", device.mac ?? "系统未返回（iOS 不一定放开 ARP 表）")
                if let mac = device.mac, ARPTable.isRandom(mac) {
                    row("地址类型", "随机 / 私有地址（设备开了 Wi-Fi 隐私）")
                } else if let vendor = device.macVendor {
                    row("网卡厂商", vendor)
                }
                if let service = device.serviceType {
                    Divider()
                    row("Bonjour 服务", service.replacingOccurrences(of: ".", with: ""))
                }
                Divider()
                row("开放端口", device.ports.isEmpty ? "无（仅网关）" : device.ports.map(String.init).joined(separator: " / "))
            }
        }
    }

    // MARK: - 深入信息

    private var hasDeepInfo: Bool {
        device.hostname != nil || device.netbiosName != nil || device.upnpName != nil
            || device.upnpModel != nil || device.httpTitle != nil || device.sshBanner != nil
    }

    private var deepCard: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                Text("设备身份")
                    .font(.headline)
                if let hostname = device.hostname {
                    row("主机名", hostname)
                    Divider()
                }
                if let machine = device.netbiosName {
                    row("计算机名", machine)
                    Divider()
                }
                if let group = device.workgroup {
                    row("工作组", group)
                    Divider()
                }
                if let name = device.upnpName {
                    row("UPnP 名称", name)
                    Divider()
                }
                if let vendor = device.upnpVendor {
                    row("厂商", vendor)
                    Divider()
                }
                if let model = device.upnpModel {
                    row("型号", model)
                    Divider()
                }
                if let title = device.httpTitle {
                    row("网页标题", title)
                    Divider()
                }
                if let server = device.httpServer {
                    row("Web 服务端", server)
                    Divider()
                }
                if let banner = device.sshBanner {
                    row("SSH 版本", banner)
                }
            }
        }
    }

    // MARK: - 摄像头

    private var cameraCard: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                Text("画面")
                    .font(.headline)

                if let snapshot {
                    Image(uiImage: snapshot)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text("这是摄像头暴露的快照接口。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if !snapshotState.isEmpty {
                    Text(snapshotState)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("很多摄像头会在固定路径暴露一张 JPEG 快照。可以试一下，成功就直接显示在这里。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    Button {
                        loadSnapshot()
                    } label: {
                        Label("抓一张快照", systemImage: "camera.viewfinder")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if device.ports.contains(554) {
                        Button {
                            UIPasteboard.general.string = "rtsp://\(device.ip):554/"
                            copied = true
                        } label: {
                            Label("复制 RTSP", systemImage: "link")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                if device.ports.contains(554) {
                    Text("554 是 RTSP 流，iOS 自带播放器放不了。要实时画面，用 VLC 或「IP摄像头」类 App 打开 rtsp://\(device.ip):554/，或在网页后台把码流改成 MJPEG。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - 端口

    private var portCard: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                Text("端口明细")
                    .font(.headline)
                if device.ports.isEmpty {
                    Text("没有开放常见端口，可能只做广播或被防火墙挡住。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(device.ports, id: \.self) { port in
                    HStack {
                        Text("\(port)")
                            .font(.subheadline.monospaced().weight(.semibold))
                            .frame(width: 52, alignment: .leading)
                        Text(LANScanner.portName(port))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
        }
    }

    // MARK: - 操作

    private var actionsCard: some View {
        card {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    quickLink("网页", url: webURL)
                    if device.ports.contains(5900) {
                        quickLink("VNC", url: URL(string: "vnc://\(device.ip)"))
                    }
                    if device.ports.contains(22) {
                        quickLink("SSH", url: URL(string: "ssh://\(device.ip)"))
                    }
                    if device.ports.contains(32400) {
                        quickLink("Plex", url: URL(string: "http://\(device.ip):32400/web"))
                    }
                }

                Button {
                    showBrowser = true
                } label: {
                    HStack {
                        Image(systemName: "safari")
                        Text(hasWeb ? "打开设备管理页面" : "尝试在浏览器打开")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity)
                    .background(Color.accentColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    UIPasteboard.general.string = fullText
                    copied = true
                } label: {
                    HStack {
                        Image(systemName: "doc.on.doc.fill")
                        Text("复制全部信息")
                        Spacer()
                    }
                    .font(.subheadline)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity)
                    .background(Color.black.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    UIPasteboard.general.string = device.ip
                    copied = true
                } label: {
                    HStack {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? "已复制 IP" : "复制 IP 地址")
                        Spacer()
                    }
                    .font(.subheadline)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity)
                    .background(Color.black.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func quickLink(_ title: String, url: URL?) -> some View {
        Group {
            if let url {
                Link(destination: url) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    // MARK: - 快照

    private func loadSnapshot() {
        snapshotState = "正在尝试…"
        Task {
            let image = await SnapshotProbe.load(ip: device.ip)
            await MainActor.run {
                if let image {
                    snapshot = image
                    snapshotState = ""
                } else {
                    snapshotState = "常见快照路径都没返回图片，可能需要在网页后台开启快照、或设备要求登录。可以点上面的按钮进后台看看。"
                }
            }
        }
    }

    private var fullText: String {
        var lines = ["IP：\(device.ip)", "类型：\(device.kind.rawValue)", "名称：\(device.displayName)"]
        if !device.ports.isEmpty { lines.append("端口：\(device.ports.map(String.init).joined(separator: ", "))") }
        if let value = device.mac { lines.append("MAC：\(value)") }
        if let value = device.vendor { lines.append("厂商：\(value)") }
        if let value = device.hostname { lines.append("主机名：\(value)") }
        if let value = device.netbiosName { lines.append("计算机名：\(value)") }
        if let value = device.workgroup { lines.append("工作组：\(value)") }
        if let value = device.upnpVendor { lines.append("厂商：\(value)") }
        if let value = device.upnpModel { lines.append("型号：\(value)") }
        if let value = device.httpTitle { lines.append("网页标题：\(value)") }
        if let value = device.sshBanner { lines.append("SSH：\(value)") }
        if let value = device.mac { lines.append("MAC：\(value)") }
        if let value = device.macVendor { lines.append("网卡厂商：\(value)") }
        return lines.joined(separator: "\n")
    }

    // MARK: - 组件

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            Text(value)
                .font(.caption)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}

/// 摄像头常见快照路径，逐个试，拿到第一张能解成图的数据就返回
enum SnapshotProbe {
    private static let paths = ["/snapshot.jpg",
                                "/jpg/image.jpg",
                                "/cgi-bin/snapshot.cgi",
                                "/ISAPI/Streaming/channels/101/picture",
                                "/img/snapshot.cgi",
                                "/snapshot.cgi",
                                "/onvif/snapshot.jpg",
                                "/tmpfs/auto.jpg"]

    static func load(ip: String) async -> UIImage? {
        for path in paths {
            guard let url = URL(string: "http://\(ip)\(path)") else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 2
            request.cachePolicy = .reloadIgnoringLocalCacheData
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  data.count > 1500,
                  let image = UIImage(data: data),
                  image.size.width >= 64 else { continue }
            return image
        }
        return nil
    }
}

/// 用系统 Safari 打开设备页面，http 也能正常访问
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .close
        return controller
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}