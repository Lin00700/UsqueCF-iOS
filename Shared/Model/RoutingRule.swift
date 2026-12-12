import Foundation

/// 分流规则：域名 / CIDR → DIRECT / PROXY / REJECT。
struct RoutingRule: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case domainSuffix
        case domainKeyword
        case domainExact
        case ipCIDR

        var id: String { rawValue }

        var title: String {
            switch self {
            case .domainSuffix: return "域名后缀"
            case .domainKeyword: return "域名关键词"
            case .domainExact: return "完整域名"
            case .ipCIDR: return "IP / CIDR"
            }
        }

        var placeholder: String {
            switch self {
            case .domainSuffix: return "如 netflix.com"
            case .domainKeyword: return "如 doubleclick"
            case .domainExact: return "如 www.google.com"
            case .ipCIDR: return "如 1.2.3.0/24 或 2001:db8::/32"
            }
        }
    }

    enum Target: String, Codable, CaseIterable, Identifiable {
        case direct
        case proxy
        case reject

        var id: String { rawValue }

        var title: String {
            switch self {
            case .direct: return "直连"
            case .proxy: return "代理"
            case .reject: return "拦截"
            }
        }

        var short: String {
            switch self {
            case .direct: return "DIRECT"
            case .proxy: return "PROXY"
            case .reject: return "REJECT"
            }
        }

        var symbol: String {
            switch self {
            case .direct: return "arrow.right.circle"
            case .proxy: return "cloud"
            case .reject: return "hand.raised"
            }
        }
    }

    var id = UUID()
    var kind: Kind = .domainSuffix
    var value: String = ""
    var target: Target = .proxy
    var enabled: Bool = true

    var normalizedValue: String { RuleValidator.normalize(kind: kind, value: value) ?? value }

    var isValid: Bool { RuleValidator.isValid(kind: kind, value: value) }
}

enum RuleValidator {
    /// 规范化：去空白、去协议与路径、域名小写、CIDR 去多余空格。
    static func normalize(kind: RoutingRule.Kind, value: String) -> String? {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        switch kind {
        case .domainSuffix, .domainExact:
            if text.contains("://"), let url = URL(string: text), let host = url.host {
                text = host
            }
            if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
            text = HostValidator.canonicalHost(text)
            while text.hasPrefix("*.") { text = String(text.dropFirst(2)) }
            while text.hasPrefix(".") { text = String(text.dropFirst()) }
            return text
        case .domainKeyword:
            return text.lowercased()
        case .ipCIDR:
            text = text.replacingOccurrences(of: " ", with: "")
            return text
        }
    }

    static func isValid(kind: RoutingRule.Kind, value: String) -> Bool {
        guard let text = normalize(kind: kind, value: value), !text.isEmpty else { return false }
        switch kind {
        case .domainSuffix, .domainExact:
            if text == "localhost" { return false }
            if HostValidator.isIPv4Literal(text) || HostValidator.isIPv6Literal(text) { return false }
            let labels = text.split(separator: ".")
            guard labels.count >= 1, !labels.contains(where: { $0.isEmpty }) else { return false }
            return text.count <= 253 && !text.contains(" ")
        case .domainKeyword:
            return (2...64).contains(text.count) && !text.contains(" ") && !text.contains("/")
        case .ipCIDR:
            let parts = text.split(separator: "/", omittingEmptySubsequences: false)
            if parts.count == 1 {
                return HostValidator.isIPv4Literal(text) || HostValidator.isIPv6Literal(text)
            }
            guard parts.count == 2, let prefix = Int(parts[1]) else { return false }
            let host = String(parts[0])
            if HostValidator.isIPv4Literal(host) { return (0...32).contains(prefix) }
            if HostValidator.isIPv6Literal(host) { return (0...128).contains(prefix) }
            return false
        }
    }
}

/// 内置广告 / 追踪拦截清单：全部按域名后缀匹配，走 REJECT。
enum AdBlockList {
    static let suffixes: [String] = [
        // 广告交易与投放
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adservice.google.com",
        "googletagservices.com", "googletagmanager.com", "adnxs.com", "adsrvr.org", "advertising.com",
        "criteo.com", "criteo.net", "taboola.com", "outbrain.com", "smartadserver.com", "pubmatic.com",
        "rubiconproject.com", "openx.net", "casalemedia.com", "33across.com", "sharethrough.com",
        "media.net", "moatads.com", "adcolony.com", "unityads.unity3d.com", "applovin.com",
        "chartboost.com", "vungle.com", "ironsrc.com", "supersonicads.com", "inmobi.com",
        "startapp.com", "tapjoy.com", "mopub.com", "adform.net", "adroll.com", "quantserve.com",
        "scorecardresearch.com", "bluekai.com", "exelator.com", "demdex.net", "krxd.net",
        "adsafeprotected.com", "serving-sys.com", "flashtalking.com", "yieldmo.com", "teads.tv",
        "spotxchange.com", "springserve.com", "tremorhub.com", "undertone.com", "zedo.com",
        "advertising.amazon.com", "amazon-adsystem.com", "adsystem.amazon.com",
        // 移动归因与统计
        "adjust.com", "appsflyer.com", "branch.io", "kochava.com", "singular.net", "tenjin.io",
        "umeng.com", "umengcloud.com", "cnzz.com", "hm.baidu.com", "pos.baidu.com", "cpro.baidu.com",
        "tanx.com", "mmstat.com", "talkingdata.com", "talkingdata.net", "growingio.com",
        "sensorsdata.cn", "getui.com", "igexin.com", "jpush.cn", "mob.com", "mobads.baidu.com",
        "gdt.qq.com", "e.qq.com", "pgdt.gtimg.cn", "adx.360.cn", "union.360.cn", "miaozhen.com",
        "admaster.com.cn", "gridsumdissector.com", "irs01.com", "51.la", "cnzz.net",
        // 弹窗 / 推广 / 挖矿
        "popads.net", "popcash.net", "propellerads.com", "adcash.com", "clickadu.com",
        "hilltopads.net", "exoclick.com", "juicyads.com", "trafficjunky.com", "plugrush.com",
        "coinhive.com", "coin-hive.com", "cryptoloot.pro", "webminepool.com", "authedmine.com",
        // 隐私追踪
        "facebook.net", "connect.facebook.net", "analytics.twitter.com", "static.ads-twitter.com",
        "ads.linkedin.com", "px.ads.linkedin.com", "bat.bing.com", "clarity.ms",
        "hotjar.com", "fullstory.com", "mouseflow.com", "inspectlet.com", "luckyorange.com",
        "segment.io", "segment.com", "mixpanel.com", "amplitude.com", "heap.io", "keen.io",
        "bugsnag.com", "newrelic.com", "sentry-cdn.com", "onetrust.com", "cookielaw.org"
    ]

    /// 命中广告清单的域名后缀（用于列表展示与测试）
    static func matches(_ host: String) -> Bool {
        let target = HostValidator.canonicalHost(host)
        return suffixes.contains { target == $0 || target.hasSuffix("." + $0) }
    }

    /// 自定义清单文本（每行一个域名，允许 # 注释）→ 去重后的后缀数组
    static func parseCustom(_ text: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "," }) {
            var line = String(raw).trimmingCharacters(in: .whitespaces)
            if let hash = line.firstIndex(of: "#") { line = String(line[..<hash]).trimmingCharacters(in: .whitespaces) }
            guard !line.isEmpty else { continue }
            if line.hasPrefix("||") {
                line = String(line.dropFirst(2))
                if let caret = line.firstIndex(of: "^") { line = String(line[..<caret]) }
            }
            while line.hasPrefix("*.") { line = String(line.dropFirst(2)) }
            guard let normalized = RuleValidator.normalize(kind: .domainSuffix, value: line), !normalized.isEmpty else { continue }
            if seen.insert(normalized).inserted { out.append(normalized) }
        }
        return out
    }
}
