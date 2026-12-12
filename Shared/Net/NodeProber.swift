import Foundation

/// 节点延迟：未连接时的 TCP 建连，或连接后经 sing-box 的真实代理延迟。
enum NodeLatency: Equatable {
    case tcp(Int)
    case proxy(Int)
    case unreachable
    case requiresVPN

    var label: String {
        switch self {
        case .tcp(let ms): return "TCP \(ms) ms"
        case .proxy(let ms): return "\(ms) ms"
        case .unreachable: return "不可用"
        case .requiresVPN: return "需连接"
        }
    }

    var milliseconds: Int? {
        switch self {
        case .tcp(let ms), .proxy(let ms): return ms
        case .unreachable, .requiresVPN: return nil
        }
    }

    var isReachable: Bool { milliseconds != nil }
}

enum NodeProber {
    /// 直连 TCP 测速（UDP 协议如 Hysteria2 / TUIC 需要连接后才能测）。
    static func measureTCP(nodes: [ProxyNode], timeout: TimeInterval = 2.5) async -> [UUID: NodeLatency] {
        guard !nodes.isEmpty else { return [:] }
        var results: [UUID: NodeLatency] = [:]
        var index = 0
        let concurrency = 6
        await withTaskGroup(of: (UUID, NodeLatency).self) { group in
            for node in nodes.prefix(concurrency) {
                group.addTask { await probe(node, timeout: timeout) }
                index += 1
            }
            while let (id, latency) = await group.next() {
                results[id] = latency
                if index < nodes.count {
                    let node = nodes[index]
                    index += 1
                    group.addTask { await probe(node, timeout: timeout) }
                }
            }
        }
        return results
    }

    private static func probe(_ node: ProxyNode, timeout: TimeInterval) async -> (UUID, NodeLatency) {
        let proto = ProxyProtocol.canonical(node.proto)
        if proto == "hysteria2" || proto == "tuic" {
            return (node.id, .requiresVPN)
        }
        if proto == "wireguard" {
            // WireGuard 是 UDP，直连 TCP 探测没有意义；连接后由 sing-box 延迟接口测
            return (node.id, .requiresVPN)
        }
        guard !node.server.isEmpty, (1...65535).contains(node.port) else { return (node.id, .unreachable) }
        #if canImport(Network)
        if let ms = await EndpointProber.tcp(host: node.server, port: node.port, timeout: timeout) {
            return (node.id, .tcp(ms))
        }
        return (node.id, .unreachable)
        #else
        return (node.id, .unreachable)
        #endif
    }
}
