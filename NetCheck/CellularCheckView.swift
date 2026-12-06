import SwiftUI
import Charts

/// 手机信号检测：只关心蜂窝这一侧，不掺 Wi-Fi 的数据
struct CellularCheckView: View {
    @StateObject private var cellular = CellularMonitor()
    @State private var editingNumber = false
    @State private var draftNumber = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                statusCard
                qualityCard
                liveCard
                speedCard
                dnsCard
                eventsCard
                historyCard
                footnote
            }
            .padding(16)
        }
        .background(Color(red: 0.96, green: 0.97, blue: 0.98).ignoresSafeArea())
        .navigationTitle("手机信号检测")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    cellular.refreshCarriers()
                    cellular.measure()
                } label: {
                    Label("重测", systemImage: "arrow.clockwise")
                }
                .disabled(cellular.isMeasuring)
            }
        }
        .task {
            if cellular.quality == nil {
                cellular.measure()
            }
        }
        .alert("登记本机号码", isPresented: $editingNumber) {
            TextField("例如 13800000000", text: $draftNumber)
                .keyboardType(.phonePad)
            Button("保存") { cellular.saveMyNumber(draftNumber) }
            Button("清除", role: .destructive) { cellular.saveMyNumber("") }
            Button("取消", role: .cancel) {}
        } message: {
            Text("iOS 不向 App 提供 SIM 卡号码，这里只是你自己填的备注，只存在本机，不会上传。")
        }
    }

    // MARK: - 当前状态

    private var statusCard: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("当前出口")
                        .font(.headline)
                    Spacer()
                    Text(cellular.snapshot.pathDescription)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(tint.opacity(0.12))
                        .clipShape(Capsule())
                }

                ForEach(Array(cellular.snapshot.carriers.enumerated()), id: \.element.id) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.element.operatorName)
                                .font(.title3.weight(.semibold))
                            Spacer()
                            Text(item.element.tech.isEmpty ? "—" : item.element.tech)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.05))
                                .clipShape(Capsule())
                        }
                        Text("卡 \(item.offset + 1) · 系统识别 \(item.element.name)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 14) {
                            Text("MCC-MNC \(item.element.mccmnc)")
                            Text(item.element.countryName)
                        }
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    }
                    Divider()
                }

                HStack {
                    Text("本机号码")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(cellular.myNumber.isEmpty ? "未登记" : cellular.myNumber)
                        .font(.caption.monospaced())
                        .foregroundStyle(cellular.myNumber.isEmpty ? .secondary : .primary)
                    Button {
                        draftNumber = cellular.myNumber
                        editingNumber = true
                    } label: {
                        Text(cellular.myNumber.isEmpty ? "登记" : "修改")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                row("数据模式", cellular.snapshot.dataMode)

                if !cellular.snapshot.isCellular {
                    Label("现在走的是 \(cellular.snapshot.pathDescription)，想测蜂窝信号请先关掉 Wi-Fi。", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var tint: Color {
        cellular.snapshot.isCellular ? .green : .blue
    }

    // MARK: - 单次质量

    private var qualityCard: some View {
        card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 16) {
                    bars
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cellular.quality?.grade ?? (cellular.isMeasuring ? "测量中…" : "未测量"))
                            .font(.title3.weight(.semibold))
                        Text("信号强度 \(levelText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if cellular.isMeasuring {
                    ProgressView().controlSize(.small)
                }

                if let quality = cellular.quality {
                    Divider()
                    VStack(spacing: 8) {
                        row("平均延迟", String(format: "%.0f ms", quality.sample.avg))
                        row("抖动", String(format: "%.0f ms", quality.sample.stddev))
                        row("最差一次", String(format: "%.0f ms", quality.sample.maxValue))
                        row("丢包", "\(Int(quality.sample.lossRate * 100))%（\(quality.sample.lost)/\(max(quality.sample.sent, 1))）")
                        row("DNS 解析", quality.dnsMs.map { String(format: "%.0f ms", $0) } ?? "失败")
                    }
                    Text(quality.advice)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var levelText: String {
        guard let level = cellular.quality?.level else { return "—" }
        return "\(level)/4"
    }

    private var bars: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<4, id: \.self) { index in
                let filled = (cellular.quality?.level ?? 0) > index
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(filled ? barColor : Color.black.opacity(0.10))
                    .frame(width: 8, height: 12 + CGFloat(index) * 8)
            }
        }
        .frame(height: 40, alignment: .bottom)
    }

    private var barColor: Color {
        guard let level = cellular.quality?.level else { return .gray }
        switch level {
        case 0, 1: return .red
        case 2: return .orange
        default: return .green
        }
    }

    // MARK: - 实时监测

    private var liveCard: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("实时监测")
                        .font(.headline)
                    Spacer()
                    Button {
                        if cellular.isMonitoring {
                            cellular.stopLiveMonitor()
                        } else {
                            cellular.startLiveMonitor()
                        }
                    } label: {
                        Text(cellular.isMonitoring ? "停止" : "测 30 秒")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Text("每秒发一次探测，看延迟怎么抖、有没有断流。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if !cellular.liveSamples.isEmpty {
                    chart
                    HStack(spacing: 16) {
                        miniStat("采样", "\(cellular.liveTotal) 次")
                        miniStat("断流", "\(cellular.liveLoss) 次")
                        miniStat("最高", String(format: "%.0f ms", cellular.liveSamples.compactMap { $0 }.max() ?? 0))
                    }
                }
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(Array(cellular.liveSamples.enumerated()), id: \.offset) { item in
                if let value = item.element {
                    LineMark(x: .value("秒", item.offset),
                             y: .value("延迟", value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Color.accentColor)
                } else {
                    PointMark(x: .value("秒", item.offset),
                              y: .value("延迟", 1))
                        .symbolSize(26)
                        .foregroundStyle(.red)
                }
            }
        }
        .chartYAxisLabel("ms")
        .frame(height: 150)
    }

    // MARK: - 测速

    private var speedCard: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("上下行测速")
                        .font(.headline)
                    Spacer()
                    Button {
                        cellular.runSpeed()
                    } label: {
                        Text(cellular.isSpeedTesting ? "测速中" : "开始")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(cellular.isSpeedTesting)
                }

                if cellular.isSpeedTesting {
                    ProgressView().controlSize(.small)
                }

                if let speed = cellular.speed {
                    HStack(spacing: 16) {
                        miniStat("下载", speed.download.map { String(format: "%.1f Mbps", $0) } ?? "—")
                        miniStat("上传", speed.upload.map { String(format: "%.1f Mbps", $0) } ?? "—")
                    }
                    if !speed.note.isEmpty {
                        Text(speed.note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else if !cellular.isSpeedTesting {
                    Text("会用掉约 4MB 流量（下载 3MB + 上传 1MB），不限量套餐随便测，流量卡注意。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - DNS 对比

    private var dnsCard: some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("DNS 对比")
                        .font(.headline)
                    Spacer()
                    Button {
                        cellular.testDNS()
                    } label: {
                        Text(cellular.isTestingDNS ? "测试中" : "测一次")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(cellular.isTestingDNS)
                }

                if cellular.dnsResults.isEmpty {
                    Text("直接给 5 家公共 DNS 发查询包，比谁的响应快。DNS 慢会让每个网页开头都卡一下。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(cellular.dnsResults.enumerated()), id: \.element.id) { item in
                        HStack {
                            Text("\(item.offset + 1)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .frame(width: 14, alignment: .leading)
                            Text(item.element.label)
                                .font(.caption)
                            Spacer()
                            Text(item.element.server)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            Text(item.element.ms.map { String(format: "%.0f ms", $0) } ?? "超时")
                                .font(.caption.monospaced())
                                .foregroundStyle(item.offset == 0 ? Color.green : Color.primary)
                                .frame(width: 58, alignment: .trailing)
                        }
                    }
                    if let best = cellular.dnsResults.first, let ms = best.ms {
                        Text("当前最快是 \(best.label)（\(best.server)，\(Int(ms)) ms）。换 DNS 在 Wi-Fi 设置里改，蜂窝下多数机型改不了。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - 连接事件

    private var eventsCard: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                Text("连接变化")
                    .font(.headline)
                if cellular.events.isEmpty {
                    Text("还没有记录。切一次飞行模式或开关 Wi-Fi，这里会出现时间线。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(cellular.events.prefix(6))) { event in
                        HStack {
                            Text(event.date.formatted(date: .omitted, time: .standard))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            Text(event.text)
                                .font(.caption)
                            Spacer()
                        }
                    }
                }
            }
        }
    }

    // MARK: - 历史

    private var historyCard: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("历史记录")
                        .font(.headline)
                    Spacer()
                    if !cellular.history.isEmpty {
                        ShareLink(item: reportText) {
                            Label("导出", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                        }
                    }
                }

                if cellular.history.isEmpty {
                    Text("每次测量会自动存一条，最多保留 20 条。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(cellular.history.prefix(8))) { record in
                        HStack(spacing: 10) {
                            Text(record.date.formatted(date: .omitted, time: .shortened))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .frame(width: 62, alignment: .leading)
                            Text(record.grade)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(color(for: record.level))
                            Spacer()
                            Text(String(format: "%.0f ms · 抖 %.0f · 丢 %.0f%%",
                                        record.avg, record.jitter, record.loss * 100))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var reportText: String {
        var lines = ["网络体检 · 手机信号记录"]
        lines.append("运营商：\(cellular.snapshot.carriers.map { $0.summary }.joined(separator: " / "))")
        lines.append("出口：\(cellular.snapshot.pathDescription)")
        for record in cellular.history {
            var line = record.date.formatted(date: .numeric, time: .shortened)
            line += "  \(record.grade)  平均\(Int(record.avg))ms  抖动\(Int(record.jitter))ms  丢包\(Int(record.loss * 100))%"
            if let down = record.download {
                line += "  下\(String(format: "%.1f", down))Mbps"
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private func color(for level: Int) -> Color {
        switch level {
        case 0, 1: return .red
        case 2: return .orange
        case 3: return .blue
        default: return .green
        }
    }

    private var footnote: some View {
        Text("iOS 不向 App 开放 dBm / RSRP、频段、小区号、漫游状态，也不提供 SIM 卡号码，所以强弱按实测延迟、抖动、丢包判断，号码只能手动登记。")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
    }

    // MARK: - 组件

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

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
        }
    }
}