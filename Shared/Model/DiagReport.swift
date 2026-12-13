import Foundation

/// 诊断报告拼装：主 App 日志 + 隧道扩展内存日志（XPC 回传）。
/// 没有 App Group 之后，扩展日志只能经消息通道取回，取不到时要如实写进报告，
/// 纯函数放这里便于单测（Linux 上也能跑）。
enum DiagReport {
    static let appHeader = "== 主 App 日志 =="
    static let extHeader = "== 扩展日志（XPC 回传）=="
    static let extEmpty = "（扩展回执为空：扩展刚启动，或日志刚被清空）"
    static let extMissing = "扩展未运行或无回执：这次没有取到扩展内存日志（扩展可能没有被 iOS 拉起）。"

    static func merge(appLog: String, extensionLog: String?) -> String {
        var parts: [String] = [appHeader]
        let app = appLog.trimmingCharacters(in: .whitespacesAndNewlines)
        parts.append(app.isEmpty ? "（空）" : app)
        parts.append("")
        parts.append(extHeader)
        if let extensionLog {
            let ext = extensionLog.trimmingCharacters(in: .whitespacesAndNewlines)
            parts.append(ext.isEmpty ? extEmpty : ext)
        } else {
            parts.append(extMissing)
        }
        return parts.joined(separator: "\n")
    }
}
