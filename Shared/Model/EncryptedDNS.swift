import Foundation

/// 加密 DNS 配置：代理出口与直连规则各用一套，互不干扰。
struct EncryptedDNS: Codable, Hashable {
    /// 走代理的解析（默认 Cloudflare DoH，走代理链路）
    var proxyServer: String = "https://1.1.1.1/dns-query"
    /// 直连规则的解析（默认阿里 DoH，本地网络直连）
    var directServer: String = "https://223.5.5.5/dns-query"
    /// 代理侧备用解析
    var proxyBackup: String = "tls://8.8.8.8"
    /// 直连侧备用解析
    var directBackup: String = "udp://223.5.5.5"
    /// 优先 IPv4（移动网络下更稳）
    var preferIPv4: Bool = true
    /// 独立 DNS 缓存
    var independentCache: Bool = true

    static let standard = EncryptedDNS()

    var proxyKindTitle: String { DNSValidator.kindTitle(proxyServer) }
    var directKindTitle: String { DNSValidator.kindTitle(directServer) }

    var summary: String {
        "代理 \(DNSValidator.shortLabel(proxyServer)) · 直连 \(DNSValidator.shortLabel(directServer))"
    }
}

struct DNSPreset: Identifiable, Hashable {
    let title: String
    let address: String
    let region: String

    var id: String { address }
    var kindTitle: String { DNSValidator.kindTitle(address) }
}

enum DNSValidator {
    static let presets: [DNSPreset] = [
        DNSPreset(title: "Cloudflare DoH", address: "https://1.1.1.1/dns-query", region: "全球"),
        DNSPreset(title: "Cloudflare DoT", address: "tls://1.1.1.1", region: "全球"),
        DNSPreset(title: "Google DoH", address: "https://8.8.8.8/dns-query", region: "全球"),
        DNSPreset(title: "Google DoT", address: "tls://dns.google", region: "全球"),
        DNSPreset(title: "Quad9 DoH", address: "https://9.9.9.9/dns-query", region: "全球 · 防钓鱼"),
        DNSPreset(title: "Quad9 DoT", address: "tls://9.9.9.9", region: "全球 · 防钓鱼"),
        DNSPreset(title: "AdGuard DoH", address: "https://94.140.14.14/dns-query", region: "全球 · 去广告"),
        DNSPreset(title: "阿里 DoH", address: "https://223.5.5.5/dns-query", region: "中国大陆"),
        DNSPreset(title: "阿里 DoT", address: "tls://223.5.5.5", region: "中国大陆"),
        DNSPreset(title: "腾讯 DoH", address: "https://1.12.12.12/dns-query", region: "中国大陆"),
        DNSPreset(title: "DNSPod DoT", address: "tls://dot.pub", region: "中国大陆"),
        DNSPreset(title: "阿里 UDP（备用）", address: "udp://223.5.5.5", region: "中国大陆 · 明文")
    ]

    static let supportedSchemes = ["https", "tls", "quic", "udp", "tcp"]

    static func normalize(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), supportedSchemes.contains(scheme) else {
            return nil
        }
        guard let host = url.host, !host.isEmpty else { return nil }
        // 明文 UDP/TCP 只允许直连侧使用，界面上会提示
        return text
    }

    static func isValid(_ raw: String) -> Bool { normalize(raw) != nil }

    static func isEncrypted(_ raw: String) -> Bool {
        guard let scheme = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))?.scheme?.lowercased() else {
            return false
        }
        return ["https", "tls", "quic"].contains(scheme)
    }

    static func kindTitle(_ raw: String) -> String {
        switch URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))?.scheme?.lowercased() {
        case "https": return "DoH"
        case "tls": return "DoT"
        case "quic": return "DoQ"
        case "udp": return "UDP"
        case "tcp": return "TCP"
        default: return "未知"
        }
    }

    /// 简洁标签：`DoH · 1.1.1.1`
    static func shortLabel(_ raw: String) -> String {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)), let host = url.host else {
            return raw
        }
        return kindTitle(raw) + " · " + host
    }
}
