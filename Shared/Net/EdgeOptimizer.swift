import Foundation

/// Cloudflare 优选 IP：从官方 anycast 网段里抽样公网地址，逐个测 TCP 建连，
/// 让「域名挂在 Cloudflare 后面」的节点（VLESS/VMess + WS + TLS）换成更快的边缘 IP。
/// 只改节点地址，SNI / Host / path 等参数全部保留。
struct CloudflareRange: Hashable {
    let base: UInt32
    let prefix: Int

    var cidr: String {
        let a = (base >> 24) & 0xFF, b = (base >> 16) & 0xFF, c = (base >> 8) & 0xFF, d = base & 0xFF
        return "\(a).\(b).\(c).\(d)/\(prefix)"
    }

    var hostBits: Int { 32 - prefix }
}

/// 线性同余随机数：测试里固定种子就能复现同一批 IP。
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64 = 0x9E3779B97F4A7C15) {
        state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

enum EdgeOptimizer {
    /// Cloudflare 官方公布的 IPv4 网段（https://www.cloudflare.com/ips-v4）
    static let ranges: [CloudflareRange] = [
        CloudflareRange(base: ipv4("173.245.48.0"), prefix: 20),
        CloudflareRange(base: ipv4("103.21.244.0"), prefix: 22),
        CloudflareRange(base: ipv4("103.22.200.0"), prefix: 22),
        CloudflareRange(base: ipv4("103.31.4.0"), prefix: 22),
        CloudflareRange(base: ipv4("141.101.64.0"), prefix: 18),
        CloudflareRange(base: ipv4("108.162.192.0"), prefix: 18),
        CloudflareRange(base: ipv4("190.93.240.0"), prefix: 20),
        CloudflareRange(base: ipv4("188.114.96.0"), prefix: 20),
        CloudflareRange(base: ipv4("197.234.240.0"), prefix: 22),
        CloudflareRange(base: ipv4("198.41.128.0"), prefix: 17),
        CloudflareRange(base: ipv4("162.158.0.0"), prefix: 15),
        CloudflareRange(base: ipv4("104.16.0.0"), prefix: 13),
        CloudflareRange(base: ipv4("104.24.0.0"), prefix: 14),
        CloudflareRange(base: ipv4("172.64.0.0"), prefix: 13),
        CloudflareRange(base: ipv4("131.0.72.0"), prefix: 22)
    ]

    static func ipv4(_ text: String) -> UInt32 {
        HostValidator.ipv4Value(text) ?? 0
    }

    static func string(_ value: UInt32) -> String {
        [(value >> 24) & 0xFF, (value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF]
            .map { String($0) }
            .joined(separator: ".")
    }

    /// 在一个网段里取第 index 个候选（跳过网络号与广播地址）。
    static func address(in range: CloudflareRange, index: UInt32) -> String? {
        guard range.hostBits > 1 else { return nil }
        let total = UInt32(1) << UInt32(min(31, range.hostBits))
        let step = max(1, total / 16)
        let offset = (index &* step) &+ (index % 7 == 0 ? 1 : 2)
        let normalized = offset % (total - 1)
        let value = (range.base &+ 1 &+ normalized) & 0xFFFFFFFF
        guard HostValidator.isPublicIPv4Value(value) else { return nil }
        return string(value)
    }

    /// 均匀抽样：每个网段轮流出 1 个，凑满 count 个入口。
    static func sample(count: Int, seed: UInt64 = UInt64(Date().timeIntervalSince1970)) -> [String] {
        guard count > 0, !ranges.isEmpty else { return [] }
        var generator = SeededGenerator(seed: seed)
        var output: [String] = []
        var seen = Set<String>()
        var round = 0
        while output.count < count && round < 64 {
            for (index, range) in ranges.enumerated() where output.count < count {
                let value = UInt32.random(in: 0...0x7FFF_FFFF, using: &generator)
                guard let ip = address(in: range, index: value &+ UInt32(index)) else { continue }
                if seen.insert(ip).inserted { output.append(ip) }
            }
            round += 1
        }
        return output
    }
}

#if canImport(Network)
extension EdgeOptimizer {
    /// 并发 8 路测 TCP 建连（Cloudflare 边缘在 443 上一定接受 TCP），结果按延迟升序。
    static func probe(_ ips: [String], port: Int, timeout: TimeInterval = 1.8) async -> [EdgeProbeResult] {
        guard !ips.isEmpty else { return [] }
        var results: [EdgeProbeResult] = []
        var index = 0
        let concurrency = 8
        await withTaskGroup(of: EdgeProbeResult.self) { group in
            for ip in ips.prefix(concurrency) {
                group.addTask {
                    let ms = await EndpointProber.tcp(host: ip, port: port, timeout: timeout)
                    return EdgeProbeResult(ip: ip, milliseconds: ms, error: ms == nil ? "超时" : nil)
                }
                index += 1
            }
            while let result = await group.next() {
                results.append(result)
                if index < ips.count {
                    let ip = ips[index]
                    index += 1
                    group.addTask {
                        let ms = await EndpointProber.tcp(host: ip, port: port, timeout: timeout)
                        return EdgeProbeResult(ip: ip, milliseconds: ms, error: ms == nil ? "超时" : nil)
                    }
                }
            }
        }
        return results.sorted { lhs, rhs in
            (lhs.milliseconds ?? Int.max) < (rhs.milliseconds ?? Int.max)
        }
    }
}
#endif

struct EdgeProbeResult: Identifiable, Hashable {
    var ip: String
    var milliseconds: Int?
    var error: String?

    var id: String { ip }
    var isReachable: Bool { milliseconds != nil }
    var label: String {
        if let milliseconds { return "\(milliseconds) ms" }
        return error ?? "超时"
    }
}
