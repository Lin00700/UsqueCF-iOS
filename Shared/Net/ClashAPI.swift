import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 一条当前连接（clash API `/connections` 的裁剪版），用于「实时分流命中」观察。
struct LiveConnection: Identifiable, Hashable {
    var id: String
    var host: String
    var destination: String
    var network: String
    var chains: [String]
    var rule: String
    var rulePayload: String
    var upload: Int64
    var download: Int64
    var startedAt: Date?

    var chainText: String {
        chains.isEmpty ? "direct" : chains.joined(separator: " → ")
    }

    var target: String {
        if !host.isEmpty { return host }
        return destination
    }

    var trafficText: String {
        "↑ " + VPNTraffic.formatBytes(upload) + "  ↓ " + VPNTraffic.formatBytes(download)
    }

    var ruleText: String {
        rulePayload.isEmpty ? rule : rule + " · " + rulePayload
    }
}

struct LiveConnectionSnapshot {
    var connections: [LiveConnection] = []
    var uploadTotal: Int64 = 0
    var downloadTotal: Int64 = 0
    var rawCount: Int = 0

    var byChain: [ChainCount] {
        var counts: [String: Int] = [:]
        for connection in connections {
            counts[connection.chainText, default: 0] += 1
        }
        return counts.sorted { $0.value > $1.value }.map { ChainCount(chain: $0.key, count: $0.value) }
    }

    struct ChainCount: Identifiable, Hashable {
        var chain: String
        var count: Int
        var id: String { chain }
    }
}

/// sing-box 的 clash API：延迟探测、切换选择器、读取当前连接。
enum ClashAPI {
    static var baseURL: URL { SingBoxConfig.controlURL }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 8
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }()

    static func delay(tag: String, probeURL: String = SingBoxConfig.nodeProbeURL,
                      timeoutMilliseconds: Int = 8_000) async -> Int? {
        var components = URLComponents(url: baseURL
            .appendingPathComponent("proxies")
            .appendingPathComponent(tag)
            .appendingPathComponent("delay"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "url", value: probeURL),
            URLQueryItem(name: "timeout", value: String(timeoutMilliseconds))
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = TimeInterval(timeoutMilliseconds) / 1000 + 2
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let value = object["delay"] as? Int, value >= 0 else { return nil }
            return value
        } catch {
            return nil
        }
    }

    /// 连接后经由 sing-box 逐个测量节点延迟，返回标签 → 毫秒。
    static func measureNodes(_ nodes: [ProxyNode]) async -> [UUID: NodeLatency] {
        guard !nodes.isEmpty else { return [:] }
        var results: [UUID: NodeLatency] = [:]
        var index = 0
        let concurrency = 4
        await withTaskGroup(of: (UUID, NodeLatency).self) { group in
            for node in nodes.prefix(concurrency) {
                group.addTask {
                    let ms = await delay(tag: SingBoxConfig.nodeTag(node))
                    return (node.id, ms.map { NodeLatency.proxy($0) } ?? .unreachable)
                }
                index += 1
            }
            while let (id, latency) = await group.next() {
                results[id] = latency
                if index < nodes.count {
                    let node = nodes[index]
                    index += 1
                    group.addTask {
                        let ms = await delay(tag: SingBoxConfig.nodeTag(node))
                        return (node.id, ms.map { NodeLatency.proxy($0) } ?? .unreachable)
                    }
                }
            }
        }
        return results
    }

    static func select(group: String, tag: String) async {
        let url = baseURL.appendingPathComponent("proxies").appendingPathComponent(group)
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["name": tag])
        _ = try? await session.data(for: request)
    }

    static func connections() async -> LiveConnectionSnapshot? {
        let url = baseURL.appendingPathComponent("connections")
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var snapshot = LiveConnectionSnapshot()
        snapshot.uploadTotal = int64(object["uploadTotal"])
        snapshot.downloadTotal = int64(object["downloadTotal"])
        let list = object["connections"] as? [[String: Any]] ?? []
        snapshot.rawCount = list.count
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        snapshot.connections = list.prefix(80).compactMap { item -> LiveConnection? in
            guard let id = item["id"] as? String else { return nil }
            let metadata = item["metadata"] as? [String: Any] ?? [:]
            let host = (metadata["host"] as? String) ?? ""
            let destinationIP = (metadata["destinationIP"] as? String) ?? ""
            let port = metadata["destinationPort"] as? String ?? ""
            var destination = destinationIP
            if !destination.isEmpty && !port.isEmpty { destination += ":" + port }
            let chains = (item["chains"] as? [String]) ?? []
            let started = (item["start"] as? String).flatMap { formatter.date(from: $0) }
            return LiveConnection(id: id,
                                  host: host,
                                  destination: destination,
                                  network: (metadata["network"] as? String) ?? "",
                                  chains: chains,
                                  rule: (item["rule"] as? String) ?? "",
                                  rulePayload: (item["rulePayload"] as? String) ?? "",
                                  upload: int64(item["upload"]),
                                  download: int64(item["download"]),
                                  startedAt: started)
        }
        return snapshot
    }

    private static func int64(_ value: Any?) -> Int64 {
        if let number = value as? NSNumber { return number.int64Value }
        if let value = value as? Int64 { return value }
        if let value = value as? Int { return Int64(value) }
        return 0
    }
}
