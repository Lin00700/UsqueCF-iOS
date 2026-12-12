import Foundation

/// 一次连通性采样：成功记录 TCP 建连毫秒，失败记为丢包。
struct DiagSample: Codable, Hashable, Identifiable {
    var t: Date
    var latencyMs: Int?
    var success: Bool

    var id: TimeInterval { t.timeIntervalSince1970 }

    static func success(_ ms: Int, at date: Date = Date()) -> DiagSample {
        DiagSample(t: date, latencyMs: max(0, ms), success: true)
    }

    static func failure(at date: Date = Date()) -> DiagSample {
        DiagSample(t: date, latencyMs: nil, success: false)
    }
}

struct DiagSummary: Equatable {
    var count: Int = 0
    var successCount: Int = 0
    var lossPercent: Double = 0
    var minMs: Int = 0
    var avgMs: Int = 0
    var maxMs: Int = 0
    var p95Ms: Int = 0
    var jitterMs: Int = 0

    var isHealthy: Bool { count > 0 && lossPercent < 1 && avgMs > 0 && avgMs < 400 }

    var headline: String {
        guard count > 0 else { return "尚未采样" }
        if successCount == 0 { return "全部超时" }
        return "\(avgMs) ms · 丢包 \(String(format: "%.0f", lossPercent))%"
    }

    var detail: String {
        guard successCount > 0 else { return "共 \(count) 次采样，全部失败" }
        return "最低 \(minMs) ms · 平均 \(avgMs) ms · 最高 \(maxMs) ms · P95 \(p95Ms) ms · 抖动 \(jitterMs) ms · 丢包 \(String(format: "%.1f", lossPercent))%"
    }
}

enum DiagMath {
    static func summary(_ samples: [DiagSample]) -> DiagSummary {
        var result = DiagSummary()
        result.count = samples.count
        let values = samples.compactMap(\.latencyMs).sorted()
        result.successCount = values.count
        if samples.isEmpty { return result }
        result.lossPercent = Double(samples.count - values.count) / Double(samples.count) * 100
        guard !values.isEmpty else { return result }
        result.minMs = values.first ?? 0
        result.maxMs = values.last ?? 0
        result.avgMs = Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
        let index = min(values.count - 1, Int((Double(values.count) * 0.95).rounded(.down)))
        result.p95Ms = values[max(0, index)]
        if values.count > 1 {
            var total = 0
            for i in 1..<values.count { total += abs(values[i] - values[i - 1]) }
            result.jitterMs = Int((Double(total) / Double(values.count - 1)).rounded())
        }
        return result
    }

    /// 折线图点：x 为 0…1 的时间比例，y 为 0…1 的高度（延迟越高越靠上）。
    /// 失败的采样 y 用 -1 表示断开，界面画成虚线段。
    static func chartPoints(_ samples: [DiagSample], maxMilliseconds: Int = 600) -> [(x: Double, y: Double)] {
        guard samples.count > 1 else { return [] }
        let start = samples[0].t
        let end = samples[samples.count - 1].t
        let span = max(end.timeIntervalSince(start), 0.001)
        let cap = Double(max(1, maxMilliseconds))
        return samples.map { sample in
            let x = sample.t.timeIntervalSince(start) / span
            guard let ms = sample.latencyMs else { return (x, -1) }
            let y = min(1.0, max(0.0, 1.0 - Double(ms) / cap))
            return (x, y)
        }
    }

    /// 把任意延迟序列压缩成 0…1 的趋势点（端点延迟趋势用）。
    static func trend(_ values: [Int], maxMilliseconds: Int = 600) -> [Double] {
        guard !values.isEmpty else { return [] }
        let cap = Double(max(1, maxMilliseconds))
        return values.map { min(1.0, max(0.02, 1.0 - Double($0) / cap)) }
    }

    static func movingAverage(_ values: [Int], window: Int = 3) -> [Int] {
        guard window > 1, values.count > window else { return values }
        var out: [Int] = []
        for index in values.indices {
            let lower = max(0, index - window + 1)
            let slice = values[lower...index]
            out.append(Int((Double(slice.reduce(0, +)) / Double(slice.count)).rounded()))
        }
        return out
    }
}

/// 60 秒诊断的目标与档位。
struct DiagTarget: Identifiable, Hashable {
    let name: String
    let host: String
    let port: Int

    var id: String { host + ":" + String(port) }
    var display: String { host + ":" + String(port) }

    static let presets: [DiagTarget] = [
        DiagTarget(name: "Cloudflare", host: "1.1.1.1", port: 443),
        DiagTarget(name: "Cloudflare 门户", host: "cp.cloudflare.com", port: 443),
        DiagTarget(name: "Google", host: "www.gstatic.com", port: 443),
        DiagTarget(name: "微软", host: "www.microsoft.com", port: 443),
        DiagTarget(name: "阿里", host: "223.5.5.5", port: 443)
    ]
}

/// 诊断档位：普通档 60 秒 / 2 秒一次；深度探测需要二次确认。
enum DiagMode: String, CaseIterable, Identifiable {
    case standard
    case deep

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "普通诊断"
        case .deep: return "深度探测"
        }
    }

    var detail: String {
        switch self {
        case .standard: return "60 秒，每 2 秒一次 TCP 建连，约 30 个采样"
        case .deep: return "120 秒，每 0.5 秒一次并并发 4 路，流量与耗电更高"
        }
    }

    var duration: TimeInterval {
        switch self {
        case .standard: return 60
        case .deep: return 120
        }
    }

    var interval: TimeInterval {
        switch self {
        case .standard: return 2
        case .deep: return 0.5
        }
    }

    var concurrency: Int {
        switch self {
        case .standard: return 1
        case .deep: return 4
        }
    }

    var totalSamples: Int { Int(duration / interval) * concurrency }
}

/// 端点握手测速结果。
struct EndpointProbeResult: Codable, Hashable {
    var endpointID: String
    var host: String
    var port: Int
    var milliseconds: Int?
    var mode: ProbeMode
    var checkedAt: Date
    var error: String?

    enum ProbeMode: String, Codable {
        case wireGuardHandshake
        case tcp

        var title: String {
            switch self {
            case .wireGuardHandshake: return "WireGuard 握手"
            case .tcp: return "TCP 建连"
            }
        }
    }

    var isReachable: Bool { milliseconds != nil }

    var label: String {
        if let milliseconds { return String(milliseconds) + " ms" }
        if let error { return error }
        return "超时"
    }
}
