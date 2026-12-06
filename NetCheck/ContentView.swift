import SwiftUI

struct ContentView: View {
    @StateObject private var engine = NetCheckEngine()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if engine.isRunning {
                        runningCard
                    }
                    if let report = engine.report {
                        summaryCard(report)
                        networkCard(report)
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
            .navigationTitle("网络体检")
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

