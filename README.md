# 云渡 UsqueCF

水墨风的 iOS 自签 VPN 客户端：sing-box（Libbox）内核 + WARP / WireGuard 端点订阅 + 链式代理 + 场景分流，全中文界面、默认只把配置留在本机。

> 本仓库只提供源码与打包流水线，产物是无签名 IPA，需要自行用全能签等工具重签后安装。

## 功能

### 隧道与协议
- `PacketTunnel` 扩展内置 sing-box 1.11（Libbox），支持 VLESS / VMess / Trojan / Shadowsocks / Hysteria2 / TUIC / WireGuard / ShadowTLS / SSH / AnyTLS 与 sing-box JSON 导入。
- 扫码（二维码）与粘贴导入分享链接、Base64 订阅、sing-box JSON、WireGuard `.conf`。
- 主 App 按 `NSExtensionPointIdentifier == com.apple.networkextension.packet-tunnel` 精准匹配隧道扩展，不会误选控制中心控件扩展导致「连上就断」。

### WARP 与端点订阅
- 一键向 Cloudflare 公共注册接口申请免费 WARP 账号，或导入 wgcf 的 `.conf`（含 `reserved`）。
- 端点订阅按 [usque-app 的格式规范](https://github.com/GeorgeXie2333/usque-app/blob/main/docs/ENDPOINT_SUBSCRIPTIONS.md) 实现：`IPv4:端口@备注`、`[IPv6]:端口@备注`、`域名:端口`、行尾 `#备注`、整行注释；只接受 `https://`，URL ≤ 2048 字节、正文 ≤ 512 KiB、最多 32 组订阅、每组 512 个去重端点，并过滤环回 / 私网 / CGNAT / 链路本地 / 组播 / ULA / 文档段 / `.local` 等非公网目标。
- 订阅与 WARP 账号按 **Free / WARP+ / Zero Trust** 等级一对一绑定；刷新时保留星标，若上游删除了正在使用的端点，会保留运行快照并标记「已不在最新订阅中」。
- **真实握手测速**：用账号私钥向端点发 148 字节 WireGuard 握手包（Noise_IKpsk2 + X25519 + ChaCha20-Poly1305 + BLAKE2s），收到匹配 sender index 的 92 字节回包才算通；MASQUE / TLS 端口（443 等）退回 TCP 建连并如实标注。可一键切到最快端点，也支持每天 / 每周自动刷新。

### 链式代理
- 可视化选择「前置入口（WARP / 代理节点）→ 落地出口（代理节点 / WireGuard / SOCKS5 / HTTP）」，生成正确的 sing-box `detour` 出站链；链式模式下选择器只暴露链的落地，避免绕过入口。
- 节点自身也支持「前置节点」链式（最多 8 跳，自动检测环）。

### 场景
- 预设场景：日常分流 / 全局加速 / 链式落地 / 仅广告拦截；可把当前节点、链路、规则与 DNS 存成自定义场景，一键切换。

### 分流规则与去广告
- DIRECT / PROXY / REJECT 三种去向，支持域名后缀、域名关键词、完整域名与 IP/CIDR。
- 国内直连开关、内置约 150 条广告 / 追踪域名清单（REJECT），支持自定义清单（含 AdGuard `||example.com^` 写法）。
- 分类策略：AI 服务 / 流媒体 / 电报 / 谷歌油管可分别选择直连、代理或自动。

### 加密 DNS
- 代理出口与直连规则各配一套 DoH / DoT / DoQ（可加备用），内置 Cloudflare / Google / Quad9 / AdGuard / 阿里 / 腾讯 / DNSPod 等预设。
- 直连 DNS 的字面 IP 会自动从 TUN 中排除，避免 DoH 自己被绕进隧道。

### 诊断
- 60 秒网络诊断：每 2 秒 TCP 建连采样，实时平均延迟 / 最低最高 / P95 / 抖动 / 丢包率与折线图；深度探测（120 秒、并发 4 路）需二次确认。
- 实时分流命中：读取 clash API 的当前连接，显示每条连接的出站链、命中规则与流量。
- 一键导出脱敏诊断日志与脱敏 sing-box 配置（私钥、UUID、密码、订阅地址、IP、邮箱自动打码）。

### 外观与稳定性
- 宣纸日间 / 夜墨夜间 / 跟随系统三档外观，全中文水墨界面。
- 扩展低内存保护：日志直接落盘（256 KB 上限、单条截断、重复节流）、启动时清理过期缓存与临时文件、可选「精简日志」把 sing-box 日志压到 warn。
- 断线自动重连（按需连接规则）、换网由 sing-box 的默认网卡监听自动恢复。

## 工程结构

```
App/             SwiftUI 界面（首页 / 节点 / 端点 / 分流 / 诊断 / 设置 + 水墨主题）
Shared/          模型与引擎：节点与链接解析、sing-box 配置生成、端点订阅、WARP、规则、DNS、
                 诊断统计、日志脱敏、BLAKE2s / WireGuard 握手、VPN 管理与流量统计
Tunnel/          PacketTunnelProvider（Libbox + NEPacketTunnelNetworkSettings + 网卡绑定）
Control/         控制中心 / 锁屏「云渡」开关（WidgetKit ControlWidget，iOS 18+）
Tests/           Linux 可跑的核心逻辑单元测试 + WireGuard 握手黄金向量 + CI 配置校验
Tools/           版本一致性检查与 IPA 校验脚本
```

三个 target：

| Target | Bundle ID | 说明 |
| --- | --- | --- |
| UsqueCF | `com.lin.usquecf` | 主 App（iOS 16+） |
| UsqueCFTunnel | `com.lin.usquecf.tunnel` | 包隧道扩展（`packet-tunnel-provider`） |
| UsqueCFControl | `com.lin.usquecf.control` | 控制中心开关（`com.apple.widgetkit-extension`，iOS 18+） |

不依赖 App Group：全能签自签证书一般没有自定义 Group，带上 `application-groups` 会导致 iOS 拒绝拉起隧道扩展。主 App 与扩展各用沙盒目录，跨进程数据只走 `NETunnelProviderSession` 的 XPC 消息；扩展日志留在扩展内存（最多 600 条 / 128 KB）里，由「诊断」页经 XPC 拉取。

## 构建

仓库不带 `.github/workflows/`（推送账号没有 workflows 权限）。打包流水线单独提供：

1. 在 GitHub 网页新建 `.github/workflows/build-ipa.yml`，粘贴 `UsqueCF-iOS-build-ipa.yml` 的内容并提交。
2. 流水线（`macos-15-intel`）会：拉取并编译 sing-box 1.11 的 `Libbox.xcframework` → 安装 XcodeGen → 生成工程 → 校验版本号 / Bundle ID / 权限（无 App Group）→ 用真正的 `sing-box check` 校验 6 份典型配置 → 无签名 archive → 写入 ad-hoc 权限 → 打包并校验 IPA。
3. 在 Actions 的 artifact 里下载 `UsqueCF-unsigned-ipa`（含 `checksum.txt`）。

本地跑核心逻辑测试（Linux Swift 6.0.3）：

```sh
./Tests/run-tests.sh          # 174 项断言：解析 / 配置 / 订阅 / 规则 / 诊断 / 脱敏 / BLAKE2s / 握手报文
./Tests/run-config-check.sh   # 生成 6 份配置到 build-configcheck/out，可交给 sing-box check
python3 Tools/check_versions.py
```

## 自签安装注意

- 重签前先在设备上**删除旧版**（Bundle ID 与旧包相同的尤其要注意）。
- 三个 target 都**不要**勾 App Group（本版已从工程里移除 `application-groups`）；只要保留 NetworkExtension 权限 `packet-tunnel-provider` 即可。
- 三个 target 的版本号必须非空且一致（本仓库固定 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`，并在 CI 里校验）。
- 控制中心开关需要 iOS 18+；低版本系统只是少一个开关，不影响隧道。

## 验证记录

开发机上实际验证过的部分（都可以复跑）：

| 项目 | 结果 |
| --- | --- |
| 核心逻辑单测 `./Tests/run-tests.sh` | 203 项断言全过（解析 / 配置 / 订阅 / 规则 / DNS / 诊断 / 脱敏 / BLAKE2s / 握手报文 / 优选 IP） |
| WireGuard 握手报文 | 与 Python 参考实现逐字节一致（148 字节 initiation，Noise_IKpsk2 + X25519 + ChaCha20-Poly1305 + BLAKE2s） |
| 真实 WARP 端点握手 | 用注册到的账号向 `engage.cloudflareclient.com:2408` 发真实握手包，收到 92 字节 type=2 回包、receiver index 匹配，RTT ≈ 82 ms（证明握手构造与服务端兼容） |
| Cloudflare 注册接口 | `POST https://api.cloudflareclient.com/v0a2158/reg` 返回 200，字段与 `WarpRegistrationParser` 一致（样本见 `Tests/fixtures/warp_reg.json`，已脱敏） |
| 配置生成 | 6 份典型配置全部通过真实 sing-box 1.11.15 的 `check`（仅 legacy wireguard outbound 警告，1.13 才会移除）；TUN 用 1.11 新字段 `route_exclude_address` |
| Swift 语法 | 全部源文件 `swiftc -parse` 通过 |

尚未验证：SwiftUI 界面与 NetworkExtension/Libbox 的真实编译（需要 macOS runner），以及真机上的协议组合。

## 隐私

- 节点、WARP 私钥、订阅、规则与日志只保存在设备本地；扩展日志只在扩展进程内存里，导出时才经 XPC 取回。
- 只有在你主动点击「一键注册免费账号」时才会请求 Cloudflare 注册接口；只有在你主动测速时才向端点发握手包。
- 导出前统一脱敏，不上传任何配置。

## 已知边界

- iOS 沙盒不能发 ICMP，诊断用 TCP 建连衡量延迟与丢包。
- Cloudflare 公共注册接口由官方维护，可能随时调整；失效时用 wgcf 生成的 `.conf` 导入。
- MASQUE（HTTP/3）端点只能用 TCP 建连评估延迟，Flutter / Rust 版的 MASQUE 传输不在本工程范围内，实际出网走 sing-box 的 WireGuard 出站。
- 未在真机长期跑过全部协议组合，遇到具体节点拨号失败可看「诊断 → 日志」里的 sing-box 报错。
- 内核锁在 sing-box 1.11.x：WireGuard 用的是 legacy 出站（1.13 移除，只有旧写法支持 `detour` 链式），升级 1.13 前要保持这个组合。
