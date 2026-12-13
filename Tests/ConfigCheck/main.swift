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
// 需要 with_wireguard 标签才能加载的场景（WARP / 链式）单独放 needs-tags/：
// CI 里这条 `go run ./cmd/sing-box check` 没带标签，放进来会直接 FATAL。
// 它们由本地带标签的真 sing-box 版本校验，此处只留档。
let tagDirectory = outDirectory.appendingPathComponent("needs-tags")
try? FileManager.default.createDirectory(at: tagDirectory, withIntermediateDirectories: true)

func write(_ name: String, _ plan: TunnelPlan, needsTags: Bool = false) {
    let full = ConfigBuilder.build(plan)
    guard full.contains("\"clash_api\"") else {
        print("FAILED \(name): 运行时配置缺少 clash_api（实时流量与分流观察依赖它）")
        exit(1)
    }
    if needsTags {
        let url = tagDirectory.appendingPathComponent(name)
        do {
            try full.write(to: url, atomically: true, encoding: .utf8)
            print("kept \(url.path) (\(full.count) bytes) — 需要 -tags with_wireguard 才能 check，交给本地校验")
        } catch {
            print("FAILED \(name): \(error)")
            exit(1)
        }
        return
    }
    // 校验副本：除了 experimental.clash_api，其余（出站/规则/DNS/TUN）与运行时完全一致。
    let text = ConfigBuilder.build(plan, includeClashAPI: false)
    let url = outDirectory.appendingPathComponent(name)
    do {
        try text.write(to: url, atomically: true, encoding: .utf8)
        print("wrote \(url.path) (\(text.count) bytes)")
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
write("warp.json", warpPlan, needsTags: true)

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
write("chain.json", chainPlan, needsTags: true)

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
