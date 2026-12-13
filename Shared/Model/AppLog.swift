import Foundation

/// 主 App 自己的日志文件（只在本进程沙盒里，不再依赖 App Group）。
/// 隧道扩展的 `[ext]` 日志不落盘，而是留在扩展内存里，由诊断页通过 XPC 拉取；
/// 本文件超过上限时保留后半段，避免无限增长。
enum AppLog {
    private static let lock = NSLock()
    private static let maxBytes = 256 * 1024
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func write(_ message: String, tag: String = "app") {
        let line = "[" + formatter.string(from: Date()) + "][" + tag + "] " + message + "\n"
        lock.lock()
        defer { lock.unlock() }
        let url = AppEnv.logFileURL
        var data = (try? Data(contentsOf: url)) ?? Data()
        if let appended = line.data(using: .utf8) {
            data.append(appended)
        }
        if data.count > maxBytes {
            // 截半：保留后半段（原子写，避免扩展/前台同时读时读到半截文件）
            data = Data(data.suffix(maxBytes / 2))
        }
        try? data.write(to: url, options: .atomic)
        NSLog("UsqueCF %@: %@", tag, message)
    }

    static func read(limit: Int = 120_000) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: AppEnv.logFileURL), !data.isEmpty else {
            return "（主 App 日志为空：还没有记录，或刚刚被清空）"
        }
        let text = String(decoding: data, as: UTF8.self)
        if text.count > limit { return String(text.suffix(limit)) }
        return text
    }

    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? Data().write(to: AppEnv.logFileURL, options: .atomic)
    }

    static func sizeBytes() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return (try? Data(contentsOf: AppEnv.logFileURL).count) ?? 0
    }
}
