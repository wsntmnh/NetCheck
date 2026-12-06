# 网络体检 (NetCheck)

iPhone 上的 Wi-Fi / 网络链路诊断工具。把 `zemul/wifi-optimizer` 那套「先看无线最后一跳，再看宽带」的排查逻辑做成了可视化 App。

## 测什么

| 项目 | 方法 | 用途 |
| --- | --- | --- |
| 无线最后一跳 | 对网关 40 次 ICMP Echo（间隔 100ms） | avg / max / p95 / 抖动(stddev) / >30ms 尖峰次数 / 丢包 |
| 外网链路 | 对 223.5.5.5:443 做 20 次 TCP 握手计时 | 区分「Wi-Fi 问题」和「宽带 / VPN / 代理问题」 |
| DNS | 解析 baidu / qq / apple，取平均耗时 | 首次打开网页慢多半是它 |

ICMP 被系统或网络策略拦截时自动退回 TCP 握手计时（RST 也算一次有效往返）。

## 判断规则

- 网关 `max > 120ms` 或 `丢包 > 15%` 或 `>30ms 尖峰 ≥ 6 次` → **问题在 Wi-Fi 最后一跳**，不要去换宽带
- 网关正常、外网 `p95 > 150ms` 或丢包 > 10% → **问题在宽带 / VPN / DNS**
- DNS 平均 > 200ms → DNS 拖慢首次打开

## 已知限制

iOS 不向第三方 App 开放信道、频宽、邻居 AP、噪声底和信道利用率，所以 App 里关于 149 信道 / 80MHz / DFS / AirDrop 跳信道的建议属于**经验规则**，需要在路由器上实际改完再复测验证。

## 构建

CI：`.github/workflows/build-ipa.yml`（macOS + Xcode，未签名 ipa）。本地：

```bash
xcodebuild -project NetCheck.xcodeproj -scheme NetCheck -configuration Release \
  -sdk iphoneos CODE_SIGNING_ALLOWED=NO build
```

Bundle ID：`com.shidongliang.netcheck`，最低 iOS 16.0。