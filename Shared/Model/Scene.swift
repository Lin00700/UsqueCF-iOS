import Foundation

/// 链式代理：前置入口 → 落地出口。生成 sing-box 的 `detour` 出站链。
enum ChainEntryKind: String, Codable, CaseIterable, Identifiable {
    case warp
    case node

    var id: String { rawValue }

    var title: String {
        switch self {
        case .warp: return "WARP 入口"
        case .node: return "代理节点入口"
        }
    }

    var symbol: String {
        switch self {
        case .warp: return "cloud"
        case .node: return "point.3.connected.trianglepath.dotted"
        }
    }
}

enum ChainExitKind: String, Codable, CaseIterable, Identifiable {
    case node
    case warp
    case socks5
    case http

    var id: String { rawValue }

    var title: String {
        switch self {
        case .node: return "代理节点"
        case .warp: return "WireGuard / WARP"
        case .socks5: return "SOCKS5"
        case .http: return "HTTP 代理"
        }
    }

    var symbol: String {
        switch self {
        case .node: return "point.3.filled.connected.trianglepath.dotted"
        case .warp: return "shield.lefthalf.filled"
        case .socks5: return "s.circle"
        case .http: return "h.circle"
        }
    }
}

struct ChainConfig: Codable, Hashable {
    var enabled: Bool = false
    var entryKind: ChainEntryKind = .warp
    var entryNodeID: UUID?
    var entryWarpProfileID: UUID?
    var exitKind: ChainExitKind = .node
    var exitNodeID: UUID?
    var exitWarpProfileID: UUID?
    var socksHost: String = ""
    var socksPort: Int = 1080
    var socksUser: String = ""
    var socksPass: String = ""
    var httpHost: String = ""
    var httpPort: Int = 8080
    var httpUser: String = ""
    var httpPass: String = ""

    /// 链是否真的能生成配置：入口与出口都要有着落。
    func isRunnable(resolveNode: (UUID) -> ProxyNode?, resolveWarp: (UUID) -> WarpProfile?) -> Bool {
        guard enabled, entryReady(resolveNode: resolveNode, resolveWarp: resolveWarp),
              exitReady(resolveNode: resolveNode, resolveWarp: resolveWarp) else { return false }
        // 出入口是同一个节点等于没链
        if entryKind == .node, exitKind == .node, let a = entryNodeID, let b = exitNodeID, a == b { return false }
        return true
    }

    func entryReady(resolveNode: (UUID) -> ProxyNode?, resolveWarp: (UUID) -> WarpProfile?) -> Bool {
        switch entryKind {
        case .warp:
            guard let id = entryWarpProfileID, let profile = resolveWarp(id) else { return false }
            return profile.isComplete
        case .node:
            guard let id = entryNodeID, let node = resolveNode(id) else { return false }
            return SingBoxConfig.isSupported(node)
        }
    }

    func exitReady(resolveNode: (UUID) -> ProxyNode?, resolveWarp: (UUID) -> WarpProfile?) -> Bool {
        switch exitKind {
        case .node:
            guard let id = exitNodeID, let node = resolveNode(id) else { return false }
            return SingBoxConfig.isSupported(node)
        case .warp:
            guard let id = exitWarpProfileID, let profile = resolveWarp(id) else { return false }
            return profile.isComplete
        case .socks5:
            return !socksHost.isEmpty && (1...65535).contains(socksPort)
        case .http:
            return !httpHost.isEmpty && (1...65535).contains(httpPort)
        }
    }

    /// 界面上一行链路摘要：`WARP 162.159.192.1:2408 → 香港 01`
    func summary(resolveNode: (UUID) -> ProxyNode?, resolveWarp: (UUID) -> WarpProfile?) -> String {
        guard enabled else { return "未启用" }
        var entry = "?"
        switch entryKind {
        case .warp:
            if let id = entryWarpProfileID, let profile = resolveWarp(id) {
                entry = "WARP " + profile.endpointText
            } else {
                entry = "未选 WARP"
            }
        case .node:
            entry = entryNodeID.flatMap(resolveNode)?.name ?? "未选节点"
        }
        var exit = "?"
        switch exitKind {
        case .node:
            exit = exitNodeID.flatMap(resolveNode)?.name ?? "未选节点"
        case .warp:
            if let id = exitWarpProfileID, let profile = resolveWarp(id) {
                exit = "WARP " + profile.endpointText
            } else {
                exit = "未选 WARP"
            }
        case .socks5:
            exit = "SOCKS5 " + (socksHost.isEmpty ? "未填地址" : "\(socksHost):\(socksPort)")
        case .http:
            exit = "HTTP " + (httpHost.isEmpty ? "未填地址" : "\(httpHost):\(httpPort)")
        }
        return entry + " → " + exit
    }
}

/// 场景预设：把节点、订阅、规则与 DNS 打包成一套，一键切换。
enum ScenePreset: String, Codable, CaseIterable, Identifiable {
    case daily
    case global
    case chain
    case adOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: return "日常分流"
        case .global: return "全局加速"
        case .chain: return "链式落地"
        case .adOnly: return "仅广告拦截"
        }
    }

    var symbol: String {
        switch self {
        case .daily: return "sun.horizon"
        case .global: return "globe.asia.australia"
        case .chain: return "link"
        case .adOnly: return "shield.slash"
        }
    }

    var detail: String {
        switch self {
        case .daily: return "国内直连、广告拦截、规则分流，日常最省流"
        case .global: return "所有流量走代理，适合流媒体与国外站点"
        case .chain: return "入口 → 落地两跳，兼顾隐蔽与落地地区"
        case .adOnly: return "不开代理，只拦截广告与追踪域名"
        }
    }

    var tint: String {
        switch self {
        case .daily: return "pine"
        case .global: return "azurite"
        case .chain: return "gold"
        case .adOnly: return "cinnabar"
        }
    }
}

struct Scene: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var preset: ScenePreset?
    var selectionMode: ProxySelectionMode = .manual
    var selectedNodeID: UUID?
    var chain = ChainConfig()
    var warpProfileID: UUID?
    var subscriptionID: UUID?
    var endpointID: String?
    var bypassCN: Bool = true
    var adBlock: Bool = true
    var globalProxy: Bool = false
    var rules: [RoutingRule] = []
    var dns: EncryptedDNS = .standard
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var symbol: String { preset?.symbol ?? "seal" }

    var modeTitle: String {
        if globalProxy { return "全局" }
        if chain.enabled { return "链式" }
        if !bypassCN && !adBlock && rules.isEmpty { return "直连" }
        return "规则"
    }

    static func make(_ preset: ScenePreset) -> Scene {
        switch preset {
        case .daily:
            var scene = Scene(name: preset.title, preset: preset)
            scene.selectionMode = .manual
            scene.bypassCN = true
            scene.adBlock = true
            scene.globalProxy = false
            scene.chain = ChainConfig()
            return scene
        case .global:
            var scene = Scene(name: preset.title, preset: preset)
            scene.selectionMode = .automatic
            scene.bypassCN = false
            scene.adBlock = true
            scene.globalProxy = true
            scene.chain = ChainConfig()
            return scene
        case .chain:
            var scene = Scene(name: preset.title, preset: preset)
            scene.selectionMode = .manual
            scene.bypassCN = true
            scene.adBlock = true
            scene.globalProxy = false
            var chain = ChainConfig()
            chain.enabled = true
            chain.entryKind = .warp
            chain.exitKind = .node
            scene.chain = chain
            return scene
        case .adOnly:
            var scene = Scene(name: preset.title, preset: preset)
            scene.bypassCN = true
            scene.adBlock = true
            scene.globalProxy = false
            scene.chain = ChainConfig()
            return scene
        }
    }

    /// 场景里是否有可拨号的落地（广告拦截场景允许没有节点）。
    var needsNode: Bool { preset != .adOnly }
}
