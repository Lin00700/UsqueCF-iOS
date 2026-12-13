import Foundation

// CI 用：生成几种典型场景的 sing-box 配置，交给真正的 `sing-box check` 校验。
// 用法：ConfigCheck <输出目录>

func base64Key(_ seed: UInt8) -> String {
    Data((0..<32).map { UInt8(($0 + Int(seed)) % 251 + 1) }).base64EncodedString()
}

let node = ProxyNode(name: "香港 01", proto: "vless", server: "203.0.113.9", port: 443,
                     secret: "11111111-2222-3333-4444-555555555555",
                     params: ["security": "tls", "sni": "example.com", "type": "ws", "path": "/ws"])
let node2 = ProxyNode(name: "东京 02", proto: "trojan", server: "198.51.100.7", port: 443,
                      secret: "secret-password", params: ["security": "tls", "sni": "example.org"])
let socksExit = "203.0.113.50"
let warp = WarpProfile(name: "WARP 测试", tier: .free,
                       privateKey: base64Key(1), peerPublicKey: base64Key(2),
                       localV4: "172.16.0.2/32", localV6: "2606:4700:110:8a1a::2/128",
                       reserved: [12, 34, 56], mtu: 1280,
                       endpointHost: "engage.cloudflareclient.com", endpointPort: 2408)
let endpoint = WarpEndpoint(host: "162.159.193.10", port: 2408, note: "Edge 01")

let outDirectory = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try? FileManager.default.createDirectory(at: outDirectory, withIntermediateDirectories: true)
// 运行时完整配置（含 clash_api）单独放在 full/ 里留档；给 CLI 校验的是去掉 clash_api 的副本，
// 因为 CI 里的 sing-box CLI 未开 with_clash_api 标签，遇到 clash_api 会 FATAL。
let fullDirectory = outDirectory.appendingPathComponent("full")
try? FileManager.default.createDirectory(at: fullDirectory, withIntermediateDirectories: true)

func write(_ name: String, _ plan: TunnelPlan) {
    let full = ConfigBuilder.build(plan)
    guard full.contains("\"clash_api\""), full.contains("127.0.0.1:") else {
        print("FAILED \(name): 运行时配置缺少 clash_api（实时流量与分流观察依赖它）")
        exit(1)
    }
    // 校验副本：除了 experimental.clash_api，其余（出站/链式/规则/DNS/TUN）与运行时完全一致。
    let text = ConfigBuilder.build(plan, includeClashAPI: false)
    let url = outDirectory.appendingPathComponent(name)
    do {
        try text.write(to: url, atomically: true, encoding: .utf8)
        try full.write(to: fullDirectory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        print("wrote \(url.path) (\(text.count) bytes, full \(full.count) bytes)")
    } catch {
        print("FAILED \(name): \(error)")
        exit(1)
    }
}

// 1) 单节点 + 规则 + 广告拦截 + 双 DNS
var daily = TunnelPlan()
daily.nodes = [node, node2]
daily.selectionMode = .manual
daily.selectedNodeID = node.id
daily.rules = [
    RoutingRule(kind: .domainSuffix, value: "netflix.com", target: .proxy),
    RoutingRule(kind: .domainKeyword, value: "doubleclick", target: .reject),
    RoutingRule(kind: .ipCIDR, value: "198.51.100.0/24", target: .direct),
    RoutingRule(kind: .domainExact, value: "www.google.com", target: .proxy)
]
daily.adBlock = true
daily.bypassCN = true
write("daily.json", daily)

// 2) WARP + 订阅端点
var warpPlan = TunnelPlan()
warpPlan.warpProfiles = [warp]
warpPlan.warpProfileID = warp.id
warpPlan.endpoint = endpoint
warpPlan.adBlock = true
write("warp.json", warpPlan)

// 3) 链式：WARP 入口 → 节点落地
var chainPlan = TunnelPlan()
chainPlan.nodes = [node]
chainPlan.warpProfiles = [warp]
chainPlan.warpProfileID = warp.id
chainPlan.endpoint = endpoint
var chain = ChainConfig()
chain.enabled = true
chain.entryKind = .warp
chain.entryWarpProfileID = warp.id
chain.exitKind = .node
chain.exitNodeID = node.id
chainPlan.chain = chain
chainPlan.bypassCN = true
write("chain.json", chainPlan)

// 4) 链式：节点入口 → SOCKS5 落地
var socksPlan = TunnelPlan()
socksPlan.nodes = [node]
var socksChain = ChainConfig()
socksChain.enabled = true
socksChain.entryKind = .node
socksChain.entryNodeID = node.id
socksChain.exitKind = .socks5
socksChain.socksHost = socksExit
socksChain.socksPort = 1080
socksChain.socksUser = "user"
socksChain.socksPass = "pass"
socksPlan.chain = socksChain
write("socks-chain.json", socksPlan)

// 5) 仅广告拦截
var adOnly = TunnelPlan()
adOnly.nodes = [node]
adOnly.selectedNodeID = node.id
adOnly.directFinal = true
adOnly.adBlock = true
adOnly.bypassCN = true
write("ad-only.json", adOnly)

// 6) 全局代理 + 自动优选 + 自定义 DNS
var global = TunnelPlan()
global.nodes = [node, node2]
global.selectionMode = .automatic
global.globalProxy = true
global.bypassCN = false
global.adBlock = true
global.dns = EncryptedDNS(proxyServer: "tls://1.1.1.1",
                          directServer: "https://223.5.5.5/dns-query",
                          proxyBackup: "https://9.9.9.9/dns-query",
                          directBackup: "udp://223.5.5.5",
                          preferIPv4: false,
                          independentCache: true)
write("global.json", global)

print("config-check: generated 6 configs")
