import SwiftUI

/// 主页：先选一个检测方向，Wi-Fi 和手机信号各走各的页面
struct ContentView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    header

                    NavigationLink {
                        WiFiCheckView()
                    } label: {
                        entryCard(icon: "wifi",
                                  title: "Wi-Fi 检测",
                                  subtitle: "网关延迟、抖动、丢包、DNS、外网连通，以及同一个 Wi-Fi 下的设备",
                                  tint: .blue)
                    }

                    NavigationLink {
                        CellularCheckView()
                    } label: {
                        entryCard(icon: "antenna.radiowaves.left.and.right",
                                  title: "手机信号检测",
                                  subtitle: "运营商、网络制式、信号质量实测（延迟 / 抖动 / 丢包）",
                                  tint: .green)
                    }

                    Text("两个检测互相独立。测手机信号要先把 Wi-Fi 关掉，否则流量还是走 Wi-Fi。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                }
                .padding(16)
            }
            .background(Color(red: 0.96, green: 0.97, blue: 0.98).ignoresSafeArea())
            .navigationTitle("网络体检")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("选一个开始")
                .font(.title3.weight(.semibold))
            Text("Wi-Fi 看的是你家路由器和宽带；手机信号看的是运营商那一侧。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
    }

    private func entryCard(icon: String, title: String, subtitle: String, tint: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 46, height: 46)
                .background(tint.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 6)

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
    }
}