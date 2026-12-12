import AppIntents
import NetworkExtension
import SwiftUI
import WidgetKit

/// 控制中心 / 锁屏的「云渡」开关：读取系统里已保存的 VPN 配置。
/// 这里只负责开关，具体配置由主 App 每次连接时写入。
@main
struct UsqueCFControlBundle: WidgetBundle {
    var body: some Widget {
        VPNCloudControl()
    }
}

struct VPNCloudControl: ControlWidget {
    static let kind = "com.lin.usquecf.cloud"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: VPNCloudValueProvider()) { isOn in
            ControlWidgetToggle(isOn: isOn, action: ToggleVPNIntent()) {
                Label("云渡", systemImage: "cloud")
                    .tint(Color(red: 0.76, green: 0.22, blue: 0.17))
            } valueLabel: { on in
                Label(on ? "已开" : "已关", systemImage: on ? "cloud.fill" : "cloud")
                    .tint(Color(red: 0.76, green: 0.22, blue: 0.17))
            }
        }
        .displayName("云渡")
        .description("开关 UsqueCF 隧道")
    }
}

struct VPNCloudValueProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        let all = try await NETunnelProviderManager.loadAllFromPreferences()
        guard let manager = all.first else { return false }
        switch manager.connection.status {
        case .connected, .connecting, .reasserting: return true
        default: return false
        }
    }
}

struct ToggleVPNIntent: SetValueIntent {
    static var title: LocalizedStringResource = "开关云渡"

    @Parameter(title: "开启")
    var value: Bool

    func perform() async throws -> some IntentResult {
        let all = try await NETunnelProviderManager.loadAllFromPreferences()
        guard let manager = all.first else { throw VPNControlError.notConfigured }
        if value {
            if !manager.isEnabled {
                manager.isEnabled = true
                try await manager.saveToPreferences()
                try await manager.loadFromPreferences()
            }
            switch manager.connection.status {
            case .connected, .connecting, .reasserting:
                break
            default:
                try manager.connection.startVPNTunnel()
            }
        } else {
            if manager.isOnDemandEnabled {
                manager.isOnDemandEnabled = false
                manager.onDemandRules = []
                try? await manager.saveToPreferences()
            }
            manager.connection.stopVPNTunnel()
        }
        return .result()
    }
}

enum VPNControlError: Error, LocalizedError {
    case notConfigured

    var errorDescription: String? {
        "请先在云渡 App 里连接一次隧道"
    }
}
