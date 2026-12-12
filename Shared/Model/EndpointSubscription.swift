import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 一个 WARP / MASQUE 入口端点。规范 id 用 `host:port`，便于刷新后保留星标与当前选中项。
struct WarpEndpoint: Codable, Identifiable, Hashable {
    var host: String
    var port: Int
    var note: String = ""

    var id: String { EndpointSubscriptionParser.canonicalID(host: host, port: port) }

    var display: String { HostValidator.displayHost(host) + ":" + String(port) }

    var fullText: String {
        note.isEmpty ? display : display + " · " + note
    }

    var isIPv6: Bool { host.contains(":") }

    /// Cloudflare 的边缘端口分两类：2408/500/4500/1701 这类能直接跑 WireGuard，
    /// 443/8443/4443 等是 MASQUE / TLS 端口。
    static let masquePorts: Set<Int> = [443, 8443, 4443, 2053, 2083, 2087, 2096, 80, 8080]

    var isMASQUEPort: Bool { Self.masquePorts.contains(port) }

    /// 只有 WireGuard 端口能让 sing-box 内核直接出网；MASQUE 端口在本工程里只能测延迟。
    var isWireGuardCapable: Bool { !isMASQUEPort }

    var transportLabel: String { isMASQUEPort ? "MASQUE" : "WG" }
}

enum SubscriptionRefresh: String, Codable, CaseIterable, Identifiable {
    case manual
    case daily
    case weekly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: return "手动刷新"
        case .daily: return "每天刷新"
        case .weekly: return "每周刷新"
        }
    }

    var interval: TimeInterval? {
        switch self {
        case .manual: return nil
        case .daily: return 24 * 3600
        case .weekly: return 7 * 24 * 3600
        }
    }
}

/// 一份端点订阅：https 明文列表 + 等级绑定 + 当前选中端点。
struct EndpointSubscription: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var tier: WarpTier
    var refresh: SubscriptionRefresh = .manual
    var endpoints: [WarpEndpoint] = []
    var pinned: [String] = []
    var activeEndpointID: String?
    /// 上一次成功拉取的时间
    var lastFetched: Date?
    var lastError: String?
    /// 上游最近一次移除了正在使用的端点：保留运行快照并打「已不在最新订阅中」标记
    var activeRemovedUpstream = false

    var activeEndpoint: WarpEndpoint? {
        guard let activeEndpointID else { return nil }
        return endpoints.first { $0.id == activeEndpointID }
    }

    /// 按备注 / 星标 / 延迟排序后的展示顺序：星标在前，其余保持上游顺序。
    var sortedEndpoints: [WarpEndpoint] {
        let pinnedSet = Set(pinned)
        let head = endpoints.filter { pinnedSet.contains($0.id) }
        let tail = endpoints.filter { !pinnedSet.contains($0.id) }
        return head + tail
    }

    func isPinned(_ endpoint: WarpEndpoint) -> Bool { pinned.contains(endpoint.id) }

    mutating func togglePin(_ endpoint: WarpEndpoint) {
        if let index = pinned.firstIndex(of: endpoint.id) {
            pinned.remove(at: index)
        } else {
            pinned.append(endpoint.id)
        }
    }

    var isDue: Bool {
        guard let interval = refresh.interval else { return false }
        guard let lastFetched else { return true }
        return Date().timeIntervalSince(lastFetched) >= interval
    }
}

enum EndpointSubscriptionError: LocalizedError {
    case notHTTPS
    case urlTooLong
    case bodyTooLarge
    case emptyList
    case tooManySubscriptions
    case badResponse(Int)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notHTTPS: return "订阅地址必须是 https:// 开头"
        case .urlTooLong: return "订阅地址超过 2048 字节上限"
        case .bodyTooLarge: return "订阅正文超过 512 KiB 上限"
        case .emptyList: return "订阅里没有可用的公网端点"
        case .tooManySubscriptions: return "最多保存 32 组端点订阅"
        case .badResponse(let code): return "订阅服务器返回 HTTP \(code)"
        case .network(let message): return "拉取订阅失败：\(message)"
        }
    }
}

/// 端点订阅解析器：严格按 usque-app `docs/ENDPOINT_SUBSCRIPTIONS.md` 的格式与上限实现。
enum EndpointSubscriptionParser {
    static let maxURLLength = 2048
    static let maxBodyBytes = 512 * 1024
    static let maxSubscriptions = 32
    static let maxEndpointsPerSubscription = 512
    static let defaultPort = 443

    static func canonicalID(host: String, port: Int) -> String {
        HostValidator.canonicalHost(host) + ":" + String(port)
    }

    static func validate(urlString: String) throws -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("https://") else { throw EndpointSubscriptionError.notHTTPS }
        guard trimmed.utf8.count <= maxURLLength else { throw EndpointSubscriptionError.urlTooLong }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "https",
              let host = url.host, !host.isEmpty else {
            throw EndpointSubscriptionError.notHTTPS
        }
        return trimmed
    }

    /// 解析一行地址：`IPv4:Port@Note`、`[IPv6]:Port@Note`、`Domain:Port@Note`，
    /// 也接受不带端口 / 不带备注的写法。带端口的多段 IPv6 必须加方括号。
    static func parseAddress(_ raw: String, defaultPort: Int = defaultPort) -> (host: String, port: Int, note: String)? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var note = ""
        if let at = text.firstIndex(of: "@") {
            note = String(text[text.index(after: at)...]).trimmingCharacters(in: .whitespaces)
            text = String(text[..<at]).trimmingCharacters(in: .whitespaces)
        }
        guard !text.isEmpty else { return nil }
        var host = text
        var port = defaultPort

        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]") else { return nil }
            host = String(text[text.index(after: text.startIndex)..<close])
            let rest = String(text[text.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty {
                guard rest.hasPrefix(":"), let value = Int(rest.dropFirst()), (1...65535).contains(value) else { return nil }
                port = value
            }
        } else if text.filter({ $0 == ":" }).count > 1 {
            // 无方括号的多段 IPv6：不能带端口，按默认端口处理
            host = text
        } else if let colon = text.lastIndex(of: ":") {
            let maybeHost = String(text[..<colon])
            let maybePort = String(text[text.index(after: colon)...])
            if let value = Int(maybePort), (1...65535).contains(value) {
                host = maybeHost
                port = value
            } else if maybePort.isEmpty {
                // `1.2.3.4:` 视为没有端口
                host = maybeHost
            } else {
                return nil
            }
        }

        host = HostValidator.canonicalHost(host)
        guard HostValidator.isPublicHost(host) else { return nil }
        guard (1...65535).contains(port) else { return nil }
        return (host, port, note)
    }

    /// 纯文本订阅正文 → 去重后的端点列表（保持上游顺序，最多 512 个）。
    static func parse(_ body: String, defaultPort: Int = defaultPort) -> [WarpEndpoint] {
        var out: [WarpEndpoint] = []
        var seen = Set<String>()
        for rawLine in body.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            var line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") || line.hasPrefix("//") { continue }
            // 行尾 `#备注`：按规范是备注，不是丢弃的注释
            var hashNote = ""
            if let hash = line.firstIndex(of: "#") {
                hashNote = String(line[line.index(after: hash)...]).trimmingCharacters(in: .whitespaces)
                line = String(line[..<hash]).trimmingCharacters(in: .whitespaces)
            }
            guard !line.isEmpty, let parsed = parseAddress(line, defaultPort: defaultPort) else { continue }
            let note = parsed.note.isEmpty ? hashNote : parsed.note
            let endpoint = WarpEndpoint(host: parsed.host, port: parsed.port, note: note)
            guard seen.insert(endpoint.id).inserted else { continue }
            out.append(endpoint)
            if out.count >= maxEndpointsPerSubscription { break }
        }
        return out
    }

    /// 应用一次拉取结果：保留星标，上游删掉了当前端点则保留运行快照并标记。
    static func apply(_ endpoints: [WarpEndpoint], to subscription: EndpointSubscription) -> EndpointSubscription {
        var next = subscription
        let ids = Set(endpoints.map(\.id))
        next.endpoints = endpoints
        next.pinned = subscription.pinned.filter { ids.contains($0) }
        next.lastFetched = Date()
        next.lastError = nil
        if let active = subscription.activeEndpointID {
            if ids.contains(active) {
                next.activeRemovedUpstream = false
            } else if let snapshot = subscription.endpoints.first(where: { $0.id == active }) {
                // 上游移除当前端点：把它钉在列表顶部，等用户主动切换
                if !next.endpoints.contains(where: { $0.id == active }) {
                    next.endpoints.insert(snapshot, at: 0)
                }
                next.activeRemovedUpstream = true
            }
        }
        if next.activeEndpointID == nil {
            next.activeEndpointID = endpoints.first?.id
        }
        return next
    }

    /// 拉取订阅正文。断开时走物理网络，连接中不再并发拉取（由上层串行化）。
    static func fetch(_ urlString: String, defaultPort: Int = defaultPort) async throws -> [WarpEndpoint] {
        let trimmed = try validate(urlString: urlString)
        guard let url = URL(string: trimmed) else { throw EndpointSubscriptionError.notHTTPS }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        request.setValue("UsqueCF-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw EndpointSubscriptionError.network(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw EndpointSubscriptionError.badResponse(http.statusCode)
        }
        guard data.count <= maxBodyBytes else { throw EndpointSubscriptionError.bodyTooLarge }
        let text = String(decoding: data, as: UTF8.self)
        let endpoints = parse(text, defaultPort: defaultPort)
        guard !endpoints.isEmpty else { throw EndpointSubscriptionError.emptyList }
        return endpoints
    }
}
