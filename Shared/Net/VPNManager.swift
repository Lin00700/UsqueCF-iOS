import Foundation
#if canImport(Combine)
import Combine
#endif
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
        let issues = ConfigBuilder.problems(plan)
        if let first = issues.first {
            error = first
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
        await requestExtension("ping", emptyReply: "扩展无回执")
    }

    /// 通过 XPC 拉取隧道扩展的内存日志（没有 App Group 的唯一通道）。
    /// 扩展没被系统拉起时，这里会给出明确提示，而不是一条空日志。
    func extensionLog() async -> String {
        let status = manager?.connection.status ?? .invalid
        if status == .invalid {
            return "扩展未运行：还没有创建 VPN 配置，先在首页连接一次。"
        }
        if status == .disconnected {
            return "扩展未运行（隧道已断开）：扩展进程已被系统回收，连接后再拉取即可看到 [ext] 日志。"
        }
        return await requestExtension("log", emptyReply: "扩展无回执：扩展可能在启动中被系统杀掉，或没有回复消息通道。")
    }

    private func requestExtension(_ command: String, emptyReply: String, timeout: TimeInterval = 8) async -> String {
        guard let session = manager?.connection as? NETunnelProviderSession else {
            return "扩展会话未就绪（当前状态：\(statusText)）"
        }
        return await withCheckedContinuation { continuation in
            // XPC 可能永远不回（扩展被杀或抛在启动阶段），加一个超时，避免诊断页一直转圈。
            let once = ResumeOnce()
            let finish: (String) -> Void = { text in
                if once.claim() { continuation.resume(returning: text) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                finish("扩展 \(Int(timeout)) 秒内无回执：扩展可能未被系统拉起，或已卡在启动阶段。")
            }
            do {
                try session.sendProviderMessage(Data(command.utf8)) { data in
                    guard let data, !data.isEmpty,
                          let text = String(data: data, encoding: .utf8) else {
                        finish(emptyReply)
                        return
                    }
                    finish(text)
                }
            } catch {
                finish("发送失败：" + error.localizedDescription)
            }
        }
    }
}

/// 只允许第一个结果生效：XPC 回执与超时谁先到用谁。
private final class ResumeOnce {
    private let lock = NSLock()
    private var used = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if used { return false }
        used = true
        return true
    }
}
