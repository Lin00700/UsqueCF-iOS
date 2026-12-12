import Foundation
import Combine
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// VPN 流量：实时上下行、本次会话、累计总量。
@MainActor
final class VPNTraffic: ObservableObject {
    static let shared = VPNTraffic()

    @Published private(set) var uploadRate: Int64 = 0
    @Published private(set) var downloadRate: Int64 = 0
    @Published private(set) var sessionUp: Int64 = 0
    @Published private(set) var sessionDown: Int64 = 0
    @Published private(set) var totalUp: Int64 = 0
    @Published private(set) var totalDown: Int64 = 0

    private let defaults = AppEnv.sharedDefaults
    private let kTotalUp = "traffic.totalUp"
    private let kTotalDown = "traffic.totalDown"

    private var pollTask: Task<Void, Never>?
    private var lastSampleAt: Date?

    private init() {
        totalUp = Int64(defaults.double(forKey: kTotalUp))
        totalDown = Int64(defaults.double(forKey: kTotalDown))
    }

    func startMonitoring() {
        stopMonitoring()
        sessionUp = 0
        sessionDown = 0
        uploadRate = 0
        downloadRate = 0
        lastSampleAt = Date()
        pollTask = Task { [weak self] in await self?.pollLoop() }
    }

    func stopMonitoring() {
        pollTask?.cancel()
        pollTask = nil
        uploadRate = 0
        downloadRate = 0
        lastSampleAt = nil
        persist()
    }

    func resetSession() {
        sessionUp = 0
        sessionDown = 0
    }

    func resetAll() {
        sessionUp = 0
        sessionDown = 0
        totalUp = 0
        totalDown = 0
        persist()
    }

    private func persist() {
        defaults.set(Double(totalUp), forKey: kTotalUp)
        defaults.set(Double(totalDown), forKey: kTotalDown)
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            do {
                try await streamOnce()
            } catch {
                if Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func streamOnce() async throws {
        let url = SingBoxConfig.controlURL.appendingPathComponent("traffic")
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        for try await line in bytes.lines {
            if Task.isCancelled { break }
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            apply(up: int64(object["up"]), down: int64(object["down"]))
        }
    }

    private func apply(up: Int64, down: Int64) {
        let now = Date()
        let dt: Double
        if let last = lastSampleAt {
            dt = max(0.2, min(3.0, now.timeIntervalSince(last)))
        } else {
            dt = 1.0
        }
        lastSampleAt = now
        uploadRate = up
        downloadRate = down
        let addUp = Int64(Double(up) * dt)
        let addDown = Int64(Double(down) * dt)
        if addUp > 0 || addDown > 0 {
            sessionUp &+= addUp
            sessionDown &+= addDown
            totalUp &+= addUp
            totalDown &+= addDown
            persist()
        }
    }

    private func int64(_ value: Any?) -> Int64 {
        if let number = value as? NSNumber { return number.int64Value }
        if let value = value as? Int64 { return value }
        if let value = value as? Int { return Int64(value) }
        return 0
    }

    nonisolated static func formatBytes(_ n: Int64) -> String {
        let value = Double(abs(n))
        if value < 1024 { return String(n) + " B" }
        if value < 1024 * 1024 { return String(format: "%.1f KB", value / 1024) }
        if value < 1024 * 1024 * 1024 { return String(format: "%.2f MB", value / (1024 * 1024)) }
        return String(format: "%.2f GB", value / (1024 * 1024 * 1024))
    }

    nonisolated static func formatRate(_ n: Int64) -> String {
        formatBytes(n) + "/s"
    }
}

/// 实时分流命中：每 2 秒读一次 clash 的当前连接。
@MainActor
final class ConnectionMonitor: ObservableObject {
    static let shared = ConnectionMonitor()

    @Published private(set) var snapshot = LiveConnectionSnapshot()
    @Published private(set) var isRunning = false
    @Published private(set) var lastUpdated: Date?

    private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        isRunning = true
        task = Task { [weak self] in
            while !Task.isCancelled {
                if let snap = await ClashAPI.connections() {
                    await MainActor.run {
                        self?.snapshot = snap
                        self?.lastUpdated = Date()
                    }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        isRunning = false
        snapshot = LiveConnectionSnapshot()
    }
}
