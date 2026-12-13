import Foundation

// UsqueCF 核心逻辑单元测试（Linux Swift 6.0.3，无 UI / NetworkExtension 依赖）
// 运行：Tests/run-tests.sh

var passed = 0
var failed = 0
var failures: [String] = []

func check(_ condition: Bool, _ name: String) {
    if condition {
        passed += 1
    } else {
        failed += 1
        failures.append(name)
        print("  ✗ \(name)")
    }
}

func checkEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ name: String) {
    if lhs == rhs {
        passed += 1
    } else {
        failed += 1
        failures.append(name)
        print("  ✗ \(name)：期望 \(rhs)，实际 \(lhs)")
    }
}

func section(_ title: String) {
    print("\n== \(title) ==")
}

extension Array where Element == UInt8 {
    var hexLowercased: String { map { String(format: "%02x", $0) }.joined() }
}

func hex(_ text: String) -> [UInt8] {
    var out: [UInt8] = []
    var index = text.startIndex
    while index < text.endIndex {
        let next = text.index(index, offsetBy: 2)
        if let byte = UInt8(text[index..<next], radix: 16) { out.append(byte) }
        index = next
    }
    return out
}

// MARK: - BLAKE2s / HMAC

section("BLAKE2s-256")
checkEqual(Blake2s.hex(Blake2s.hash(Array("abc".utf8))),
           "508c5e8c327c14e2e1a72ba34eeb452f37458b209ed63a294d999b4c86675982",
           "RFC 7693 'abc'")
checkEqual(Blake2s.hex(Blake2s.hash([])),
           "69217a3079908094e11121d042354a7c1f55b6482ca1a51e1b250dfd1ed0eef9",
           "空串")
checkEqual(Blake2s.hex(Blake2s.hash(Array("WireGuard v1 zx2c4 Jason@zx2c4.com".utf8))),
           "8622b0d3e9ecfbba175eaa380b1c67eb8db9ecb01b2199c52d99952b27c8d03d",
           "WireGuard identifier")
checkEqual(Blake2s.hex(Blake2s.hash(Array("mac1----".utf8) + [UInt8](0...31), digestLength: 32)),
           "4fb2527ac956001553dc1ad9b55171b7d9daa3de1cdbcd71451830170c7e6cac",
           "mac1 标签哈希")
checkEqual(Blake2s.hash([1, 2, 3], digestLength: 16).count, 16, "可变摘要长度")
// 长输入跨块
let longInput = [UInt8](repeating: 0x61, count: 1000)
checkEqual(Blake2s.hash(longInput).count, 32, "跨块哈希长度")
checkEqual(Blake2s.hex(Blake2s.hash(longInput)),
           Blake2s.hex(Blake2s.hash(longInput)), "确定性")

section("HMAC-BLAKE2s")
checkEqual(Blake2s.hex(Blake2s.hmac(key: [UInt8](repeating: 7, count: 32),
                                    message: Array("hello".utf8),
                                    digestLength: 32)),
           "3218db3d86dd9180e332b8e0c01df5a1267be5e3172f1ef1967365d8f71f15eb",
           "HMAC-BLAKE2s 32 字节摘要")

// MARK: - WireGuard 握手黄金向量

section("WireGuard 握手")
let staticPrivate = hex("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
let ephemeralPrivate = hex("404142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f")
let peerPublic = hex("675dd574ed7789310b3d2e7681f3790b466c773b1521fecf36577958371ea52f")
let staticPublic = hex("8f40c5adb68f25624ae5b214ea767a6ec94d829d3d7b5e1ad1ba6f3e2138285f")
let ephemeralPublic = hex("79a631eede1bf9c98f12032cdeadd0e7a079398fc786b88cc846ec89af85a51a")
let sharedOne = hex("d6fb939511b2381bc8599b4b8edc5968829450dfd7a87aebe78a703cd04cd54e")
let sharedTwo = hex("2cca6df951833fd6298ab3777ea473000678977f16e74d866503bdde532f7a7e")
let encryptedStatic = hex("45e6ca69abb2e753552f858002f791c702ff016461ed3e5a3718ca082ce5600c99056eab46174150ddbb195964af812e")
let encryptedTimestamp = hex("e450b0fc5cef01cc11532742d4b66a0ce7954deca00f7e490f0fcd51")
let goldenMessage = "010000000d0c0b0a79a631eede1bf9c98f12032cdeadd0e7a079398fc786b88cc846ec89af85a51a45e6ca69abb2e753552f858002f791c702ff016461ed3e5a3718ca082ce5600c99056eab46174150ddbb195964af812ee450b0fc5cef01cc11532742d4b66a0ce7954deca00f7e490f0fcd517a51bddda0681bf29c59b984a399532100000000000000000000000000000000"
let goldenTimestamp = hex("400000000000000a00000002")

struct GoldenCrypto: WireGuardCrypto {
    func publicKey(fromPrivate privateKey: [UInt8]) -> [UInt8]? {
        if privateKey == staticPrivate { return staticPublic }
        if privateKey == ephemeralPrivate { return ephemeralPublic }
        return nil
    }

    func sharedSecret(privateKey: [UInt8], publicKey: [UInt8]) -> [UInt8]? {
        guard publicKey == peerPublic else { return nil }
        if privateKey == ephemeralPrivate { return sharedOne }
        if privateKey == staticPrivate { return sharedTwo }
        return nil
    }

    func seal(key: [UInt8], nonce: [UInt8], plaintext: [UInt8], aad: [UInt8]) -> [UInt8]? {
        if plaintext == staticPublic { return encryptedStatic }
        if plaintext == goldenTimestamp { return encryptedTimestamp }
        return nil
    }

    func randomBytes(_ count: Int) -> [UInt8] { Array(ephemeralPrivate.prefix(count)) }
}

let initiation = WireGuardHandshake.buildInitiation(privateKey: staticPrivate,
                                                    peerPublicKey: peerPublic,
                                                    senderIndex: 0x0A0B0C0D,
                                                    timestamp: goldenTimestamp,
                                                    crypto: GoldenCrypto())
checkEqual(initiation?.count ?? 0, 148, "initiation 长度 148")
checkEqual(initiation.map(Blake2s.hex) ?? "", goldenMessage, "与 Python 参考实现的报文逐字节一致")
checkEqual(WireGuardHandshake.mac1Key(peerPublicKey: peerPublic).hexLowercased,
           "2037365d463b2769a2e5488c631ee20e2385e138d572d7fadae0ae120f62a2d0",
           "mac1 key = HASH(label || peer public)")
checkEqual(WireGuardHandshake.tai64n(Date(timeIntervalSince1970: 0)).count, 12, "TAI64N 长度")
// 真实 WARP 回包布局：sender 在偏移 4，receiver（=我们的 sender index）在偏移 8
checkEqual(WireGuardHandshake.receiverIndex(inResponse: [2, 0, 0, 0, 0x36, 0x67, 0x4D, 0x53, 0x0D, 0x0C, 0x0B, 0x0A] + [UInt8](repeating: 0, count: 80)),
           0x0A0B0C0D, "回包 receiver index（偏移 8）")
check(WireGuardHandshake.receiverIndex(inResponse: [2, 0, 0, 0, 0x0D, 0x0C, 0x0B, 0x0A] + [UInt8](repeating: 0, count: 84)) == 0,
      "偏移 4 是 sender，不能当 receiver")
check(WireGuardHandshake.receiverIndex(inResponse: [15, 0, 0, 0] + [UInt8](repeating: 0, count: 88)) == nil,
      "拒绝非 handshake response 类型")
checkEqual(WireGuardHandshake.keyBytes("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")?.count, 32, "base64 密钥解析")
check(WireGuardHandshake.keyBytes("short") == nil, "拒绝长度不足的密钥")
check(WireGuardHandshake.shouldHandshake(port: 2408), "2408 走握手")
check(!WireGuardHandshake.shouldHandshake(port: 443), "443 走 TCP")

// MARK: - 公网地址判定

section("公网地址判定")
check(HostValidator.isPublicIPv4("162.159.193.10"), "Cloudflare 端点 公网")
check(!HostValidator.isPublicIPv4("127.0.0.1"), "环回拒绝")
check(!HostValidator.isPublicIPv4("10.1.2.3"), "10/8 拒绝")
check(!HostValidator.isPublicIPv4("172.16.0.1"), "172.16/12 拒绝")
check(HostValidator.isPublicIPv4("172.32.0.1"), "172.32/12 之外的 172.x 允许")
check(HostValidator.isPublicIPv4("172.32.0.1"), "172.32 公网")
check(!HostValidator.isPublicIPv4("192.168.1.1"), "192.168/16 拒绝")
check(!HostValidator.isPublicIPv4("100.64.0.1"), "CGNAT 拒绝")
check(!HostValidator.isPublicIPv4("169.254.1.1"), "链路本地拒绝")
check(!HostValidator.isPublicIPv4("192.0.2.5"), "文档段拒绝")
check(!HostValidator.isPublicIPv4("224.0.0.1"), "组播拒绝")
check(!HostValidator.isPublicIPv4("0.0.0.0"), "未指定拒绝")
check(!HostValidator.isPublicIPv4("1.2.3.256"), "越界拒绝")
check(!HostValidator.isPublicIPv4("01.2.3.4"), "前导零拒绝")
check(HostValidator.isPublicIPv6("2606:4700:103::10"), "IPv6 公网")
check(!HostValidator.isPublicIPv6("::1"), "IPv6 环回拒绝")
check(!HostValidator.isPublicIPv6("fe80::1"), "IPv6 链路本地拒绝")
check(!HostValidator.isPublicIPv6("fc00::1"), "IPv6 ULA 拒绝")
check(!HostValidator.isPublicIPv6("2001:db8::1"), "IPv6 文档段拒绝")
check(!HostValidator.isPublicIPv6("2001::1"), "Teredo 拒绝")
check(!HostValidator.isPublicIPv6("::ffff:127.0.0.1"), "IPv4 映射环回拒绝")
check(HostValidator.isPublicIPv6("::ffff:162.159.192.1"), "IPv4 映射公网允许")
checkEqual(HostValidator.ipv6Groups("2606:4700:103::10")?.count, 8, "IPv6 压缩解析")
checkEqual(HostValidator.canonicalHost("[2606:4700:103::10]"), "2606:4700:103::10", "IPv6 去方括号")
checkEqual(HostValidator.displayHost("2606:4700:103::10"), "[2606:4700:103::10]", "IPv6 显示加方括号")
check(HostValidator.isValidDomain("engage.cloudflareclient.com"), "合法域名")
check(!HostValidator.isValidDomain("localhost"), "localhost 拒绝")
check(!HostValidator.isValidDomain("foo.local"), ".local 拒绝")
check(!HostValidator.isValidDomain("foo.internal"), ".internal 拒绝")
check(!HostValidator.isValidDomain("-bad.com"), "非法标签拒绝")
check(!HostValidator.isValidDomain("1.2.3.4"), "纯数字不当域名")
checkEqual(HostValidator.canonicalHost("Example.COM."), "example.com", "域名规范化")

// MARK: - 端点订阅解析

section("端点订阅解析")
let body = """
# 订阅示例
162.159.193.10:2408@Edge 01
[2606:4700:103::10]:443@v6 Edge
162.159.192.1:2408 # 行尾备注
engage.cloudflareclient.com:2408
162.159.192.2
// 整行注释
127.0.0.1:443
10.0.0.1:2408
100.64.1.1:443
192.168.1.1
[fe80::1]:443
2001:db8::1
2001:db8::2:443
localhost:443
foo.local:443
1.2.3.4:0
1.2.3.4:70000
162.159.193.10:2408@重复
"""
let parsed = EndpointSubscriptionParser.parse(body)
checkEqual(parsed.count, 5, "只保留 5 个合法公网端点")
checkEqual(parsed.first?.host, "162.159.193.10", "首个端点地址")
checkEqual(parsed.first?.port, 2408, "首个端点端口")
checkEqual(parsed.first?.note, "Edge 01", "端点备注")
checkEqual(parsed[1].host, "2606:4700:103::10", "IPv6 端点")
checkEqual(parsed[1].port, 443, "IPv6 端点端口")
checkEqual(parsed[2].note, "行尾备注", "行尾备注解析")
checkEqual(parsed[3].host, "engage.cloudflareclient.com", "域名端点")
checkEqual(parsed[4].port, 443, "省略端口继承默认 443")
check(parsed[4].note.isEmpty, "无备注为空")
checkEqual(EndpointSubscriptionParser.parseAddress("1.2.3.4:2408", defaultPort: 443)?.port, 2408, "显式端口")
checkEqual(EndpointSubscriptionParser.parseAddress("1.2.3.4", defaultPort: 2408)?.port, 2408, "继承默认端口")
check(EndpointSubscriptionParser.parseAddress("2606:4700:103::10", defaultPort: 443)?.port == 443, "无方括号 IPv6 不带端口")
checkEqual(EndpointSubscriptionParser.parseAddress("[2606:4700:103::10]", defaultPort: 2408)?.port, 2408, "方括号 IPv6 继承端口")
let bigBody = (0..<600).map { "162.159.\($0 / 256).\($0 % 256):2408" }.joined(separator: "\n")
checkEqual(EndpointSubscriptionParser.parse(bigBody).count, 512, "单订阅 512 上限")
checkEqual(EndpointSubscriptionParser.canonicalID(host: "Example.com", port: 2408), "example.com:2408", "规范 id")
check(EndpointSubscriptionParser.parse("hello world\n@@@\n").isEmpty, "垃圾行全部跳过")

// 订阅刷新：保留星标 + 上游删除当前端点
var subscription = EndpointSubscription(name: "测试", url: "https://example.com/list.txt", tier: .free)
subscription.endpoints = parsed
subscription.activeEndpointID = EndpointSubscriptionParser.canonicalID(host: "162.159.192.1", port: 2408)
subscription.pinned = [EndpointSubscriptionParser.canonicalID(host: "162.159.193.10", port: 2408),
                       "不存在的端点:443"]
let refreshed = EndpointSubscriptionParser.apply([parsed[0], parsed[1]], to: subscription)
checkEqual(refreshed.pinned.count, 1, "刷新保留有效星标")
check(refreshed.activeRemovedUpstream, "上游删除当前端点时标记")
checkEqual(refreshed.endpoints.first?.id, subscription.activeEndpointID, "保留运行快照在列表顶部")
let refreshedAgain = EndpointSubscriptionParser.apply(parsed, to: subscription)
check(!refreshedAgain.activeRemovedUpstream, "端点回到列表后清除标记")
checkEqual(refreshedAgain.activeEndpointID, subscription.activeEndpointID, "保留当前端点")
check(EndpointSubscriptionParser.apply(parsed, to: EndpointSubscription(name: "n", url: "https://e.com", tier: .free)).activeEndpointID != nil,
      "首次刷新自动选中第一个端点")
do {
    _ = try EndpointSubscriptionParser.validate(urlString: "http://example.com/list.txt")
    check(false, "拒绝非 https 订阅")
} catch { check(true, "拒绝非 https 订阅") }
check((try? EndpointSubscriptionParser.validate(urlString: "https://example.com/" + String(repeating: "a", count: 2100))) == nil,
      "拒绝超长 URL")

// MARK: - Cloudflare 优选 IP

section("Cloudflare 优选 IP")
let sampled = EdgeOptimizer.sample(count: 8, seed: 42)
checkEqual(sampled.count, 8, "抽样数量")
checkEqual(Set(sampled).count, 8, "抽样去重")
check(sampled.allSatisfy { HostValidator.isPublicIPv4($0) }, "抽样都是公网 IPv4")
check(sampled.allSatisfy { ip in
    EdgeOptimizer.ranges.contains { range in
        guard let value = HostValidator.ipv4Value(ip) else { return false }
        let mask: UInt32 = range.prefix >= 32 ? .max : (UInt32.max << (32 - range.prefix))
        return (value & mask) == (range.base & mask)
    }
}, "抽样落在 Cloudflare 官方网段内")
checkEqual(EdgeOptimizer.sample(count: 5, seed: 42), Array(sampled.prefix(5)), "同种子可复现")
check(EdgeOptimizer.sample(count: 5, seed: 99) != Array(sampled.prefix(5)), "不同种子不同结果")
check(!EdgeOptimizer.ranges.contains { $0.prefix < 13 }, "网段前缀合理")
checkEqual(EdgeOptimizer.string(EdgeOptimizer.ipv4("104.16.1.7")), "104.16.1.7", "IP 还原")
let edgeResults = [EdgeProbeResult(ip: "104.16.1.7", milliseconds: 30, error: nil),
                   EdgeProbeResult(ip: "104.16.1.8", milliseconds: nil, error: "超时"),
                   EdgeProbeResult(ip: "104.16.1.9", milliseconds: 12, error: nil)]
check(edgeResults[1].label == "超时", "失败结果文案")
check(edgeResults[0].isReachable && !edgeResults[1].isReachable, "可达性判断")

section("端点端口能力")
check(WarpEndpoint(host: "162.159.192.1", port: 2408).isWireGuardCapable, "2408 支持 WireGuard")
check(WarpEndpoint(host: "162.159.192.1", port: 500).isWireGuardCapable, "500 支持 WireGuard")
check(!WarpEndpoint(host: "162.159.192.1", port: 443).isWireGuardCapable, "443 是 MASQUE 端口")
checkEqual(WarpEndpoint(host: "162.159.192.1", port: 443).transportLabel, "MASQUE", "MASQUE 标签")
checkEqual(WarpEndpoint(host: "162.159.192.1", port: 2408).transportLabel, "WG", "WG 标签")

// MARK: - 分流规则与广告清单

section("分流规则")
checkEqual(RuleValidator.normalize(kind: .domainSuffix, value: " https://Netflix.com/browse "), "netflix.com", "规则规范化")
check(RuleValidator.isValid(kind: .domainSuffix, value: "netflix.com"), "域名后缀有效")
check(!RuleValidator.isValid(kind: .domainSuffix, value: ""), "空规则无效")
check(!RuleValidator.isValid(kind: .domainSuffix, value: "foo bar.com"), "含空格无效")
check(RuleValidator.isValid(kind: .ipCIDR, value: "1.2.3.0/24"), "IPv4 CIDR 有效")
check(RuleValidator.isValid(kind: .ipCIDR, value: "2606:4700::/32"), "IPv6 CIDR 有效")
check(!RuleValidator.isValid(kind: .ipCIDR, value: "1.2.3.0/33"), "IPv4 前缀越界")
check(!RuleValidator.isValid(kind: .ipCIDR, value: "2606:4700::/129"), "IPv6 前缀越界")
check(RuleValidator.isValid(kind: .ipCIDR, value: "162.159.192.1"), "单个 IP 有效")
check(AdBlockList.matches("ads.doubleclick.net"), "广告子域命中")
check(AdBlockList.matches("doubleclick.net"), "广告主域命中")
check(!AdBlockList.matches("notdoubleclick.net"), "相似域名不误伤")
checkEqual(AdBlockList.parseCustom("||ads.example.com^\n# 注释\nexample.org\nads.example.com").count, 2, "自定义清单去重")

// MARK: - DNS

section("加密 DNS")
check(DNSValidator.isEncrypted("https://1.1.1.1/dns-query"), "DoH 是加密")
check(DNSValidator.isEncrypted("tls://8.8.8.8"), "DoT 是加密")
check(!DNSValidator.isEncrypted("udp://223.5.5.5"), "UDP 非加密")
checkEqual(DNSValidator.kindTitle("https://1.1.1.1/dns-query"), "DoH", "DoH 标签")
checkEqual(DNSValidator.shortLabel("tls://dns.google"), "DoT · dns.google", "DoT 简称")
check(DNSValidator.normalize("ftp://1.1.1.1") == nil, "拒绝不支持的协议")
check(DNSValidator.presets.count >= 10, "内置 DNS 预设充足")

// MARK: - WARP 配置导入

section("WARP 配置")
let conf = """
[Interface]
PrivateKey = aGVsbG8td29ybGQtcHJpdmF0ZS1rZXktMzJieXRlcyE=
Address = 172.16.0.2/32, 2606:4700:110:8a1a:1:2:3:4/128
DNS = 1.1.1.1
MTU = 1280
# Reserved: 12, 34, 56

[Peer]
PublicKey = bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = 162.159.192.1:2408
"""
let profile = WarpProfile.parseWireGuardConf(conf, name: "导入的 WARP")
check(profile != nil, "解析 wgcf conf")
checkEqual(profile?.localV4, "172.16.0.2/32", "IPv4 地址")
checkEqual(profile?.localV6, "2606:4700:110:8a1a:1:2:3:4/128", "IPv6 地址")
checkEqual(profile?.reserved, [12, 34, 56], "reserved 解析")
checkEqual(profile?.endpointHost, "162.159.192.1", "端点地址")
checkEqual(profile?.endpointPort, 2408, "端点端口")
checkEqual(profile?.mtu, 1280, "MTU")
check(profile?.isComplete == true, "配置完整")
let endpointOverride = WarpEndpoint(host: "162.159.193.10", port: 2408, note: "Edge")
let outbound = profile?.outbound(tag: "warp", endpoint: endpointOverride) ?? [:]
checkEqual(outbound["type"] as? String, "wireguard", "出站类型")
checkEqual(outbound["server"] as? String, "162.159.193.10", "端点覆盖")
checkEqual((outbound["reserved"] as? [Int])?.count, 3, "reserved 写入出站")
checkEqual((outbound["local_address"] as? [String])?.count, 2, "双栈地址")

struct EmptyRegistration {}
let sampleRegistration = """
{"id":"dev","type":"a","key":"abc","account":{"id":"acc-1","warp_plus":false,"license":"lic-1"},
 "config":{"client_id":"EjRWeA==","peers":[{"public_key":"peer-key","endpoint":{"v4":"162.159.192.1:0","host":"engage.cloudflareclient.com:2408"}}],
 "interface":{"addresses":{"v4":"172.16.0.2","v6":"2606:4700:110::1"}}},"token":"tok"}
"""
let registration = WarpRegistrationParser.parse(json: Data(sampleRegistration.utf8), privateKey: "priv")
check(registration != nil, "解析注册接口返回")
checkEqual(registration?.peerPublicKey, "peer-key", "对端公钥")
checkEqual(registration?.localV4, "172.16.0.2/32", "接口分配的 IPv4")
checkEqual(registration?.localV6, "2606:4700:110::1/128", "接口分配的 IPv6")
checkEqual(registration?.reserved.count, 3, "client_id → reserved 三字节")

// 真实接口返回样本（脱敏后的 /reg 响应）
let fixtureURL = URL(fileURLWithPath: "Tests/fixtures/warp_reg.json")
if let fixtureData = try? Data(contentsOf: fixtureURL),
   let live = WarpRegistrationParser.parse(json: fixtureData, privateKey: "PRIVATE") {
    checkEqual(live.peerPublicKey, "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=", "真实响应：对端公钥")
    checkEqual(live.localV4, "172.16.0.2/32", "真实响应：IPv4 地址")
    checkEqual(live.localV6, "2606:4700:110:807d::1/128", "真实响应：IPv6 地址")
    checkEqual(live.reserved, [18, 52, 86], "真实响应：client_id → reserved")
    checkEqual(live.endpointHost, "engage.cloudflareclient.com", "真实响应：入口域名")
    checkEqual(live.endpointPort, 2408, "真实响应：入口端口")
    checkEqual(live.accountID, "account-id", "真实响应：账号 id")
    let outboundFromLive = WarpProfile(name: "live", tier: .free,
                                       privateKey: "PRIVATE",
                                       peerPublicKey: live.peerPublicKey,
                                       localV4: live.localV4,
                                       localV6: live.localV6,
                                       reserved: live.reserved,
                                       mtu: 1280,
                                       endpointHost: live.endpointHost,
                                       endpointPort: live.endpointPort).outbound(tag: "warp", endpoint: nil)
    checkEqual(outboundFromLive["server"] as? String, "engage.cloudflareclient.com", "真实响应：生成出站")
} else {
    check(false, "读取真实注册响应样本")
}

// MARK: - 配置生成

section("sing-box 配置生成")
func planWith(nodes: [ProxyNode], scene: Scene, warp: [WarpProfile] = []) -> TunnelPlan {
    var plan = TunnelPlan()
    plan.nodes = nodes
    plan.selectionMode = scene.selectionMode
    plan.selectedNodeID = scene.selectedNodeID
    plan.chain = scene.chain
    plan.warpProfiles = warp
    plan.warpProfileID = scene.warpProfileID
    plan.rules = scene.rules
    plan.adBlock = scene.adBlock
    plan.bypassCN = scene.bypassCN
    plan.globalProxy = scene.globalProxy
    plan.directFinal = scene.preset == .adOnly
    plan.dns = scene.dns
    return plan
}

let node = ProxyNode(name: "香港 01", proto: "vless", server: "203.0.113.9", port: 443,
                     secret: "11111111-2222-3333-4444-555555555555",
                     params: ["security": "tls", "sni": "example.com", "type": "ws", "path": "/ws"])
var scene = Scene(name: "测试策略")
scene.selectedNodeID = node.id
scene.rules = [
    RoutingRule(kind: .domainSuffix, value: "netflix.com", target: .proxy),
    RoutingRule(kind: .domainSuffix, value: "ads.example.com", target: .reject),
    RoutingRule(kind: .domainSuffix, value: "cn.example.com", target: .direct),
    RoutingRule(kind: .ipCIDR, value: "198.51.100.0/24", target: .direct)
]
let configText = ConfigBuilder.build(planWith(nodes: [node], scene: scene))
let configData = Data(configText.utf8)
let config = (try? JSONSerialization.jsonObject(with: configData)) as? [String: Any] ?? [:]
check(!config.isEmpty, "生成合法 JSON")
let outbounds = config["outbounds"] as? [[String: Any]] ?? []
check(outbounds.contains { ($0["tag"] as? String) == "proxy" && ($0["type"] as? String) == "selector" }, "有 proxy 选择器")
check(outbounds.contains { ($0["tag"] as? String) == "auto" && ($0["type"] as? String) == "urltest" }, "有 auto 优选组")
check(outbounds.contains { ($0["type"] as? String) == "vless" && ($0["tag"] as? String) == SingBoxConfig.nodeTag(node) }, "节点出站")
let route = config["route"] as? [String: Any] ?? [:]
checkEqual(route["final"] as? String, "proxy", "默认走代理")
let routeRules = route["rules"] as? [[String: Any]] ?? []
check(routeRules.contains { ($0["action"] as? String) == "sniff" }, "首条 sniff")
check(routeRules.contains { ($0["action"] as? String) == "reject" && (($0["domain_suffix"] as? [String])?.contains("ads.example.com") ?? false) }, "REJECT 规则")
check(routeRules.contains { ($0["outbound"] as? String) == "direct" && (($0["domain_suffix"] as? [String])?.contains("cn.example.com") ?? false) }, "DIRECT 规则")
check(routeRules.contains { ($0["outbound"] as? String) == "proxy" && (($0["domain_suffix"] as? [String])?.contains("netflix.com") ?? false) }, "PROXY 规则")
check(routeRules.contains { (($0["domain_suffix"] as? [String])?.contains("doubleclick.net") ?? false) && ($0["action"] as? String) == "reject" }, "内置广告拦截")
check(routeRules.contains { (($0["domain_suffix"] as? [String])?.contains("qq.com") ?? false) && ($0["outbound"] as? String) == "direct" }, "国内直连")
check(routeRules.contains { ($0["outbound"] as? String) == "direct" && (($0["ip_cidr"] as? [String])?.contains("203.0.113.9/32") ?? false) }, "节点地址直连")
let dns = config["dns"] as? [String: Any] ?? [:]
let dnsServers = dns["servers"] as? [[String: Any]] ?? []
check(dnsServers.contains { ($0["address"] as? String) == "https://1.1.1.1/dns-query" && ($0["detour"] as? String) == "proxy" }, "代理侧 DoH")
check(dnsServers.contains { ($0["address"] as? String) == "https://223.5.5.5/dns-query" && ($0["detour"] as? String) == "direct" }, "直连侧 DoH")
checkEqual(dns["strategy"] as? String, "prefer_ipv4", "DNS 策略")
let dnsRules = dns["rules"] as? [[String: Any]] ?? []
check(dnsRules.contains { ($0["server"] as? String) == "dns-proxy" && (($0["domain_suffix"] as? [String])?.contains("netflix.com") ?? false) }, "代理域名走代理 DNS")
let tun = (config["inbounds"] as? [[String: Any]])?.first ?? [:]
checkEqual(tun["type"] as? String, "tun", "TUN 入口")
check(((tun["route_exclude_address"] as? [String])?.contains("203.0.113.9/32")) == true, "TUN 排除节点地址（1.11 新字段）")
check(configText.contains("\"external_controller\":\"127.0.0.1:9090\""), "clash 控制端口")

// 仅广告拦截场景
var adOnly = Scene.make(.adOnly)
adOnly.selectedNodeID = node.id
let adOnlyConfig = (try? JSONSerialization.jsonObject(with: Data(ConfigBuilder.build(planWith(nodes: [node], scene: adOnly)).utf8))) as? [String: Any] ?? [:]
checkEqual((adOnlyConfig["route"] as? [String: Any])?["final"] as? String, "direct", "仅拦截场景默认直连")

// 全局场景
var globalScene = Scene.make(.global)
globalScene.selectedNodeID = node.id
let globalConfig = (try? JSONSerialization.jsonObject(with: Data(ConfigBuilder.build(planWith(nodes: [node], scene: globalScene)).utf8))) as? [String: Any] ?? [:]
let globalRules = (globalConfig["route"] as? [String: Any])?["rules"] as? [[String: Any]] ?? []
check(!globalRules.contains { (($0["domain_suffix"] as? [String])?.contains("qq.com") ?? false) }, "全局模式不做国内直连")
check(globalRules.contains { (($0["domain_suffix"] as? [String])?.contains("doubleclick.net") ?? false) }, "全局模式仍拦截广告")

// 链式代理：WARP 入口 → 节点落地
let warpProfile = WarpProfile(name: "WARP", tier: .free,
                              privateKey: "aGVsbG8td29ybGQtcHJpdmF0ZS1rZXktMzJieXRlcyE=",
                              peerPublicKey: "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=")
var chainScene = Scene.make(.chain)
chainScene.selectedNodeID = node.id
chainScene.warpProfileID = warpProfile.id
chainScene.chain.entryWarpProfileID = warpProfile.id
chainScene.chain.exitKind = .node
chainScene.chain.exitNodeID = node.id
let chainPlan = planWith(nodes: [node], scene: chainScene, warp: [warpProfile])
let chainConfig = (try? JSONSerialization.jsonObject(with: Data(ConfigBuilder.build(chainPlan).utf8))) as? [String: Any] ?? [:]
let chainOutbounds = chainConfig["outbounds"] as? [[String: Any]] ?? []
check(chainOutbounds.contains { ($0["tag"] as? String) == "chain-entry" && ($0["type"] as? String) == "wireguard" }, "链式入口 wireguard")
check(chainOutbounds.contains { ($0["tag"] as? String) == SingBoxConfig.nodeTag(node) && ($0["detour"] as? String) == "chain-entry" }, "落地节点 detour 指向入口")
checkEqual((chainConfig["route"] as? [String: Any])?["final"] as? String, "proxy", "链式默认走 proxy")
let chainSummary = ConfigBuilder.summary(chainPlan)
check(chainSummary.contains { $0.contains("通道") || $0.contains("→") || $0.contains("链路") }, "链路摘要可读")

// 链式模式：选择器只暴露链的落地，不能绕过前置入口
let chainSelectors = chainOutbounds.filter { ($0["type"] as? String) == "selector" }
checkEqual(chainSelectors.count, 1, "链式只生成一个 proxy 选择器")
checkEqual(chainSelectors.first?["default"] as? String, SingBoxConfig.nodeTag(node), "链式默认走落地节点")
checkEqual((chainSelectors.first?["outbounds"] as? [String])?.contains("auto") ?? true, false, "链式不提供绕过入口的 auto 组")
check(!chainOutbounds.contains { ($0["tag"] as? String) == "warp" }, "链式不再额外生成裸 WARP 出站")

// 无节点时不应生成悬空 detour
var emptyPlan = TunnelPlan()
emptyPlan.directFinal = true
let emptyConfig = (try? JSONSerialization.jsonObject(with: Data(ConfigBuilder.build(emptyPlan).utf8))) as? [String: Any] ?? [:]
checkEqual((emptyConfig["route"] as? [String: Any])?["final"] as? String, "direct", "无节点默认直连")
check(((emptyConfig["outbounds"] as? [[String: Any]])?.contains { ($0["type"] as? String) == "selector" }) == true, "仍有 selector 指向 direct")

// 脱敏导出
let redacted = ConfigBuilder.redacted(configText)
check(!redacted.contains("11111111-2222-3333-4444-555555555555"), "导出隐藏 UUID")
check(redacted.contains("203.0.113.9"), "导出保留服务器地址便于排查")
check(redacted.contains("\"uuid\" : \"••••\"") || redacted.contains("\"uuid\":\"••••\""), "UUID 占位符")

section("连接前自检")
check(ConfigBuilder.problems(planWith(nodes: [node], scene: scene)).isEmpty, "正常配置没有告警")
var idle = TunnelPlan()
idle.adBlock = false
check(ConfigBuilder.problems(idle).contains { $0.contains("没有可用节点") }, "空配置提示没有节点")
var badWarp = TunnelPlan()
badWarp.warpProfiles = [WarpProfile(name: "坏", tier: .free, privateKey: "short", peerPublicKey: "short")]
badWarp.warpProfileID = badWarp.warpProfiles[0].id
check(ConfigBuilder.problems(badWarp).contains { $0.contains("32 字节 base64") }, "私钥长度不对时提示")
check(!WarpProfile.looksLikeKey("short"), "短密钥判定")
check(WarpProfile.looksLikeKey("aGVsbG8td29ybGQtcHJpdmF0ZS1rZXktMzJieXRlcyE="), "32 字节 base64 判定")
var badDNS = TunnelPlan()
badDNS.nodes = [node]
badDNS.selectedNodeID = node.id
badDNS.dns = EncryptedDNS(proxyServer: "ftp://x", directServer: "https://223.5.5.5/dns-query")
check(ConfigBuilder.problems(badDNS).contains { $0.contains("代理侧 DNS") }, "DNS 格式错误提示")

// MARK: - 诊断

section("诊断与趋势")
let samples = [DiagSample.success(100), DiagSample.success(200), DiagSample.success(300), DiagSample.failure()]
let summary = DiagMath.summary(samples)
checkEqual(summary.count, 4, "采样数")
checkEqual(summary.successCount, 3, "成功数")
checkEqual(summary.minMs, 100, "最小延迟")
checkEqual(summary.maxMs, 300, "最大延迟")
checkEqual(summary.avgMs, 200, "平均延迟")
checkEqual(Int(summary.lossPercent.rounded()), 25, "丢包率")
checkEqual(summary.jitterMs, 100, "抖动")
check(DiagMath.summary([]).headline.contains("尚未"), "空采样文案")
checkEqual(DiagMath.summary([.failure(), .failure()]).successCount, 0, "全失败")
checkEqual(DiagMath.chartPoints(samples).count, 4, "折线点数")
checkEqual(DiagMath.chartPoints(samples)[3].y, -1, "失败点标记为 -1")
check(DiagMath.trend([100, 200, 300]).count == 3, "端点趋势")
checkEqual(DiagMath.movingAverage([100, 200, 300], window: 2).last ?? 0, 250, "滑动平均")
checkEqual(DiagMode.standard.totalSamples, 30, "普通档约 30 次采样")
checkEqual(DiagMode.deep.duration, 120, "深度档 120 秒")

// MARK: - 日志脱敏

section("日志脱敏")
let log = """
拉取订阅 https://example.com/sub/token=abcdef123456 失败
节点 uuid 11111111-2222-3333-4444-555555555555 server 203.0.113.9:443
private_key = aGVsbG8td29ybGQtcHJpdmF0ZS1rZXktMzJieXRlcyE=
联系 someone@example.com
"""
let sanitized = LogSanitizer.sanitize(log)
check(!sanitized.contains("11111111-2222-3333-4444-555555555555"), "UUID 脱敏")
check(!sanitized.contains("abcdef123456"), "订阅路径脱敏")
check(!sanitized.contains("aGVsbG8td29ybGQtcHJpdmF0ZS1rZXktMzJieXRlcyE="), "私钥脱敏")
check(!sanitized.contains("203.0.113.9"), "IP 脱敏")
check(!sanitized.contains("someone@example.com"), "邮箱脱敏")
check(sanitized.contains("https://example.com/•••"), "订阅域名保留")
check(LogSanitizer.exportFileName().hasPrefix("UsqueCF-diag-"), "导出文件名")

// MARK: - 场景预设

section("场景预设")
checkEqual(ScenePreset.allCases.count, 4, "四种预设")
check(Scene.make(.daily).bypassCN && Scene.make(.daily).adBlock, "日常分流：国内直连 + 拦截")
check(Scene.make(.global).globalProxy, "全局加速")
check(Scene.make(.chain).chain.enabled, "链式落地启用链")
check(Scene.make(.adOnly).needsNode == false, "仅拦截不需要节点")
check(!Scene(name: "x").chain.enabled, "默认不启用链")
var chain = ChainConfig()
check(!chain.isRunnable(resolveNode: { _ in nil }, resolveWarp: { _ in nil }), "空链不可运行")
chain.enabled = true
chain.entryKind = .warp
chain.entryWarpProfileID = warpProfile.id
chain.exitKind = .socks5
chain.socksHost = "203.0.113.50"
chain.socksPort = 1080
check(chain.isRunnable(resolveNode: { _ in nil }, resolveWarp: { id in id == warpProfile.id ? warpProfile : nil }), "WARP → SOCKS5 链可运行")
chain.exitKind = .node
chain.exitNodeID = node.id
chain.entryKind = .node
chain.entryNodeID = node.id
check(!chain.isRunnable(resolveNode: { id in id == node.id ? node : nil }, resolveWarp: { _ in nil }), "同一节点不能自链")

// MARK: - 诊断报告拼装（无 App Group，扩展日志经 XPC）

section("诊断报告拼装")
let merged = DiagReport.merge(appLog: "[t][vpn] 请求连接\n", extensionLog: "[t][ext] sing-box 已启动")
check(merged.hasPrefix(DiagReport.appHeader), "主 App 日志在前")
check(merged.contains("[t][vpn] 请求连接"), "保留主 App 日志内容")
check(merged.contains(DiagReport.extHeader), "包含扩展日志标题")
check(merged.contains("[t][ext] sing-box 已启动"), "保留扩展日志内容")
check(merged.range(of: DiagReport.appHeader)!.lowerBound < merged.range(of: DiagReport.extHeader)!.lowerBound, "先后顺序：主 App → 扩展")
check(DiagReport.merge(appLog: "  ", extensionLog: nil).contains("（空）"), "主 App 日志为空时给占位")
check(DiagReport.merge(appLog: "x", extensionLog: nil).contains(DiagReport.extMissing), "XPC 取不到时提示扩展未运行")
check(DiagReport.merge(appLog: "x", extensionLog: "").contains(DiagReport.extEmpty), "扩展回执为空时单独提示")
check(!DiagReport.merge(appLog: "x", extensionLog: nil).contains(DiagReport.extEmpty), "取不到与回执为空不混淆")

// MARK: - 汇总

print("\n----------------------------------------")
print("通过 \(passed) 项，失败 \(failed) 项")
if failed > 0 {
    for failure in failures { print("  - " + failure) }
    exit(1)
}
exit(0)
