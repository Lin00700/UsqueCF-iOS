import SwiftUI

struct DiagnosticsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager
    @ObservedObject private var diag = DiagRunner.shared
    @ObservedObject private var monitor = ConnectionMonitor.shared

    @State private var targetID = DiagTarget.presets[0].id
    @State private var mode: DiagMode = .standard
    @State private var showDeepConfirm = false
    @State private var logText = ""
    @State private var extLogText: String?
    @State private var extLogLoading = false
    @State private var shareItem: ShareItem?
    @State private var pingText: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                diagCard
                connectionCard
                logCard
            }
            .padding(16)
        }
        .inkScreen()
        .navigationTitle("诊断")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            targetID = state.diagTargetID
            if logText.isEmpty { logText = AppLog.read() }
            if extLogText == nil { Task { await refreshExtensionLog() } }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
        }
        .confirmationDialog("深度探测会持续 120 秒并提高采样频率，耗电与流量更高。",
                            isPresented: $showDeepConfirm, titleVisibility: .visible) {
            Button("开始深度探测", role: .destructive) {
                start(.deep)
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var target: DiagTarget {
        DiagTarget.presets.first { $0.id == targetID } ?? DiagTarget.presets[0]
    }

    private var diagCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            InkSectionHeader(title: "60 秒网络诊断", subtitle: "TCP 建连采样，实时算平均延迟与丢包")
            Picker("探测目标", selection: $targetID) {
                ForEach(DiagTarget.presets) { item in
                    Text(item.name + " · " + item.display).tag(item.id)
                }
            }
            .pickerStyle(.menu)
            Picker("档位", selection: $mode) {
                ForEach(DiagMode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            Text(mode.detail).font(.caption2).foregroundColor(InkTheme.inkSoft)

            HStack(spacing: 10) {
                Button {
                    if mode == .deep {
                        showDeepConfirm = true
                    } else {
                        start(.standard)
                    }
                } label: {
                    Label(diag.isRunning ? "诊断中…" : "开始诊断", systemImage: "play.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(InkTheme.cinnabar)
                .disabled(diag.isRunning)
                if diag.isRunning {
                    Button("停止") { diag.cancel() }
                        .buttonStyle(.bordered)
                    Text("剩余 \(Int(diag.remaining)) 秒")
                        .font(.caption2).foregroundColor(InkTheme.inkSoft)
                }
            }

            if diag.isRunning || !diag.samples.isEmpty {
                ProgressView(value: diag.progress).tint(InkTheme.pine)
                chart
                Text(diag.summary.headline)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(diag.summary.isHealthy ? InkTheme.pine : InkTheme.cinnabar)
                Text(diag.summary.detail)
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(ConfigBuilder.summary(state.currentPlan), id: \.self) { line in
                    Text(line).font(.caption2).foregroundColor(InkTheme.inkSoft)
                }
            }
            .padding(.top, 2)

            HStack(spacing: 10) {
                Button {
                    Task { pingText = await vpn.ping() }
                } label: {
                    Label("扩展自检", systemImage: "bolt.horizontal.circle")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                if let pingText {
                    Text(pingText).font(.caption2).foregroundColor(InkTheme.inkSoft).lineLimit(2)
                }
            }
        }
        .inkCard()
    }

    private var chart: some View {
        let points = DiagMath.chartPoints(diag.samples).map { $0.y }
        return ZStack {
            RoundedRectangle(cornerRadius: 10).fill(InkTheme.paperDeep.opacity(0.35))
            GeometryReader { geo in
                Path { path in
                    for index in 1...4 {
                        let y = geo.size.height * CGFloat(index) / 5
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geo.size.width, y: y))
                    }
                }
                .stroke(InkTheme.hairline, lineWidth: 0.5)
                Sparkline(values: points)
                    .stroke(InkTheme.cinnabar, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .padding(6)
            }
        }
        .frame(height: 110)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                InkSectionHeader(title: "实时分流命中",
                                 subtitle: monitor.lastUpdated == nil ? "连接后每 2 秒刷新" : "最近刷新 " + EndpointsView.timeText(monitor.lastUpdated!))
                Spacer()
                if monitor.isRunning {
                    Text("\(monitor.snapshot.rawCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(InkTheme.pine)
                }
            }
            if monitor.snapshot.connections.isEmpty {
                InkEmpty(title: monitor.isRunning ? "暂时没有活跃连接" : "隧道未连接",
                         detail: "这里会显示每条连接走了哪个出站、命中了哪条规则",
                         symbol: "point.3.filled.connected.trianglepath.dotted")
            } else {
                ForEach(monitor.snapshot.byChain) { item in
                    HStack {
                        Text(item.chain).font(.caption2.monospaced()).foregroundColor(InkTheme.inkSoft).lineLimit(1)
                        Spacer()
                        InkPill(text: "\(item.count) 条", tint: InkTheme.pine)
                    }
                }
                ForEach(monitor.snapshot.connections.prefix(12)) { connection in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(connection.target).font(.footnote).foregroundColor(InkTheme.ink).lineLimit(1)
                            Spacer()
                            Text(connection.trafficText).font(.caption2.monospacedDigit()).foregroundColor(InkTheme.inkSoft)
                        }
                        Text(connection.chainText + " · " + connection.ruleText)
                            .font(.caption2).foregroundColor(InkTheme.inkSoft).lineLimit(1)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .inkCard()
    }

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            InkSectionHeader(title: "日志与导出",
                             subtitle: "主 App 日志 \(AppLog.sizeBytes() / 1024) KB · 扩展日志走 XPC")
            ScrollView {
                Text(logText.isEmpty ? "（暂无日志）" : logText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(InkTheme.inkSoft)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 130)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(InkTheme.paperDeep.opacity(0.35)))

            HStack {
                Text("扩展日志（XPC 回传）").font(.caption.weight(.medium)).foregroundColor(InkTheme.ink)
                Spacer()
                if extLogLoading {
                    ProgressView().controlSize(.mini)
                } else if let extLogText {
                    Text("\(extLogText.count) 字").font(.caption2.monospacedDigit()).foregroundColor(InkTheme.inkSoft)
                }
            }
            ScrollView {
                Text(extLogText ?? "点下面的「拉取扩展日志」，从隧道扩展的内存里取回 [ext] 日志。")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(InkTheme.inkSoft)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 150)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(InkTheme.paperDeep.opacity(0.35)))
            Text("扩展日志不落盘：留存在扩展进程内存（最多 600 条 / 128 KB），重启扩展就重新计。")
                .font(.caption2).foregroundColor(InkTheme.inkSoft)

            HStack(spacing: 10) {
                Button {
                    logText = AppLog.read()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise").font(.caption)
                }
                .buttonStyle(.bordered)
                Button {
                    AppLog.clear()
                    logText = AppLog.read()
                } label: {
                    Label("清空", systemImage: "trash").font(.caption)
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await refreshExtensionLog() }
                } label: {
                    Label(extLogLoading ? "拉取中…" : "拉取扩展日志", systemImage: "bolt.horizontal.circle").font(.caption)
                }
                .buttonStyle(.bordered)
                .disabled(extLogLoading)
                Button {
                    Task { await exportDiagnostics() }
                } label: {
                    Label("导出诊断", systemImage: "square.and.arrow.up").font(.caption)
                }
                .buttonStyle(.borderedProminent)
                .tint(InkTheme.cinnabar)
                .disabled(extLogLoading)
            }
            Button {
                exportConfig()
            } label: {
                Label("导出脱敏 sing-box 配置", systemImage: "doc.badge.gearshape")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            Text("导出前会自动脱敏：私钥、UUID、密码、订阅地址、IP 与邮箱都会打码。")
                .font(.caption2).foregroundColor(InkTheme.inkSoft)
        }
        .inkCard()
    }

    private func start(_ selected: DiagMode) {
        state.diagTargetID = targetID
        diag.start(mode: selected, target: target)
    }

    private func refreshExtensionLog() async {
        extLogLoading = true
        let text = await vpn.extensionLog()
        extLogText = text
        extLogLoading = false
    }

    private func exportDiagnostics() async {
        let header = """
        UsqueCF 诊断报告
        时间：\(Date())
        版本：\(SettingsView.versionText)
        状态：\(vpn.statusText)
        场景：\(state.draft.name)（\(state.draft.modeTitle)）
        目标：\(target.display)
        \(ConfigBuilder.summary(state.currentPlan).joined(separator: "\n"))
        \(diag.summary.detail)

        """
        // 导出时再拉一次扩展日志，确保报告里是当前这一刻的 [ext] 日志。
        let extLog = await vpn.extensionLog()
        extLogText = extLog
        let merged = DiagReport.merge(appLog: AppLog.read(limit: 80_000), extensionLog: extLog)
        write(name: LogSanitizer.exportFileName(), text: header + LogSanitizer.sanitize(merged))
    }

    private func exportConfig() {
        let text = ConfigBuilder.redacted(state.configJSON)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        write(name: "UsqueCF-config-" + formatter.string(from: Date()) + ".json", text: text)
    }

    private func write(name: String, text: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            shareItem = ShareItem(url: url)
        } catch {
            state.banner = "导出失败：" + error.localizedDescription
        }
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}
