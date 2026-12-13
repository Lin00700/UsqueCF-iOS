import Foundation
#if canImport(Combine)
import Combine
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 全部可持久化状态。存成一份 JSON 放进本机沙盒（Application Support），重签后仍能读回。
struct PersistedState: Codable {
    var version: Int = 1
    var nodes: [ProxyNode] = []
    var selectedNodeID: UUID?
    var warpProfiles: [WarpProfile] = []
    var warpProfileID: UUID?
    var subscriptions: [EndpointSubscription] = []
    var activeSubscriptionID: UUID?
    var scenes: [Scene] = []
    var activeSceneID: UUID?
    var draft: Scene = Scene(name: "当前配置")
    var customAdDomains: [String] = []
    var customAdText: String = ""
    var onDemand: Bool = true
    var compactLog: Bool = false
    var skin: String = "ink"
    var autoIntervalMinutes: Int = 5
    var autoToleranceMilliseconds: Int = 50
    var diagTargetID: String = DiagTarget.presets[0].id
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var nodes: [ProxyNode] = [] { didSet { persist() } }
    @Published var selectedNodeID: UUID? { didSet { persist() } }
    @Published var warpProfiles: [WarpProfile] = [] { didSet { persist() } }
    @Published var warpProfileID: UUID? { didSet { persist() } }
    @Published var subscriptions: [EndpointSubscription] = [] { didSet { persist() } }
    @Published var activeSubscriptionID: UUID? { didSet { persist() } }
    @Published var scenes: [Scene] = [] { didSet { persist() } }
    @Published var activeSceneID: UUID? { didSet { persist() } }
    @Published var draft: Scene = Scene(name: "当前配置") { didSet { persist() } }
    @Published var customAdDomains: [String] = [] { didSet { persist() } }
    @Published var customAdText: String = "" { didSet { persist() } }
    @Published var onDemand: Bool = true { didSet { persist() } }
    @Published var compactLog: Bool = false { didSet { persist() } }
    @Published var skin: ChineseSkin = .ink { didSet { persist() } }
    @Published var autoIntervalMinutes: Int = 5 { didSet { persist() } }
    @Published var autoToleranceMilliseconds: Int = 50 { didSet { persist() } }
    @Published var diagTargetID: String = DiagTarget.presets[0].id { didSet { persist() } }

    // 不持久化的运行时状态
    @Published var nodeLatency: [UUID: NodeLatency] = [:]
    @Published var probeResults: [String: EndpointProbeResult] = [:]
    @Published var endpointTrends: [String: [Int]] = [:]
    @Published var isProbingEndpoints = false
    @Published var probeError: String?
    @Published var isTestingNodes = false
    @Published var banner: String?

    private var isLoading = false
    private var saveTask: Task<Void, Never>?

    init() {
        load()
        if draft.name.isEmpty { draft = Scene(name: "当前配置") }
    }

    // MARK: - 持久化

    private func snapshot() -> PersistedState {
        PersistedState(nodes: nodes,
                       selectedNodeID: selectedNodeID,
                       warpProfiles: warpProfiles,
                       warpProfileID: warpProfileID,
                       subscriptions: subscriptions,
                       activeSubscriptionID: activeSubscriptionID,
                       scenes: scenes,
                       activeSceneID: activeSceneID,
                       draft: draft,
                       customAdDomains: customAdDomains,
                       customAdText: customAdText,
                       onDemand: onDemand,
                       compactLog: compactLog,
                       skin: skin.rawValue,
                       autoIntervalMinutes: autoIntervalMinutes,
                       autoToleranceMilliseconds: autoToleranceMilliseconds,
                       diagTargetID: diagTargetID)
    }

    private func persist() {
        guard !isLoading else { return }
        saveTask?.cancel()
        let state = snapshot()
        saveTask = Task { [state] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            Self.write(state)
        }
    }

    private static func write(_ state: PersistedState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        let url = AppEnv.supportDirectory.appendingPathComponent(AppEnv.stateFileName)
        try? data.write(to: url, options: .atomic)
    }

    private func load() {
        isLoading = true
        defer { isLoading = false }
        let url = AppEnv.supportDirectory.appendingPathComponent(AppEnv.stateFileName)
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            seedDefaultScenes()
            return
        }
        nodes = state.nodes.map(LinkParser.normalized)
        selectedNodeID = state.selectedNodeID
        warpProfiles = state.warpProfiles
        warpProfileID = state.warpProfileID
        subscriptions = state.subscriptions
        activeSubscriptionID = state.activeSubscriptionID
        scenes = state.scenes
        activeSceneID = state.activeSceneID
        draft = state.draft
        customAdDomains = state.customAdDomains
        customAdText = state.customAdText
        onDemand = state.onDemand
        compactLog = state.compactLog
        skin = ChineseSkin(rawValue: state.skin) ?? .ink
        autoIntervalMinutes = max(1, state.autoIntervalMinutes)
        autoToleranceMilliseconds = max(0, state.autoToleranceMilliseconds)
        diagTargetID = state.diagTargetID
        seedDefaultScenesIfNeeded()
    }

    private func seedDefaultScenes() {
        scenes = ScenePreset.allCases.map { Scene.make($0) }
        draft = scenes.first ?? Scene(name: "当前配置")
        activeSceneID = scenes.first?.id
    }

    private func seedDefaultScenesIfNeeded() {
        if scenes.isEmpty { seedDefaultScenes() }
    }

    // MARK: - 查询

    var selectedNode: ProxyNode? {
        if let selected = nodes.first(where: { $0.id == selectedNodeID }) { return selected }
        return nodes.first
    }

    var mainWarp: WarpProfile? {
        if let profile = warpProfiles.first(where: { $0.id == warpProfileID }) { return profile }
        return nil
    }

    var activeSubscription: EndpointSubscription? {
        guard let activeSubscriptionID else { return nil }
        return subscriptions.first { $0.id == activeSubscriptionID }
    }

    var activeScene: Scene? {
        guard let activeSceneID else { return nil }
        return scenes.first { $0.id == activeSceneID }
    }

    func node(id: UUID?) -> ProxyNode? {
        guard let id else { return nil }
        return nodes.first { $0.id == id }
    }

    func warp(id: UUID?) -> WarpProfile? {
        guard let id else { return nil }
        return warpProfiles.first { $0.id == id }
    }

    func subscription(id: UUID?) -> EndpointSubscription? {
        guard let id else { return nil }
        return subscriptions.first { $0.id == id }
    }

    /// 当前链路真正会用的 WARP 账号：链式入口优先，其次主账号。
    var activeWarpForEndpoints: WarpProfile? {
        if draft.chain.enabled {
            switch draft.chain.entryKind {
            case .warp:
                if let profile = warp(id: draft.chain.entryWarpProfileID) { return profile }
            case .node:
                break
            }
        }
        if let profile = mainWarp { return profile }
        return warpProfiles.first
    }

    /// 当前订阅里选中的端点；订阅等级必须与 WARP 账号等级一致（一对一绑定）。
    var activeEndpoint: WarpEndpoint? {
        guard let subscription = subscription(id: draft.subscriptionID) ?? activeSubscription else { return nil }
        guard let profile = activeWarpForEndpoints else { return nil }
        guard subscription.tier == profile.tier else { return nil }
        return subscription.activeEndpoint
    }

    func endpointBindingIssue() -> String? {
        guard let subscription = subscription(id: draft.subscriptionID) ?? activeSubscription else { return nil }
        guard let profile = activeWarpForEndpoints else {
            return "已选端点订阅「\(subscription.name)」，但还没有 \(subscription.tier.title) 账号"
        }
        if subscription.tier != profile.tier {
            return "订阅等级 \(subscription.tier.title) 与账号 \(profile.tier.title) 不一致，端点不会生效"
        }
        if subscription.activeRemovedUpstream {
            return "当前端点已不在最新订阅中，仍沿用运行快照"
        }
        return nil
    }

    var currentPlan: TunnelPlan {
        var plan = TunnelPlan()
        plan.nodes = nodes
        plan.selectionMode = draft.selectionMode
        plan.selectedNodeID = draft.selectedNodeID ?? selectedNodeID
        plan.chain = draft.chain
        plan.warpProfiles = warpProfiles
        plan.warpProfileID = draft.warpProfileID ?? warpProfileID
        plan.endpoint = activeEndpoint
        plan.rules = draft.rules
        plan.adBlock = draft.adBlock
        plan.customAdDomains = customAdDomains
        plan.bypassCN = draft.bypassCN
        plan.globalProxy = draft.globalProxy
        plan.directFinal = draft.preset == .adOnly
        plan.dns = draft.dns
        plan.auto = SingBoxAutoPolicy(intervalMinutes: autoIntervalMinutes,
                                      toleranceMilliseconds: autoToleranceMilliseconds)
        plan.logLevel = compactLog ? "warn" : "info"
        return plan
    }

    var configJSON: String { ConfigBuilder.build(currentPlan) }

    // MARK: - 场景

    func apply(preset: ScenePreset) {
        var scene = Scene.make(preset)
        // 保留已有的节点 / WARP / 订阅选择，避免切换场景后要重新选一遍
        scene.selectedNodeID = draft.selectedNodeID ?? selectedNodeID
        scene.warpProfileID = draft.warpProfileID ?? warpProfileID
        scene.subscriptionID = draft.subscriptionID ?? activeSubscriptionID
        scene.rules = draft.rules
        scene.dns = draft.dns
        scene.chain = draft.chain
        if preset == .chain {
            scene.chain.enabled = true
            scene.chain.entryKind = .warp
            scene.chain.entryWarpProfileID = scene.chain.entryWarpProfileID ?? scene.warpProfileID
            scene.chain.exitKind = .node
            scene.chain.exitNodeID = scene.chain.exitNodeID ?? scene.selectedNodeID
        } else {
            scene.chain.enabled = false
        }
        draft = scene
        activeSceneID = nil
        syncSceneEndpoint(scene)
        banner = "已切换到「\(preset.title)」"
    }

    func apply(scene: Scene) {
        draft = scene
        activeSceneID = scene.id
        syncSceneEndpoint(scene)
        banner = "已应用场景「\(scene.name)」"
    }

    /// 场景里绑定了订阅端点时，应用场景同时把该订阅的当前端点切回去。
    private func syncSceneEndpoint(_ scene: Scene) {
        guard let subscriptionID = scene.subscriptionID,
              let endpointID = scene.endpointID,
              let index = subscriptions.firstIndex(where: { $0.id == subscriptionID }) else { return }
        guard subscriptions[index].endpoints.contains(where: { $0.id == endpointID }) else { return }
        subscriptions[index].activeEndpointID = endpointID
        subscriptions[index].activeRemovedUpstream = false
        activeSubscriptionID = subscriptionID
    }

    func saveCurrentAsScene(named name: String) {
        var scene = draft
        scene.id = UUID()
        scene.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "场景 \(scenes.count + 1)" : name
        scene.preset = nil
        scene.createdAt = Date()
        scene.updatedAt = Date()
        if let subscription = subscription(id: scene.subscriptionID) ?? activeSubscription {
            scene.subscriptionID = subscription.id
            scene.endpointID = subscription.activeEndpointID
        }
        scenes.append(scene)
        activeSceneID = scene.id
        banner = "已保存场景「\(scene.name)」"
    }

    func updateSceneFromDraft(_ sceneID: UUID) {
        guard let index = scenes.firstIndex(where: { $0.id == sceneID }) else { return }
        var scene = draft
        scene.id = sceneID
        scene.name = scenes[index].name
        scene.preset = scenes[index].preset
        scene.createdAt = scenes[index].createdAt
        scene.updatedAt = Date()
        scenes[index] = scene
        banner = "已更新场景「\(scene.name)」"
    }

    func deleteScene(_ sceneID: UUID) {
        scenes.removeAll { $0.id == sceneID }
        if activeSceneID == sceneID { activeSceneID = nil }
    }

    // MARK: - 节点

    @discardableResult
    func importNodes(from text: String) -> Int {
        let parsed = LinkParser.parseMany(text)
        guard !parsed.isEmpty else {
            banner = "没有识别到可导入的节点链接"
            return 0
        }
        var existing = Set(nodes.map { $0.server + ":" + String($0.port) + ":" + $0.secret })
        var added = 0
        for node in parsed {
            let key = node.server + ":" + String(node.port) + ":" + node.secret
            if existing.contains(key) { continue }
            existing.insert(key)
            nodes.append(node)
            added += 1
        }
        if selectedNodeID == nil { selectedNodeID = nodes.first?.id }
        if draft.selectedNodeID == nil { draft.selectedNodeID = selectedNodeID }
        banner = added > 0 ? "已导入 \(added) 个节点" : "节点都已存在，没有新增"
        return added
    }

    func addNode(_ node: ProxyNode) {
        nodes.append(node)
        if selectedNodeID == nil { selectedNodeID = node.id }
        if draft.selectedNodeID == nil { draft.selectedNodeID = node.id }
    }

    func updateNode(_ node: ProxyNode) {
        if let index = nodes.firstIndex(where: { $0.id == node.id }) { nodes[index] = node }
    }

    func deleteNodes(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        nodes.removeAll { ids.contains($0.id) }
        for index in nodes.indices {
            if let detour = nodes[index].detourID, ids.contains(detour) { nodes[index].detourID = nil }
        }
        if let selected = selectedNodeID, ids.contains(selected) { selectedNodeID = nodes.first?.id }
        if let draftSelected = draft.selectedNodeID, ids.contains(draftSelected) { draft.selectedNodeID = nodes.first?.id }
        if let exit = draft.chain.exitNodeID, ids.contains(exit) { draft.chain.exitNodeID = nil }
        if let entry = draft.chain.entryNodeID, ids.contains(entry) { draft.chain.entryNodeID = nil }
        for id in ids { nodeLatency[id] = nil }
    }

    func selectNode(_ id: UUID) {
        selectedNodeID = id
        draft.selectedNodeID = id
    }

    func testNodes() async {
        guard !isTestingNodes, !nodes.isEmpty else { return }
        isTestingNodes = true
        defer { isTestingNodes = false }
        let results = await NodeProber.measureTCP(nodes: nodes)
        nodeLatency.merge(results) { _, new in new }
    }

    /// 测速并切到延迟最低的节点（Hysteria2 / WireGuard 这类 UDP 节点测不到就跳过）。
    @discardableResult
    func testNodesAndSelectFastest() async -> ProxyNode? {
        await testNodes()
        var best: (node: ProxyNode, milliseconds: Int)?
        for node in nodes {
            guard let milliseconds = nodeLatency[node.id]?.milliseconds else { continue }
            if best == nil || milliseconds < best!.milliseconds {
                best = (node, milliseconds)
            }
        }
        guard let best else {
            banner = "测速没有拿到可用延迟（UDP 协议节点需要连接后才能测）"
            return nil
        }
        selectNode(best.node.id)
        banner = "已选最快节点「\(best.node.name)」（\(best.milliseconds) ms）"
        return best.node
    }

    // MARK: - WARP

    func addWarpProfile(_ profile: WarpProfile, select: Bool = true) {
        warpProfiles.append(profile)
        if select || warpProfileID == nil {
            warpProfileID = profile.id
            draft.warpProfileID = profile.id
        }
        if draft.chain.entryWarpProfileID == nil { draft.chain.entryWarpProfileID = profile.id }
        if draft.chain.exitWarpProfileID == nil { draft.chain.exitWarpProfileID = profile.id }
    }

    func updateWarpProfile(_ profile: WarpProfile) {
        if let index = warpProfiles.firstIndex(where: { $0.id == profile.id }) { warpProfiles[index] = profile }
    }

    func deleteWarpProfile(_ id: UUID) {
        warpProfiles.removeAll { $0.id == id }
        if warpProfileID == id { warpProfileID = warpProfiles.first?.id }
        if draft.warpProfileID == id { draft.warpProfileID = warpProfiles.first?.id }
        if draft.chain.entryWarpProfileID == id { draft.chain.entryWarpProfileID = nil }
        if draft.chain.exitWarpProfileID == id { draft.chain.exitWarpProfileID = nil }
    }

    // MARK: - 端点订阅

    @discardableResult
    func addSubscription(url: String, name: String, tier: WarpTier, refresh: SubscriptionRefresh) -> EndpointSubscription? {
        do {
            let validURL = try EndpointSubscriptionParser.validate(urlString: url)
            guard subscriptions.count < EndpointSubscriptionParser.maxSubscriptions else {
                banner = EndpointSubscriptionError.tooManySubscriptions.errorDescription
                return nil
            }
            let subscription = EndpointSubscription(name: name.isEmpty ? "端点订阅" : name,
                                                    url: validURL, tier: tier, refresh: refresh)
            subscriptions.append(subscription)
            if activeSubscriptionID == nil { activeSubscriptionID = subscription.id }
            if draft.subscriptionID == nil { draft.subscriptionID = subscription.id }
            return subscription
        } catch {
            banner = error.localizedDescription
            return nil
        }
    }

    func updateSubscription(_ subscription: EndpointSubscription) {
        if let index = subscriptions.firstIndex(where: { $0.id == subscription.id }) {
            subscriptions[index] = subscription
        }
    }

    func deleteSubscription(_ id: UUID) {
        subscriptions.removeAll { $0.id == id }
        if activeSubscriptionID == id { activeSubscriptionID = subscriptions.first?.id }
        if draft.subscriptionID == id { draft.subscriptionID = nil }
    }

    func refreshSubscription(_ id: UUID) async {
        guard let index = subscriptions.firstIndex(where: { $0.id == id }) else { return }
        var subscription = subscriptions[index]
        do {
            let endpoints = try await EndpointSubscriptionParser.fetch(subscription.url)
            subscription = EndpointSubscriptionParser.apply(endpoints, to: subscription)
            subscriptions[index] = subscription
            if activeSubscriptionID == id, subscription.activeEndpointID == nil {
                subscriptions[index].activeEndpointID = subscription.endpoints.first?.id
            }
            banner = "「\(subscription.name)」已更新 \(endpoints.count) 个端点"
            AppLog.write("订阅刷新成功：\(subscription.name) \(endpoints.count) 个端点", tag: "sub")
        } catch {
            subscription.lastError = error.localizedDescription
            subscriptions[index] = subscription
            banner = error.localizedDescription
            AppLog.write("订阅刷新失败：\(subscription.name) \(error.localizedDescription)", tag: "sub")
        }
    }

    func refreshAllDueSubscriptions() async {
        for subscription in subscriptions where subscription.isDue {
            await refreshSubscription(subscription.id)
        }
    }

    func selectEndpoint(_ endpointID: String, in subscriptionID: UUID) {
        guard let index = subscriptions.firstIndex(where: { $0.id == subscriptionID }) else { return }
        subscriptions[index].activeEndpointID = endpointID
        subscriptions[index].activeRemovedUpstream = false
        activeSubscriptionID = subscriptionID
        draft.subscriptionID = subscriptionID
    }

    func togglePin(_ endpointID: String, in subscriptionID: UUID) {
        guard let index = subscriptions.firstIndex(where: { $0.id == subscriptionID }) else { return }
        if let pinnedIndex = subscriptions[index].pinned.firstIndex(of: endpointID) {
            subscriptions[index].pinned.remove(at: pinnedIndex)
        } else {
            subscriptions[index].pinned.append(endpointID)
        }
    }

    /// 端点测速：真握手优先，结果同时写入 60 秒外的趋势记录。
    func probeEndpoints(_ subscriptionID: UUID) async {
        guard !isProbingEndpoints else { return }
        guard let subscription = subscription(id: subscriptionID) else { return }
        guard let profile = warpProfiles.first(where: { $0.tier == subscription.tier }) else {
            probeError = "需要先添加一个 \(subscription.tier.title) 账号，才能做真实握手测速"
            return
        }
        isProbingEndpoints = true
        probeError = nil
        defer { isProbingEndpoints = false }
        let results = await EndpointProber.probeAll(subscription.endpoints, profile: profile)
        probeResults.merge(results) { _, new in new }
        var trends = endpointTrends
        for (id, result) in results {
            if let ms = result.milliseconds {
                var series = trends[id] ?? []
                series.append(ms)
                if series.count > 24 { series.removeFirst(series.count - 24) }
                trends[id] = series
            }
        }
        endpointTrends = trends
        let reachable = results.values.filter(\.isReachable).count
        banner = "测速完成：\(reachable)/\(results.count) 个端点有回包"
        AppLog.write("端点测速 \(subscription.name)：\(reachable)/\(results.count) 有回包", tag: "probe")
    }

    /// 自动优选：挑延迟最低的端点并切过去。
    @discardableResult
    func selectFastestEndpoint(in subscriptionID: UUID) -> WarpEndpoint? {
        guard let index = subscriptions.firstIndex(where: { $0.id == subscriptionID }) else { return nil }
        let subscription = subscriptions[index]
        var best: (WarpEndpoint, Int)?
        // 优先挑 WireGuard 端口；MASQUE 端口只能测延迟，选中后 WARP 不会通。
        let candidates = subscription.endpoints.filter(\.isWireGuardCapable)
        for endpoint in candidates.isEmpty ? subscription.endpoints : candidates {
            guard let result = probeResults[endpoint.id], let ms = result.milliseconds else { continue }
            if best == nil || ms < best!.1 { best = (endpoint, ms) }
        }
        guard let best else { return nil }
        subscriptions[index].activeEndpointID = best.0.id
        subscriptions[index].activeRemovedUpstream = false
        activeSubscriptionID = subscriptionID
        draft.subscriptionID = subscriptionID
        banner = "已切到最快的端点 \(best.0.display)（\(best.1) ms）"
        return best.0
    }

    // MARK: - 广告清单

    func applyCustomAdText() {
        customAdDomains = AdBlockList.parseCustom(customAdText)
        banner = customAdDomains.isEmpty ? "自定义清单为空" : "已载入 \(customAdDomains.count) 条自定义拦截域名"
    }
}
