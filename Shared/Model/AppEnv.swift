import Foundation

/// 全局常量。全能签自签重签用的证书一般拿不到自定义 App Group，
/// 所以本工程不再依赖 App Group：主 App 与隧道扩展各用自己沙盒里的目录，
/// 跨进程数据只走 `NETunnelProviderSession` 的 XPC 消息（见 VPNManager / PacketTunnelProvider）。
enum AppEnv {
    static let appBundleID = "com.lin.usquecf"
    static let tunnelBundleID = "com.lin.usquecf.tunnel"
    static let controlBundleID = "com.lin.usquecf.control"
    static let displayName = "UsqueCF"
    static let logFileName = "usquecf.log"
    static let stateFileName = "usquecf-state.json"

    /// 本进程沙盒内的 Application Support 目录（无 App Group 也始终可用）。
    static var supportDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// 本地偏好。没有 App Group 权限时 `UserDefaults(suiteName:)` 的写入会被系统丢弃，
    /// 因此这里固定用 `.standard`，设置项在本进程内可靠生效。
    static var sharedDefaults: UserDefaults { .standard }

    static var logFileURL: URL { supportDirectory.appendingPathComponent(logFileName) }
}

/// 字节 / 速率格式化：纯函数，放这里让 UI、流量与连接列表共用。
enum ByteFormat {
    static func bytes(_ n: Int64) -> String {
        let value = Double(abs(n))
        if value < 1024 { return String(n) + " B" }
        if value < 1024 * 1024 { return String(format: "%.1f KB", value / 1024) }
        if value < 1024 * 1024 * 1024 { return String(format: "%.2f MB", value / (1024 * 1024)) }
        return String(format: "%.2f GB", value / (1024 * 1024 * 1024))
    }

    static func rate(_ n: Int64) -> String { bytes(n) + "/s" }
}
