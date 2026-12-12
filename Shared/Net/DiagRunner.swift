import Foundation
#if canImport(Combine)
import Combine
#endif

/// 60 秒网络诊断：按档位周期做 TCP 建连采样，实时算平均延迟与丢包。
@MainActor
final class DiagRunner: ObservableObject {
    static let shared = DiagRunner()

    @Published private(set) var samples: [DiagSample] = []
    @Published private(set) var isRunning = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var mode: DiagMode = .standard
    @Published var target: DiagTarget = DiagTarget.presets[0]
    @Published private(set) var startedAt: Date?
    @Published private(set) var finishedAt: Date?

    private var task: Task<Void, Never>?

    var summary: DiagSummary { DiagMath.summary(samples) }

    var remaining: TimeInterval {
        guard let startedAt, isRunning else { return 0 }
        return max(0, mode.duration - Date().timeIntervalSince(startedAt))
    }

    func start(mode: DiagMode = .standard, target: DiagTarget) {
        guard !isRunning else { return }
        self.mode = mode
        self.target = target
        samples = []
        progress = 0
        isRunning = true
        startedAt = Date()
        finishedAt = nil
        task = Task { [weak self] in
            guard let self else { return }
            let deadline = Date().addingTimeInterval(mode.duration)
            while !Task.isCancelled && Date() < deadline {
                await self.runBatch()
                let elapsed = Date().timeIntervalSince(deadline.addingTimeInterval(-mode.duration))
                self.progress = min(1, max(0, elapsed / mode.duration))
                let wait = mode.interval * Double(mode.concurrency)
                try? await Task.sleep(nanoseconds: UInt64(max(0.2, wait) * 1_000_000_000))
            }
            await MainActor.run {
                self.isRunning = false
                self.progress = 1
                self.finishedAt = Date()
                let snapshot = DiagMath.summary(self.samples)
                AppLog.write("诊断结束：\(self.target.display) \(snapshot.headline)", tag: "diag")
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
    }

    private func runBatch() async {
        let count = mode.concurrency
        let target = self.target
        let timeout: TimeInterval = mode == .deep ? 1.2 : 2.0
        #if canImport(Network)
        let results = await withTaskGroup(of: Int?.self) { group -> [Int?] in
            for _ in 0..<count {
                group.addTask { await EndpointProber.tcp(host: target.host, port: target.port, timeout: timeout) }
            }
            var values: [Int?] = []
            for await value in group { values.append(value) }
            return values
        }
        var next = samples
        for value in results {
            if let value { next.append(DiagSample.success(value)) } else { next.append(DiagSample.failure()) }
        }
        samples = next
        #else
        samples.append(.failure())
        #endif
    }
}
