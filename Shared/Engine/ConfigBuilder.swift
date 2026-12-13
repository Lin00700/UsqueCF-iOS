import Foundation

/// 一次隧道启动所需的全部参数。App 侧组装，生成 sing-box 配置后交给扩展。
struct TunnelPlan {
    var nodes: [ProxyNode] = []
    var selectionMode: ProxySelectionMode = .manual
    var selectedNodeID: UUID?
    var chain = ChainConfig()
    var warpProfiles: [WarpProfile] = []
    var warpProfileID: UUID?
    var endpoint: WarpEndpoint?
    var rules: [RoutingRule] = []
    var adBlock: Bool = true
    var customAdDomains: [String] = []
    var bypassCN: Bool = true
    var globalProxy: Bool = false
    /// 「仅广告拦截」场景：默认直连，只拦规则里的域名
    var directFinal: Bool = false
    var dns: EncryptedDNS = .standard
    var auto: SingBoxAutoPolicy = SingBoxAutoPolicy()
    var logLevel: String = "info"
    var categoryPolicies: [ProxyTrafficCategory: ProxyGroupPolicy] = [:]

    func node(id: UUID?) -> ProxyNode? {
        guard let id else { return nil }
        return nodes.first { $0.id == id }
    }

    func warp(id: UUID?) -> WarpProfile? {
        guard let id else { return nil }
        return warpProfiles.first { $0.id == id }
    }

    var selectedNode: ProxyNode? {
        if let selected = nodes.first(where: { $0.id == selectedNodeID }), SingBoxConfig.isSupported(selected) {
            return selected
        }
        return nodes.first(where: SingBoxConfig.isSupported)
    }

    var mainWarp: WarpProfile? { warp(id: warpProfileID) }
}

/// 把场景 / 节点 / 端点 / 规则 / DNS 组装成 sing-box 1.11 配置。
enum ConfigBuilder {
    static let chainEntryTag = "chain-entry"
    static let chainExitWarpTag = "chain-exit-warp"
    static let chainExitSOCKSTag = "chain-exit-socks"
    static let chainExitHTTPTag = "chain-exit-http"
    static let warpTag = "warp"

    struct ChainResolution {
        var entryTag: String
        var exitTag: String
        var entryOutbound: [String: Any]?
        var exitOutbound: [String: Any]?
    }

    /// 解析链式代理：入口出站 + 落地出站（带 detour）。任一侧不可用就返回 nil。
    static func resolveChain(_ plan: TunnelPlan) -> ChainResolution? {
        guard plan.chain.enabled else { return nil }
        guard plan.chain.isRunnable(resolveNode: { plan.node(id: $0) }, resolveWarp: { plan.warp(id: $0) }) else {
            return nil
        }
        var entryTag = chainEntryTag
        var entryOutbound: [String: Any]?
        switch plan.chain.entryKind {
        case .warp:
            guard let profile = plan.warp(id: plan.chain.entryWarpProfileID) else { return nil }
            entryTag = chainEntryTag
            entryOutbound = profile.outbound(tag: entryTag, endpoint: plan.endpoint)
        case .node:
            guard let node = plan.node(id: plan.chain.entryNodeID) else { return nil }
            entryTag = SingBoxConfig.nodeTag(node)
        }

        switch plan.chain.exitKind {
        case .node:
            guard let node = plan.node(id: plan.chain.exitNodeID) else { return nil }
            return ChainResolution(entryTag: entryTag, exitTag: SingBoxConfig.nodeTag(node),
                                   entryOutbound: entryOutbound, exitOutbound: nil)
        case .warp:
            guard let profile = plan.warp(id: plan.chain.exitWarpProfileID) else { return nil }
            return ChainResolution(entryTag: entryTag, exitTag: chainExitWarpTag,
                                   entryOutbound: entryOutbound,
                                   exitOutbound: profile.outbound(tag: chainExitWarpTag,
                                                                  endpoint: plan.endpoint,
                                                                  detour: entryTag))
        case .socks5:
            let host = HostValidator.canonicalHost(plan.chain.socksHost)
            guard !host.isEmpty, (1...65535).contains(plan.chain.socksPort) else { return nil }
            var o: [String: Any] = ["type": "socks", "tag": chainExitSOCKSTag, "server": host,
                                    "server_port": plan.chain.socksPort, "version": "5", "detour": entryTag]
            if !plan.chain.socksUser.isEmpty { o["username"] = plan.chain.socksUser }
            if !plan.chain.socksPass.isEmpty { o["password"] = plan.chain.socksPass }
            return ChainResolution(entryTag: entryTag, exitTag: chainExitSOCKSTag,
                                   entryOutbound: entryOutbound, exitOutbound: o)
        case .http:
            let host = HostValidator.canonicalHost(plan.chain.httpHost)
            guard !host.isEmpty, (1...65535).contains(plan.chain.httpPort) else { return nil }
            var o: [String: Any] = ["type": "http", "tag": chainExitHTTPTag, "server": host,
                                    "server_port": plan.chain.httpPort, "detour": entryTag]
            if !plan.chain.httpUser.isEmpty { o["username"] = plan.chain.httpUser }
            if !plan.chain.httpPass.isEmpty { o["password"] = plan.chain.httpPass }
            return ChainResolution(entryTag: entryTag, exitTag: chainExitHTTPTag,
                                   entryOutbound: entryOutbound, exitOutbound: o)
        }
    }

    /// 生成 sing-box 配置。
    /// - Parameter includeClashAPI: 是否带上 `experimental.clash_api`。
    ///   运行时（Libbox）必须带上它才有实时流量 / 分流观察；
    ///   CI 里用未开 `with_clash_api` 标签的 sing-box CLI 校验配置结构时传 false。
    static func build(_ plan: TunnelPlan, includeClashAPI: Bool = true) -> String {
        let usable = plan.nodes.filter(SingBoxConfig.isSupported)
        var byID: [UUID: ProxyNode] = [:]
        for n in usable { byID[n.id] = n }

        let chain = resolveChain(plan)
        let mainWarp = plan.mainWarp
        let hasProxy = !usable.isEmpty || chain != nil || (mainWarp?.isComplete ?? false)

        var outbounds: [[String: Any]] = []

        // 1) 节点出站（链式落地节点带上入口 detour）
        for node in usable {
            let detour: String?
            if let chain, plan.chain.exitKind == .node, plan.chain.exitNodeID == node.id {
                detour = chain.entryTag
            } else {
                detour = SingBoxConfig.detourTag(for: node, byID: byID)
            }
            outbounds.append(SingBoxConfig.outbound(node, tag: SingBoxConfig.nodeTag(node), detour: detour))
        }

        // 2) WARP / 链式出站
        if let chain {
            if let entry = chain.entryOutbound { outbounds.append(entry) }
            if let exit = chain.exitOutbound { outbounds.append(exit) }
        } else if let mainWarp, mainWarp.isComplete {
            outbounds.append(mainWarp.outbound(tag: warpTag, endpoint: plan.endpoint))
        }

        // 注意：sing-box 1.11 的 direct 出站没有 domain_resolver 字段（1.12 才有），
        // 直连 DNS 一律用字面 IP，避免配置被内核拒绝。
        let direct: [String: Any] = ["type": "direct", "tag": "direct"]
        outbounds.append(direct)

        // 3) 选择器与优选组
        // 链式模式只暴露链的落地：否则选择器 / 优选组可能绕过前置入口，链路就形同虚设。
        let nodeTags = usable.map { SingBoxConfig.nodeTag($0) }
        let groupTags: [String]
        let autoAvailable: Bool

        if let chain {
            let exitTag = chain.exitTag
            outbounds.append(["type": "selector", "tag": "proxy",
                              "outbounds": [exitTag, "direct"], "default": exitTag])
            groupTags = ["proxy", "direct", exitTag]
            autoAvailable = false
        } else {
            var primaryTag: String = "direct"
            if let mainWarp, mainWarp.isComplete,
               !usable.contains(where: { $0.id == plan.selectedNodeID }) {
                primaryTag = warpTag
            } else if let selected = plan.selectedNode {
                primaryTag = SingBoxConfig.nodeTag(selected)
            } else if mainWarp?.isComplete == true {
                primaryTag = warpTag
            }

            var candidateTags: [String] = []
            func appendTag(_ tag: String) {
                guard tag != "direct", !candidateTags.contains(tag) else { return }
                candidateTags.append(tag)
            }
            if mainWarp?.isComplete == true { appendTag(warpTag) }
            appendTag(primaryTag)
            for tag in nodeTags { appendTag(tag) }

            if candidateTags.isEmpty {
                outbounds.append(["type": "selector", "tag": "proxy", "outbounds": ["direct"]])
                groupTags = ["proxy", "direct"]
                autoAvailable = false
            } else {
                let autoGroup: [String: Any] = [
                    "type": "urltest", "tag": "auto", "outbounds": candidateTags,
                    "url": SingBoxConfig.nodeProbeURL, "interval": plan.auto.intervalText,
                    "tolerance": plan.auto.tolerance, "idle_timeout": "30m"
                ]
                outbounds.append(autoGroup)
                var members: [String] = []
                if plan.selectionMode == .automatic {
                    members.append("auto")
                } else {
                    members.append(primaryTag)
                }
                for tag in candidateTags where !members.contains(tag) { members.append(tag) }
                if plan.selectionMode != .automatic { members.append("auto") }
                let defaultTag = plan.selectionMode == .automatic ? "auto" : primaryTag
                outbounds.append(["type": "selector", "tag": "proxy", "outbounds": members, "default": defaultTag])
                groupTags = ["proxy", "auto", "direct"] + candidateTags
                autoAvailable = true
            }
        }

        // 分类选择器：只在使用分类策略时生成，减少出站数量
        for category in ProxyTrafficCategory.allCases {
            guard let policy = plan.categoryPolicies[category], policy != .follow else { continue }
            let def: String
            switch policy {
            case .direct: def = "direct"
            case .auto: def = autoAvailable ? "auto" : "proxy"
            case .proxy, .follow: def = "proxy"
            }
            outbounds.append(["type": "selector", "tag": SingBoxConfig.groupTag(category),
                              "outbounds": groupTags, "default": def])
        }

        // 4) 路由规则
        var routeRules: [[String: Any]] = [
            ["action": "sniff", "timeout": "500ms", "sniffer": ["tls", "http", "quic", "dns"]]
        ]
        var dnsRules: [[String: Any]] = []

        // 直连 DNS 的字面 IP 必须先放行，否则 DoH 自己也进隧道
        var directBootstrapIPs: [String] = []
        for address in [plan.dns.directServer, plan.dns.directBackup] {
            if let host = URL(string: address)?.host, HostValidator.isIPv4Literal(host) {
                let cidr = host + "/32"
                if !directBootstrapIPs.contains(cidr) { directBootstrapIPs.append(cidr) }
            }
        }
        if !directBootstrapIPs.isEmpty {
            routeRules.append(["ip_cidr": directBootstrapIPs, "outbound": "direct"])
        }

        routeRules.append(["protocol": "dns", "action": "hijack-dns"])
        routeRules.append(["ip_cidr": ["172.19.0.2/32", "127.0.0.1/32"], "port": 53, "action": "hijack-dns"])
        routeRules.append(["port": 53, "action": "hijack-dns"])

        // 用户规则（保持录入顺序，拦截优先于放行）
        let ordered = plan.rules.filter(\.enabled).filter(\.isValid)
        for rule in ordered {
            let value = rule.normalizedValue
            var entry: [String: Any] = [:]
            switch rule.kind {
            case .domainSuffix: entry["domain_suffix"] = [value]
            case .domainKeyword: entry["domain_keyword"] = [value]
            case .domainExact: entry["domain"] = [value]
            case .ipCIDR: entry["ip_cidr"] = [value]
            }
            switch rule.target {
            case .reject:
                entry["action"] = "reject"
            case .direct:
                entry["outbound"] = "direct"
            case .proxy:
                entry["outbound"] = hasProxy ? "proxy" : "direct"
            }
            routeRules.append(entry)
            if rule.kind != .ipCIDR && hasProxy {
                let server = rule.target == .direct ? "dns-direct" : "dns-proxy"
                var dnsRule: [String: Any] = ["server": server]
                switch rule.kind {
                case .domainSuffix: dnsRule["domain_suffix"] = [value]
                case .domainKeyword: dnsRule["domain_keyword"] = [value]
                case .domainExact: dnsRule["domain"] = [value]
                case .ipCIDR: break
                }
                dnsRules.append(dnsRule)
            }
        }

        // 广告 / 追踪拦截
        var adDomains = plan.adBlock ? AdBlockList.suffixes : []
        if !plan.customAdDomains.isEmpty { adDomains.append(contentsOf: plan.customAdDomains) }
        if !adDomains.isEmpty {
            routeRules.append(["domain_suffix": dedupe(adDomains), "action": "reject"])
            if hasProxy {
                dnsRules.append(["domain_suffix": dedupe(adDomains), "server": "dns-direct"])
            }
        }

        routeRules.append(["ip_is_private": true, "outbound": "direct"])

        if plan.bypassCN && hasProxy {
            routeRules.append(["domain_suffix": SingBoxConfig.cnSuffixes, "outbound": "direct"])
            dnsRules.append(["domain_suffix": SingBoxConfig.cnSuffixes, "server": "dns-direct"])
        }

        for category in ProxyTrafficCategory.allCases {
            guard let policy = plan.categoryPolicies[category], policy != .follow else { continue }
            let out: String
            switch policy {
            case .direct: out = "direct"
            case .auto: out = (hasProxy && autoAvailable) ? "auto" : (hasProxy ? "proxy" : "direct")
            case .proxy, .follow: out = hasProxy ? SingBoxConfig.groupTag(category) : "direct"
            }
            routeRules.append(["domain_suffix": category.suffixes, "outbound": out])
            if hasProxy {
                dnsRules.append(["domain_suffix": category.suffixes,
                                 "server": policy == .direct ? "dns-direct" : "dns-proxy"])
            }
        }

        // 节点 / WARP 服务器地址直连，避免自己绕进隧道
        var serverCIDRs: [String] = []
        for node in usable {
            if HostValidator.isIPv4Literal(node.server) { serverCIDRs.append(node.server + "/32") }
        }
        if let mainWarp, HostValidator.isIPv4Literal(mainWarp.endpointHost) {
            serverCIDRs.append(mainWarp.endpointHost + "/32")
        }
        if let endpoint = plan.endpoint, HostValidator.isIPv4Literal(endpoint.host) {
            serverCIDRs.append(endpoint.host + "/32")
        }
        serverCIDRs = dedupe(serverCIDRs)
        if !serverCIDRs.isEmpty {
            routeRules.append(["ip_cidr": serverCIDRs, "outbound": "direct"])
        }

        let finalOutbound = (plan.directFinal || !hasProxy) ? "direct" : "proxy"

        // 5) DNS
        var dnsServers: [[String: Any]] = []
        func addDNSServer(tag: String, address: String, detour: String) {
            guard DNSValidator.isValid(address) else { return }
            if dnsServers.contains(where: { ($0["address"] as? String) == address }) { return }
            dnsServers.append(["tag": tag, "address": address, "detour": detour])
        }
        let proxyDetour = hasProxy ? "proxy" : "direct"
        addDNSServer(tag: "dns-proxy", address: plan.dns.proxyServer, detour: proxyDetour)
        addDNSServer(tag: "dns-direct", address: plan.dns.directServer, detour: "direct")
        addDNSServer(tag: "dns-proxy-backup", address: plan.dns.proxyBackup, detour: proxyDetour)
        addDNSServer(tag: "dns-direct-backup", address: plan.dns.directBackup, detour: "direct")
        if dnsServers.isEmpty {
            dnsServers.append(["tag": "dns-direct", "address": "https://223.5.5.5/dns-query", "detour": "direct"])
        }
        let directTag = dnsServers.first(where: { ($0["tag"] as? String) == "dns-direct" })?["tag"] as? String
            ?? (dnsServers.first?["tag"] as? String ?? "dns-direct")
        let dns: [String: Any] = [
            "servers": dnsServers,
            "rules": dnsRules,
            "final": directTag,
            "strategy": plan.dns.preferIPv4 ? "prefer_ipv4" : "prefer_ipv6",
            "independent_cache": plan.dns.independentCache
        ]

        // 6) TUN 入口
        var tunExcludes = serverCIDRs
        tunExcludes.append(contentsOf: directBootstrapIPs)
        var tun: [String: Any] = [
            "type": "tun", "tag": "tun-in",
            "address": ["172.19.0.1/30"],
            "mtu": 1500,
            "auto_route": true,
            "strict_route": false,
            "stack": "system"
        ]
        // sing-box 1.10 起旧字段 inet4_route_exclude_address 已废弃（1.11 直接 FATAL），
        // 新字段是 route_exclude_address。
        let excludes = dedupe(tunExcludes)
        if !excludes.isEmpty { tun["route_exclude_address"] = excludes }

        let route: [String: Any] = [
            "rules": routeRules,
            "final": finalOutbound,
            "auto_detect_interface": true
        ]
        let log: [String: Any] = ["level": plan.logLevel, "timestamp": true]
        let clash: [String: Any] = ["external_controller": "127.0.0.1:\(SingBoxConfig.controlPort)",
                                    "default_mode": "rule"]
        let experimental: [String: Any] = ["clash_api": clash]
        var config: [String: Any] = [
            "log": log, "dns": dns, "inbounds": [tun], "outbounds": outbounds,
            "route": route
        ]
        if includeClashAPI { config["experimental"] = experimental }
        let data = (try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// 连接前的自检：返回人类可读的问题列表，空数组表示可以连。
    static func problems(_ plan: TunnelPlan) -> [String] {
        var issues: [String] = []
        if plan.chain.enabled {
            if !plan.chain.isRunnable(resolveNode: { plan.node(id: $0) }, resolveWarp: { plan.warp(id: $0) }) {
                issues.append("链式代理没配完整：入口和落地都要选齐，且不能是同一个节点")
            }
        }
        if let warp = plan.mainWarp, !warp.isComplete {
            issues.append("WARP 账号「\(warp.name)」的私钥 / 对公钥不是 32 字节 base64，或入口没填好")
        }
        if plan.chain.enabled, plan.chain.entryKind == .warp,
           let entry = plan.warp(id: plan.chain.entryWarpProfileID), !entry.isComplete {
            issues.append("链式入口的 WARP 账号没填好")
        }
        if plan.chain.enabled, plan.chain.exitKind == .warp,
           let exit = plan.warp(id: plan.chain.exitWarpProfileID), !exit.isComplete {
            issues.append("链式落地的 WARP 账号没填好")
        }
        let chainRunnable = plan.chain.isRunnable(resolveNode: { plan.node(id: $0) }, resolveWarp: { plan.warp(id: $0) })
        let hasProxy = plan.nodes.contains(where: SingBoxConfig.isSupported)
            || chainRunnable
            || (plan.mainWarp?.isComplete ?? false)
        if !hasProxy && !plan.adBlock && plan.rules.filter(\.enabled).isEmpty {
            issues.append("没有可用节点 / WARP 账号，也没有拦截规则")
        }
        if !DNSValidator.isValid(plan.dns.proxyServer) {
            issues.append("代理侧 DNS 地址格式不对")
        }
        if !DNSValidator.isValid(plan.dns.directServer) {
            issues.append("直连侧 DNS 地址格式不对")
        }
        return issues
    }

    static func dedupe(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for value in values where !value.isEmpty {
            if seen.insert(value).inserted { out.append(value) }
        }
        return out
    }

    /// 生效链路摘要，用于首页 / 诊断页展示。
    static func summary(_ plan: TunnelPlan) -> [String] {
        var lines: [String] = []
        if let chain = resolveChain(plan) {
            lines.append("链路：" + plan.chain.summary(resolveNode: { plan.node(id: $0) },
                                                      resolveWarp: { plan.warp(id: $0) }))
            if let endpoint = plan.endpoint {
                lines.append("入口端点：" + endpoint.fullText)
            }
            _ = chain
        } else if let warp = plan.mainWarp, warp.isComplete, plan.selectedNode == nil {
            lines.append("出口：WARP " + warp.tier.shortTitle + " · " + (plan.endpoint?.fullText ?? warp.endpointText))
        } else if let node = plan.selectedNode {
            var line = "出口：" + node.name + " · " + ProxyProtocol.title(node.proto) + " · " + node.detail
            if let chainNodes = Optional(SingBoxConfig.detourChain(nodes: plan.nodes, node: node)), !chainNodes.isEmpty {
                line += "（前置 " + chainNodes.map(\.name).joined(separator: " → ") + "）"
            }
            lines.append(line)
        } else {
            lines.append("出口：直连（尚未添加可用节点）")
        }
        lines.append("分流：" + (plan.directFinal ? "仅拦截" : plan.globalProxy ? "全局代理" : plan.bypassCN ? "国内直连 + 规则分流" : "规则分流")
                     + (plan.adBlock ? " · 广告拦截" : "")
                     + " · 规则 \(plan.rules.filter(\.enabled).count) 条")
        lines.append("DNS：" + plan.dns.summary)
        return lines
    }

    /// 导出用脱敏：把私钥、密码、UUID 等凭据换成占位符，保留结构与服务器地址。
    static func redacted(_ json: String) -> String {
        guard let data = json.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return LogSanitizer.sanitize(json)
        }
        let secretKeys: Set<String> = ["private_key", "password", "uuid", "pre_shared_key", "public_key",
                                       "short_id", "plugin_opts", "obfs", "username"]
        func scrub(_ value: Any) -> Any {
            if let dict = value as? [String: Any] {
                var out: [String: Any] = [:]
                for (key, item) in dict {
                    if secretKeys.contains(key), !(item is [String: Any]) {
                        out[key] = "••••"
                    } else {
                        out[key] = scrub(item)
                    }
                }
                return out
            }
            if let list = value as? [Any] { return list.map(scrub) }
            return value
        }
        let scrubbed = scrub(root)
        guard let out = try? JSONSerialization.data(withJSONObject: scrubbed, options: [.sortedKeys, .prettyPrinted]),
              let text = String(data: out, encoding: .utf8) else {
            return LogSanitizer.sanitize(json)
        }
        return text
    }
}
