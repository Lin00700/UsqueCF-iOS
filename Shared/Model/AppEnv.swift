import Foundation

/// 全局常量：Bundle ID 与 App Group 是重签后仍然可用的唯一共享通道。
enum AppEnv {
    static let appGroup = "group.com.lin.usquecf"
    static let appBundleID = "com.lin.usquecf"
    static let tunnelBundleID = "com.lin.usquecf.tunnel"
    static let controlBundleID = "com.lin.usquecf.control"
    static let displayName = "UsqueCF"
    static let logFileName = "usquecf.log"
    static let stateFileName = "usquecf-state.json"

    /// App Group 容器；模拟器或未配置权限时退回沙盒。
    static var containerURL: URL? {
        #if os(iOS)
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        #else
        return nil
        #endif
    }

    static var supportDirectory: URL {
        let fm = FileManager.default
        if let container = containerURL { return container }
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// 共享 UserDefaults：App 与扩展都能读。
    static var sharedDefaults: UserDefaults {
        #if os(iOS)
        if let defaults = UserDefaults(suiteName: appGroup) { return defaults }
        #endif
        return .standard
    }

    static var logFileURL: URL { supportDirectory.appendingPathComponent(logFileName) }
}
