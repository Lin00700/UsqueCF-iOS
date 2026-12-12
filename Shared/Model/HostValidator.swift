import Foundation

/// 公网地址判定：端点订阅只接受公网单播地址与合法域名，
/// 环回、私网、CGNAT、链路本地、组播、ULA、文档与特殊用途段全部拒绝。
enum HostValidator {
    // MARK: - IPv4

    /// 点分十进制 → 32 位整数。前导零、空段、越界都算非法。
    static func ipv4Value(_ raw: String) -> UInt32? {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard !part.isEmpty, part.count <= 3 else { return nil }
            if part.count > 1 && part.first == "0" { return nil }
            guard let n = UInt32(part), n <= 255 else { return nil }
            value = (value << 8) | n
        }
        return value
    }

    static func isIPv4Literal(_ raw: String) -> Bool { ipv4Value(raw) != nil }

    static func isPublicIPv4(_ raw: String) -> Bool {
        guard let v = ipv4Value(raw) else { return false }
        return isPublicIPv4Value(v)
    }

    static func isPublicIPv4Value(_ v: UInt32) -> Bool {
        let a = (v >> 24) & 0xFF
        let b = (v >> 16) & 0xFF
        let c = (v >> 8) & 0xFF
        // 0.0.0.0/8 本网络、10/8、127/8 环回、169.254/16 链路本地、172.16/12、192.168/16
        if a == 0 || a == 10 || a == 127 || a == 192 && b == 168 { return false }
        if a == 169 && b == 254 { return false }
        if a == 172 && (16...31).contains(b) { return false }
        // 100.64/10 CGNAT
        if a == 100 && (64...127).contains(b) { return false }
        // 192.0.0/24 IETF 保留、192.0.2/24 文档、198.18/15 基准测试、198.51.100/24 文档、203.0.113/24 文档
        if a == 192 && b == 0 && (c == 0 || c == 2) { return false }
        if a == 198 && (b == 18 || b == 19) { return false }
        if a == 198 && b == 51 && c == 100 { return false }
        if a == 203 && b == 0 && c == 113 { return false }
        // 224/4 组播、240/4 保留、255.255.255.255 广播
        if a >= 224 { return false }
        return true
    }

    // MARK: - IPv6

    /// 解析 IPv6 文本（支持 `::` 压缩与结尾内嵌 IPv4），返回 8 组 16 位值。
    static func ipv6Groups(_ raw: String) -> [UInt16]? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("[") && text.hasSuffix("]") {
            text = String(text.dropFirst().dropLast())
        }
        guard !text.isEmpty, text.contains(":") else { return nil }
        // 结尾内嵌 IPv4：转成两组十六进制
        if let lastColon = text.lastIndex(of: ":") {
            let tail = String(text[text.index(after: lastColon)...])
            if tail.contains(".") {
                guard let v4 = ipv4Value(tail) else { return nil }
                let hi = UInt16((v4 >> 16) & 0xFFFF)
                let lo = UInt16(v4 & 0xFFFF)
                text = String(text[..<text.index(after: lastColon)]) + String(hi, radix: 16) + ":" + String(lo, radix: 16)
            }
        }
        guard !text.contains("%") else { return nil }   // 去掉 zone id 的地址不接受

        let halves = text.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }

        func groups(_ part: String) -> [UInt16]? {
            if part.isEmpty { return [] }
            var out: [UInt16] = []
            for piece in part.split(separator: ":", omittingEmptySubsequences: false) {
                guard !piece.isEmpty, piece.count <= 4 else { return nil }
                guard let n = UInt16(piece, radix: 16) else { return nil }
                out.append(n)
            }
            return out
        }

        if halves.count == 1 {
            guard let g = groups(halves[0]), g.count == 8 else { return nil }
            return g
        }
        guard let head = groups(halves[0]), let tail = groups(halves[1]) else { return nil }
        guard head.count + tail.count <= 7 else { return nil }
        let zeros = [UInt16](repeating: 0, count: 8 - head.count - tail.count)
        return head + zeros + tail
    }

    static func isIPv6Literal(_ raw: String) -> Bool { ipv6Groups(raw) != nil }

    static func isPublicIPv6(_ raw: String) -> Bool {
        guard let g = ipv6Groups(raw) else { return false }
        return isPublicIPv6Groups(g)
    }

    static func isPublicIPv6Groups(_ g: [UInt16]) -> Bool {
        guard g.count == 8 else { return false }
        // :: 与 ::1
        if g.allSatisfy({ $0 == 0 }) { return false }
        if g[0...6].allSatisfy({ $0 == 0 }) && g[7] == 1 { return false }
        // IPv4 映射 ::ffff:a.b.c.d
        if g[0...4].allSatisfy({ $0 == 0 }) && g[5] == 0xFFFF {
            let v = (UInt32(g[6]) << 16) | UInt32(g[7])
            return isPublicIPv4Value(v)
        }
        // fc00::/7 ULA
        if (g[0] & 0xFE00) == 0xFC00 { return false }
        // fe80::/10 链路本地
        if (g[0] & 0xFFC0) == 0xFE80 { return false }
        // ff00::/8 组播
        if (g[0] & 0xFF00) == 0xFF00 { return false }
        // 2001:db8::/32 文档
        if g[0] == 0x2001 && g[1] == 0x0DB8 { return false }
        // 3fff::/20 文档（新保留）
        if g[0] == 0x3FFF && (g[1] & 0xF000) == 0 { return false }
        // 2001::/32 Teredo
        if g[0] == 0x2001 && g[1] == 0 { return false }
        // 2001:2::/48 基准测试
        if g[0] == 0x2001 && g[1] == 2 && g[2] == 0 { return false }
        // 2001:20::/28 ORCHIDv2
        if g[0] == 0x2001 && (g[1] & 0xFFF0) == 0x0020 { return false }
        // 64:ff9b::/96 NAT64 是合法公网映射，允许
        return true
    }

    // MARK: - 域名

    static func isValidDomain(_ raw: String) -> Bool {
        var text = raw.lowercased()
        if text.hasSuffix(".") { text.removeLast() }
        guard !text.isEmpty, text.count <= 253 else { return false }
        guard text != "localhost" else { return false }
        if text.hasSuffix(".local") || text.hasSuffix(".internal") { return false }
        if text.hasSuffix(".localhost") || text.hasSuffix(".lan") || text.hasSuffix(".home.arpa") { return false }
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        for label in labels {
            guard (1...63).contains(label.count) else { return false }
            guard label.first != "-", label.last != "-" else { return false }
            for ch in label {
                guard ch.isLetter && ch.isASCII || ch.isNumber && ch.isASCII || ch == "-" else { return false }
            }
        }
        // 顶级域至少两位字母，避免把 1.2.3.4 这类数字串当域名
        guard let tld = labels.last, tld.count >= 2, tld.allSatisfy({ $0.isLetter }) else { return false }
        return true
    }

    /// 是否是可对外拨号的公网主机（IPv4 / IPv6 / 域名三选一）。
    static func isPublicHost(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if isIPv4Literal(text) { return isPublicIPv4(text) }
        if text.hasPrefix("[") || text.contains(":") { return isPublicIPv6(text) }
        return isValidDomain(text)
    }

    /// 规范形式：域名小写去尾点，IPv6 去方括号，IPv4 原样。
    static func canonicalHost(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("[") && text.hasSuffix("]") { text = String(text.dropFirst().dropLast()) }
        if isIPv4Literal(text) { return text }
        if isIPv6Literal(text) { return text.lowercased() }
        if text.hasSuffix(".") { text.removeLast() }
        return text.lowercased()
    }

    /// 显示形式：IPv6 加方括号。
    static func displayHost(_ raw: String) -> String {
        let host = canonicalHost(raw)
        return host.contains(":") ? "[\(host)]" : host
    }
}
