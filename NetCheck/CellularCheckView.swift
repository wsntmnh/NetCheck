import SwiftUI

/// 手机信号检测：只关心蜂窝这一侧，不掺 Wi-Fi 的数据
struct CellularCheckView: View {
    @StateObject private var cellular = CellularMonitor()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                statusCard
                qualityCard
                adviceCard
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

                VStack(spacing: 8) {
                    ForEach(Array(cellular.snapshot.carriers.enumerated()), id: \.offset) { item in
                        row(item.offset == 0 ? "运营商" : "卡 \(item.offset + 1)", item.element)
                    }
                    Divider()
                    row("数据模式", cellular.snapshot.dataMode)
                }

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

    // MARK: - 信号质量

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
                    ProgressView()
                        .controlSize(.small)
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

                    Button {
                        cellular.measure()
                    } label: {
                        HStack {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text("再测一次")
                            Spacer()
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(cellular.isMeasuring)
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

    // MARK: - 建议

    private var adviceCard: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                Text("怎么处理")
                    .font(.headline)
                Text(cellular.quality?.advice ?? "测一次之后这里会给针对性的建议。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    bullet("弱信号最明显的特征不是延迟高，而是抖动大、偶尔丢包。")
                    bullet("地下室、电梯、车内金属壳里，任何机型都会掉格，先换位置再判断机器好坏。")
                    bullet("5G 边缘覆盖下反复切换制式很耗电，设置里锁 4G 通常更稳。")
                }
            }
        }
    }

    private var footnote: some View {
        Text("iOS 不向 App 开放 dBm / RSRP 数值，只有系统状态栏能看到格数。这里的强弱判断来自实测的延迟、抖动和丢包，比格数更贴近实际体验。")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
    }

    // MARK: - 组件

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("·")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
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