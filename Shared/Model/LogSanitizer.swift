import Foundation

/// 诊断日志脱敏：订阅地址、私钥、UUID、密码、IP 与查询参数都不该出现在导出文件里。
enum LogSanitizer {
    private static let patterns: [(String, String)] = [
        // 订阅 URL 的路径与查询串
        (#"https?://([^/\s"']+)/[^\s"']*"#, "https://$1/•••"),
        // UUID
        (#"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#, "••••••••-••••-••••-••••-••••••••••••"),
        // base64 长串（私钥 / 令牌 / 公钥）
        (#"[A-Za-z0-9+/=_\-]{43,}"#, "••••"),
        // IPv4：保留首段，其余打点
        (#"\b(\d{1,3})\.\d{1,3}\.\d{1,3}\.\d{1,3}\b"#, "$1.•.•.•"),
        // IPv6：保留前两段
        (#"\b([0-9a-fA-F]{1,4}:[0-9a-fA-F]{1,4}):[0-9a-fA-F:]{4,}"#, "$1:••••"),
        // 邮箱
        (#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, "•••@•••")
    ]

    private static let sensitiveKeys = ["password", "private_key", "privatekey", "uuid", "token",
                                        "secret", "authorization", "cookie", "psk", "public_key",
                                        "peer_public_key", "short_id"]

    static func sanitize(_ text: String) -> String {
        var output = text
        for (pattern, replacement) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(output.startIndex..<output.endIndex, in: output)
                output = regex.stringByReplacingMatches(in: output, options: [], range: range,
                                                        withTemplate: replacement)
            }
        }
        // 逐行处理 key=value / "key":"value"
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var result = String(line)
            for key in sensitiveKeys {
                for separator in ["\": \"", "\":\"", "=", ": "] {
                    let marker = key + separator
                    guard result.lowercased().contains(marker) else { continue }
                    let pattern = "(?i)(" + NSRegularExpression.escapedPattern(for: key) + "\\s*[\"=:]\\s*\"?)([^\"\\s,}]+)"
                    if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                        let range = NSRange(result.startIndex..<result.endIndex, in: result)
                        result = regex.stringByReplacingMatches(in: result, options: [], range: range,
                                                                withTemplate: "$1••••")
                    }
                }
            }
            return result
        }
        output = lines.joined(separator: "\n")
        if output.count > 200_000 {
            output = String(output.prefix(200_000)) + "\n…（日志过长已截断）"
        }
        return output
    }

    /// 生成导出文件名：日期时间 + 脱敏标识
    static func exportFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "UsqueCF-diag-" + formatter.string(from: date) + ".txt"
    }
}
