import Foundation
import NetworkExtension

/// VPN 生命周期管理。隧道扩展只在 PlugIns 里按 `NSExtensionPointIdentifier`
/// 精准匹配，绝不按列表顺序取第一个 `.appex`（否则会误选控件扩展，连上就断）。
@MainActor
final class VPNManager: ObservableObject {
    static let shared = VPNManager()

    @Published var status: NEVPNStatus = .invalid
    @Published var error: String?
    @Published var lastConnectedAt: Date?
    @Published var lastConfigJSON: String?

    private var manager: NETunnelProviderManager?
    private var observer: NSObjectProtocol?

    var isActive: Bool {
        status == .connected || status == .connecting || status == .reasserting || status == .disconnecting
    }

    var isConnected: Bool { status == .connected }

    var statusText: String {
        switch status {
        case .connected: return "已连接"
        case .connecting: return "连接中…"
        case .reasserting: return "重新连接中…"
        case .disconnecting: return "断开中…"
        case .disconnected: return "未连接"
        case .invalid: return "未启用"
        @unknown default: return "未知"
        }
    }

    var statusDetail: String {
        switch status {
        case .connected: return "流量已按当前场景分流"
        case .connecting: return "正在建立隧道，请稍候"
        case .reasserting: return "网络变化，正在恢复隧道"
        case .disconnecting: return "正在断开隧道"
        case .disconnected: return "隧道未运行"
        case .invalid: return "尚未创建 VPN 配置"
        @unknown default: return ""
        }
    }

    /// 找到真正的包隧道扩展。重签会改 Bundle ID 前缀，所以按扩展点识别，不写死 id。
    var extensionBundleID: String? {
        guard let directory = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return nil }
        let appexes = items.filter { $0.pathExtension == "appex" }
        for url in appexes {
            guard let bundle = Bundle(url: url),
                  let identifier = bundle.bundleIdentifier,
                  let extensionInfo = bundle.infoDictionary?["NSExtension"] as? [String: Any],
                  let point = extensionInfo["NSExtensionPointIdentifier"] as? String,
                  point == "com.apple.networkextension.packet-tunnel" else { continue }
            return identifier
        }
        for url in appexes where url.deletingPathExtension().lastPathComponent == "UsqueCFTunnel" {
            if let identifier = Bundle(url: url)?.bundleIdentifier { return identifier }
        }
        for url in appexes {
            if let identifier = Bundle(url: url)?.bundleIdentifier, identifier.hasSuffix(".tunnel") { return identifier }
        }
        return nil
    }

    private func providerID(of manager: NETunnelProviderManager) -> String? {
        (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
    }

    func load() async {
        do {
            let all = try await NETunnelProviderManager.loadAllFromPreferences()
            guard !all.isEmpty else { return }
            let extensionID = extensionBundleID
            let chosen = all.first { providerID(of: $0) == extensionID } ?? all.first!
            if let extensionID, providerID(of: chosen) != extensionID,
               let proto = chosen.protocolConfiguration as? NETunnelProviderProtocol {
                proto.providerBundleIdentifier = extensionID
                chosen.protocolConfiguration = proto
                try? await chosen.saveToPreferences()
                try? await chosen.loadFromPreferences()
            }
            attach(chosen)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func attach(_ manager: NETunnelProviderManager) {
        self.manager = manager
        status = manager.connection.status
        syncMonitor()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange,
                                                          object: manager.connection,
                                                          queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let manager = self.manager else { return }
                let previous = self.status
                self.status = manager.connection.status
                self.syncMonitor()
                if (previous == .connecting || previous == .connected || previous == .reasserting),
                   self.status == .disconnected, self.error == nil {
                    self.error = "隧道掉线了。可在「诊断」里看扩展日志；常见原因是节点加密方式不被 sing-box 支持，或配置被系统拒绝。"
                    AppLog.write("状态从 \(previous.rawValue) 变为断开", tag: "vpn")
                }
                if self.status == .connected {
                    self.error = nil
                    self.lastConnectedAt = Date()
                }
            }
        }
    }

    private func syncMonitor() {
        if status == .connected {
            VPNTraffic.shared.startMonitoring()
            ConnectionMonitor.shared.start()
        } else {
            VPNTraffic.shared.stopMonitoring()
            ConnectionMonitor.shared.stop()
        }
    }

    /// 用当前状态生成配置并连接。
    func connect(state: AppState) async {
        error = nil
        let plan = state.currentPlan
        let json = ConfigBuilder.build(plan)
        lastConfigJSON = json
        if plan.selectedNode == nil && plan.warpProfileID == nil && !plan.chain.enabled {
            // 没有代理也可以连（「仅广告拦截」场景），但至少要有拦截用途
            if !plan.adBlock && plan.rules.filter(\.enabled).isEmpty {
                error = "还没有可用节点或 WARP 账号，也没有拦截规则，没什么可连的"
                return
            }
        }
        if plan.chain.enabled,
           !plan.chain.isRunnable(resolveNode: { plan.node(id: $0) }, resolveWarp: { plan.warp(id: $0) }) {
            error = "链式代理还没配置完整：入口和落地都要选齐"
            return
        }
        guard let extensionID = extensionBundleID else {
            error = "这个安装包不含 VPN 扩展，请安装含 UsqueCFTunnel.appex 的版本"
            return
        }

        do {
            let manager = self.manager ?? NETunnelProviderManager()
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = extensionID
            proto.serverAddress = "127.0.0.1"
            proto.providerConfiguration = ["config": json,
                                           "name": AppEnv.displayName,
                                           "createdAt": ISO8601DateFormatter().string(from: Date())]
            manager.protocolConfiguration = proto
            manager.localizedDescription = AppEnv.displayName
            manager.isEnabled = true
            manager.isOnDemandEnabled = state.onDemand
            if state.onDemand {
                let rule = NEOnDemandRuleConnect()
                rule.interfaceTypeMatch = .any
                manager.onDemandRules = [rule]
            } else {
                manager.onDemandRules = []
            }
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            attach(manager)
            try manager.connection.startVPNTunnel()
            AppLog.write("请求连接：\(ConfigBuilder.summary(plan).joined(separator: " | "))", tag: "vpn")
        } catch {
            self.error = error.localizedDescription
            AppLog.write("连接失败：\(error.localizedDescription)", tag: "vpn")
        }
    }

    func disconnect() async {
        if let manager {
            manager.isOnDemandEnabled = false
            manager.onDemandRules = []
            try? await manager.saveToPreferences()
        }
        manager?.connection.stopVPNTunnel()
        VPNTraffic.shared.stopMonitoring()
        ConnectionMonitor.shared.stop()
    }

    func toggle(state: AppState) async {
        if isActive {
            await disconnect()
        } else {
            await connect(state: state)
        }
    }

    /// 配置变更后：已连接则重启隧道让新配置生效。
    func restartIfActive(state: AppState) async {
        guard isActive else { return }
        await disconnect()
        try? await Task.sleep(nanoseconds: 900_000_000)
        await connect(state: state)
    }

    /// 让扩展确认自己活着（消息通道可用）。
    func ping() async -> String {
        guard let session = manager?.connection as? NETunnelProviderSession else {
            return "扩展会话未就绪"
        }
        return await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(Data("ping".utf8)) { data in
                    let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? "扩展无回执"
                    continuation.resume(returning: text)
                }
            } catch {
                continuation.resume(returning: "发送失败：" + error.localizedDescription)
            }
        }
    }
}
