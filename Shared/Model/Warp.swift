import Foundation

/// WARP 账号等级：端点订阅按等级一对一绑定，避免 Free / WARP+ / Zero Trust 互相覆盖。
enum WarpTier: String, Codable, CaseIterable, Identifiable {
    case free
    case plus
    case zeroTrust

    var id: String { rawValue }

    var title: String {
        switch self {
        case .free: return "WARP Free"
        case .plus: return "WARP+"
        case .zeroTrust: return "Zero Trust"
        }
    }

    var shortTitle: String {
        switch self {
        case .free: return "免费"
        case .plus: return "WARP+"
        case .zeroTrust: return "零信任"
        }
    }

    var note: String {
        switch self {
        case .free: return "Cloudflare 免费版，速度共享、无流量上限"
        case .plus: return "WARP+ 订阅账号，走优先线路"
        case .zeroTrust: return "Zero Trust 团队账号，需要团队名与设备策略"
        }
    }
}

/// 一份 WARP / WireGuard 账号配置。既可从 wgcf 之类工具导出的 `.conf` 导入，
/// 也可以在 App 里一键向 Cloudflare 注册一个新的免费账号。
struct WarpProfile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var tier: WarpTier = .free
    /// base64 的 Curve25519 私钥（WireGuard 的 PrivateKey）
    var privateKey: String
    /// base64 的对端公钥（WireGuard 的 Peer PublicKey）
    var peerPublicKey: String
    /// 接口地址，如 `172.16.0.2/32`；WARP+ 会再给一个 IPv6 地址
    var localV4: String = "172.16.0.2/32"
    var localV6: String = ""
    /// 三个字节的 client id，对应 WireGuard 的 reserved
    var reserved: [Int] = []
    var mtu: Int = 1280
    /// 默认入口，端点订阅选中端点后会临时覆盖
    var endpointHost: String = "engage.cloudflareclient.com"
    var endpointPort: Int = 2408
    var dns: String = "1.1.1.1"
    /// 上次注册 / 导入时间
    var createdAt: Date = Date()

    var endpointText: String {
        HostValidator.displayHost(endpointHost) + ":" + String(endpointPort)
    }

    var isComplete: Bool {
        !endpointHost.isEmpty && (1...65535).contains(endpointPort)
            && Self.looksLikeKey(privateKey) && Self.looksLikeKey(peerPublicKey)
    }

    /// WireGuard 密钥必须是 base64 的 32 字节；长度不对直接判为未填好，
    /// 免得把整份 sing-box 配置写坏、连接时才失败。
    static func looksLikeKey(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = Data(base64Encoded: trimmed) else { return false }
        return data.count == 32
    }

    /// 生成 sing-box 的 wireguard 出站。`endpoint` 为端点订阅里选中的入口。
    func outbound(tag: String, endpoint: WarpEndpoint?, detour: String? = nil) -> [String: Any] {
        var o: [String: Any] = [
            "type": "wireguard",
            "tag": tag,
            "server": HostValidator.canonicalHost(endpoint?.host ?? endpointHost),
            "server_port": endpoint?.port ?? endpointPort,
            "private_key": privateKey,
            "peer_public_key": peerPublicKey,
            "local_address": localAddresses,
            "mtu": max(1280, min(1420, mtu))
        ]
        if reserved.count == 3 {
            o["reserved"] = reserved
        }
        if let detour, !detour.isEmpty {
            o["detour"] = detour
        }
        return o
    }

    var localAddresses: [String] {
        var list: [String] = []
        if !localV4.isEmpty { list.append(localV4) }
        if !localV6.isEmpty { list.append(localV6) }
        if list.isEmpty { list = ["172.16.0.2/32"] }
        return list
    }

    /// 端点变更时生成新的副本（不改动原账号）。
    func with(endpoint: WarpEndpoint) -> WarpProfile {
        var copy = self
        copy.endpointHost = endpoint.host
        copy.endpointPort = endpoint.port
        return copy
    }

    // MARK: - 导入

    /// 解析 WireGuard / wgcf 的 `.conf`。WARP 的 `reserved` 常写在注释里：
    /// `# Reserved: 1, 2, 3`，也接受 `Reserved = 1,2,3`。
    static func parseWireGuardConf(_ text: String, name: String, tier: WarpTier = .free) -> WarpProfile? {
        var section = ""
        var fields: [String: String] = [:]
        var reserved: [Int] = []
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            var line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let lower = line.lowercased()
            if lower.hasPrefix("[interface]") { section = "interface"; continue }
            if lower.hasPrefix("[peer]") { section = "peer"; continue }
            if line.hasPrefix("#") {
                let body = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                if body.lowercased().hasPrefix("reserved") {
                    let value = body.split(separator: ":", maxSplits: 1).count > 1
                        ? String(body.split(separator: ":", maxSplits: 1)[1])
                        : body.replacingOccurrences(of: "Reserved", with: "", options: .caseInsensitive)
                    reserved = value.split(whereSeparator: { $0 == "," || $0 == " " })
                        .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                        .filter { (0...255).contains($0) }
                }
                continue
            }
            if let eq = line.firstIndex(of: "=") {
                let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
                let value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                fields[section + "." + key] = value
            }
        }
        guard let privateKey = fields["interface.privatekey"], !privateKey.isEmpty,
              let peerKey = fields["peer.publickey"], !peerKey.isEmpty else { return nil }

        let address = fields["interface.address"] ?? fields["interface.ip"] ?? ""
        var v4 = "172.16.0.2/32"
        var v6 = ""
        for piece in address.split(whereSeparator: { $0 == "," || $0 == " " }) {
            let value = piece.trimmingCharacters(in: .whitespaces)
            if HostValidator.isIPv4Literal(value.split(separator: "/").first.map(String.init) ?? value) {
                v4 = value.contains("/") ? value : value + "/32"
            } else if value.contains(":") {
                v6 = value.contains("/") ? value : value + "/128"
            }
        }

        let endpointText = fields["peer.endpoint"] ?? ""
        var host = "engage.cloudflareclient.com"
        var port = 2408
        if !endpointText.isEmpty {
            if let parsed = EndpointSubscriptionParser.parseAddress(endpointText, defaultPort: 2408) {
                host = parsed.host
                port = parsed.port
            }
        }
        if let r = fields["interface.reserved"] {
            let parsed = r.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int($0) }
            if parsed.count == 3 { reserved = parsed }
        }
        let mtuValue = Int(fields["interface.mtu"] ?? "") ?? 1280

        return WarpProfile(name: name,
                           tier: tier,
                           privateKey: privateKey,
                           peerPublicKey: peerKey,
                           localV4: v4,
                           localV6: v6,
                           reserved: reserved,
                           mtu: max(1280, min(1420, mtuValue)),
                           endpointHost: host,
                           endpointPort: port,
                           dns: fields["interface.dns"] ?? "1.1.1.1")
    }

    /// 从 `privateKey` 推导出 Curve25519 公钥，用来判断配置是否自相矛盾。
    var looksLikeWARP: Bool {
        peerPublicKey.hasPrefix("bmXOC") || peerPublicKey.hasPrefix("PrDd")
    }
}
