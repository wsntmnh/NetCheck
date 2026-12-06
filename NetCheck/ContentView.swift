import SwiftUI

struct WiFiCheckView: View {
    @StateObject private var engine = NetCheckEngine()
    @StateObject private var scanner = LANScanner()
    @State private var selectedDevice: LANDevice?
    @State private var onlyNew = false

    var body: some View {
        ScrollView {
                VStack(spacing: 16) {
                    if engine.isRunning {
                        runningCard
                    }
                    if let report = engine.report {
                        summaryCard(report)
                        networkCard(report)
                        devicesCard
                        latencyCard(report)
                        findingsCard(report)
                        suggestionsCard(report)
                        rerunButton
                        footnote
                    }
                }
                .padding(16)
            }
            .background(Color(red: 0.96, green: 0.97, blue: 0.98).ignoresSafeArea())
            .navigationTitle("Wi-Fi 检测")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await engine.run() }
                    } label: {
                        Label("重测", systemImage: "arrow.clockwise")
                    }
                    .disabled(engine.isRunning)
                }
        }
        .sheet(item: $selectedDevice) { device in
            DeviceDetailView(device: device)
        }
        .task {
            if engine.report == nil && !engine.isRunning {
                await engine.run()
            }
        }
    }

    // MARK: - 状态卡
    private var runningCard: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(engine.stage)
                        .font(.subheadline.weight(.medium))
                }
                ProgressView(value: engine.progress)
                    .tint(.accentColor)
                Text("整个过程约 8–12 秒，别切后台")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 结论
    private func summaryCard(_ report: Report) -> some View {
        card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        Circle()
                            .stroke(color(report.level).opacity(0.15), lineWidth: 9)
                        Circle()
                            .trim(from: 0, to: CGFloat(report.score) / 100)
                            .stroke(color(report.level), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 0) {
                            Text("\(report.score)")
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                            Text("分")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 82, height: 82)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(report.level.title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(color(report.level))
                        Text(report.headline)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Divider()

                HStack(spacing: 20) {
                    miniStat("网关", report.gatewaySample.isEmpty ? "—" : "\(NetCheckEngine.fmt(report.gatewaySample.avg)) ms")
                    miniStat("外网", report.externalSample.isEmpty ? "—" : "\(NetCheckEngine.fmt(report.externalSample.avg)) ms")
                    miniStat("DNS", report.dnsAverage.map { "\(NetCheckEngine.fmt($0)) ms" } ?? "—")
                }
            }
        }
    }

    private func networkCard(_ report: Report) -> some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                Text("当前网络")
                    .font(.headline)
                infoRow("本机地址", report.snapshot.ip ?? "—")
                infoRow("子网掩码", report.snapshot.netmask ?? "—")
                infoRow("网关", report.snapshot.gateway ?? "—")
                infoRow("接口", report.snapshot.interfaceName.map { $0 == "en0" ? "en0（Wi-Fi）" : $0 } ?? "—")
                infoRow("测试时间", report.finishedAt.formatted(date: .omitted, time: .standard))
            }
        }
    }

    // MARK: - 明细
    private func latencyCard(_ report: Report) -> some View {
        card {
            VStack(alignment: .leading, spacing: 14) {
                Text("延迟明细（毫秒）")
                    .font(.headline)

                sampleBlock(title: "无线最后一跳 · 网关",
                            sample: report.gatewaySample,
                            count: 40)

                Divider()

                sampleBlock(title: "外网 TCP · 223.5.5.5",
                            sample: report.externalSample,
                            count: 20)

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("DNS 解析")
                        .font(.subheadline.weight(.semibold))
                    ForEach(report.dnsDetail) { entry in
                        HStack {
                            Text(entry.host)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(entry.ms.map { "\(NetCheckEngine.fmt($0)) ms" } ?? "失败")
                                .font(.caption.monospaced())
                        }
                    }
                }
            }
        }
    }

    private func sampleBlock(title: String, sample: LatencySample, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !sample.isEmpty {
                    Text("丢包 \(Int((sample.lossRate * 100).rounded()))%")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(sample.lossRate > 0.1 ? Color.red.opacity(0.12) : Color.green.opacity(0.12))
                        .foregroundStyle(sample.lossRate > 0.1 ? .red : .green)
                        .clipShape(Capsule())
                }
            }
            if sample.isEmpty {
                Text("全部超时")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 0) {
                    quad("平均", NetCheckEngine.fmt(sample.avg))
                    quad("最大", NetCheckEngine.fmt(sample.maxValue))
                    quad("p95", NetCheckEngine.fmt(sample.p95))
                    quad("抖动", NetCheckEngine.fmt(sample.stddev))
                }
                HStack(spacing: 0) {
                    quad("最小", NetCheckEngine.fmt(sample.minValue))
                    quad(">30ms", "\(sample.spikeCount) 次")
                    quad("丢包", "\(sample.lost)/\(sample.sent)")
                    quad("采样", "\(count) 次")
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: - 结论条目
    private func findingsCard(_ report: Report) -> some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                Text("检查结果")
                    .font(.headline)
                ForEach(report.findings) { finding in
                    HStack(alignment: .top, spacing: 10) {
                        Circle()
                            .fill(color(finding.level))
                            .frame(width: 8, height: 8)
                            .padding(.top, 6)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(finding.title)
                                .font(.subheadline.weight(.semibold))
                            Text(finding.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func suggestionsCard(_ report: Report) -> some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                Text("怎么改")
                    .font(.headline)
                ForEach(report.suggestions.indices, id: \.self) { index in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1)")
                            .font(.caption2.weight(.bold))
                            .frame(width: 18, height: 18)
                            .background(Color.accentColor.opacity(0.15))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Circle())
                        Text(report.suggestions[index])
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var rerunButton: some View {
        Button {
            Task { await engine.run() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.clockwise")
                Text("重新检测")
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(Color.accentColor)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(engine.isRunning)
    }

    private var footnote: some View {
        Text("纯本机测量，数据不联网上传。ICMP 被拦截时会自动改用 TCP 握手计时。")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
    }



    // MARK: - 本网设备

    private var devicesCard: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本网设备")
                            .font(.headline)
                        Text(scanner.subnet.isEmpty ? scanner.stage : "\(scanner.stage) · \(scanner.subnet)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Text("设备名来自 Bonjour / UPnP / NetBIOS，MAC 来自本机 ARP 缓存")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button {
                        if scanner.isScanning {
                            scanner.cancel()
                        } else {
                            scanner.scan()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: scanner.isScanning ? "stop.circle" : "dot.radiowaves.left.and.right")
                            Text(scanner.isScanning ? "取消" : "扫描")
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                if scanner.isScanning {
                    ProgressView(value: scanner.progress)
                        .tint(.accentColor)
                }

                if scanner.devices.isEmpty && !scanner.isScanning {
                    Text("点右上「扫描」，会并发探测同一 Wi-Fi 下 254 个地址的常见端口，再用 Bonjour、UPnP、NetBIOS 三路广播补出设备名、型号、网页标题。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !scanner.devices.isEmpty {
                    HStack(spacing: 8) {
                        chip("\(scanner.devices.count) 台", tint: .accentColor)
                        if scanner.newCount > 0 {
                            chip("新增 \(scanner.newCount)", tint: .orange)
                        }
                        chip("\(scanner.devices.filter { $0.ports.isEmpty }.count) 台只听广播", tint: .gray)
                        Spacer()
                        Toggle("只看新", isOn: $onlyNew)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .disabled(scanner.newCount == 0)
                        Text("只看新")
                            .font(.caption2)
                            .foregroundStyle(onlyNew ? Color.orange : Color.secondary)
                    }
                }

                ForEach(visibleDevices) { device in
                    VStack(spacing: 6) {
                        Button {
                            selectedDevice = device
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: device.kind.symbol)
                                    .font(.system(size: 14))
                                    .frame(width: 22)
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text(device.displayName)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        if device.isNew {
                                            Text("新")
                                                .font(.system(size: 9, weight: .bold))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(Color.orange.opacity(0.18))
                                                .foregroundStyle(.orange)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    Text(device.ip + subtitle(device))
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Text(device.kind.rawValue)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if device.id != visibleDevices.last?.id {
                            Divider()
                        }
                    }
                    .padding(.vertical, 3)
                }

                if !scanner.devices.isEmpty {
                    HStack(spacing: 10) {
                        ShareLink(item: scanner.exportText()) {
                            Label("导出清单", systemImage: "square.and.arrow.up")
                                .font(.caption2.weight(.semibold))
                        }
                        Text("点任意一台看详情；开了访客隔离或防火墙的设备会漏。")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var visibleDevices: [LANDevice] {
        onlyNew ? scanner.devices.filter { $0.isNew } : scanner.devices
    }

    private func subtitle(_ device: LANDevice) -> String {
        var parts: [String] = []
        if let mac = device.mac { parts.append(mac) }
        if !device.ports.isEmpty {
            parts.append(device.ports.prefix(6).map(String.init).joined(separator: "/"))
        }
        if !device.detailHint.isEmpty {
            parts.append(device.detailHint)
        } else if let vendor = device.macVendor, vendor != device.name {
            parts.append(vendor)
        }
        if let mac = device.mac {
            parts.append(mac)
        }
        return parts.isEmpty ? "" : " · " + parts.joined(separator: " · ")
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12))
            .foregroundStyle(tint)
            .clipShape(Capsule())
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

    private func miniStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospaced())
        }
    }

    private func quad(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity)
    }

    private func color(_ level: CheckLevel) -> Color {
        switch level {
        case .good: return Color(red: 0.13, green: 0.66, blue: 0.42)
        case .warn: return Color(red: 0.95, green: 0.62, blue: 0.15)
        case .bad: return Color(red: 0.88, green: 0.26, blue: 0.24)
        }
    }
}

