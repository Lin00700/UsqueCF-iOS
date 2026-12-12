import Foundation

/// 共享日志文件：扩展写、App 读；超过上限自动截半，避免扩内存与占用无限增长。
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
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? Data().write(to: url)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        if let size = try? handle.seekToEnd(), size > UInt64(maxBytes) {
            // 截半：保留后半段，避免日志无限增长
            if let data = try? Data(contentsOf: url), data.count > maxBytes / 2 {
                let kept = data.suffix(maxBytes / 2)
                try? kept.write(to: url)
                _ = try? handle.seekToEnd()
            }
        }
        if let data = line.data(using: .utf8) {
            try? handle.write(contentsOf: data)
        }
        NSLog("UsqueCF %@: %@", tag, message)
    }

    static func read(limit: Int = 120_000) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: AppEnv.logFileURL), !data.isEmpty else {
            return "（日志为空：扩展可能尚未启动，或系统刚回收了扩展进程）"
        }
        let text = String(decoding: data, as: UTF8.self)
        if text.count > limit { return String(text.suffix(limit)) }
        return text
    }

    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? Data().write(to: AppEnv.logFileURL)
    }

    static func sizeBytes() -> Int {
        (try? Data(contentsOf: AppEnv.logFileURL).count) ?? 0
    }
}
