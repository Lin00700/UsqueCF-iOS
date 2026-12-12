import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager
    @ObservedObject private var traffic = VPNTraffic.shared

    @State private var showNodePicker = false

    private var plan: TunnelPlan { state.currentPlan }
    private var summary: [String] { ConfigBuilder.summary(plan) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                dialBlock
                sceneRow
                endpointRow
                summaryCard
                trafficCard
                quickActions
                if let error = vpn.error {
                    Text(error)
                        .font(.footnote)
                        .foregroundColor(InkTheme.cinnabar)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(InkTheme.cinnabar.opacity(0.08)))
                }
                if let banner = state.banner {
                    Text(banner)
                        .font(.footnote)
                        .foregroundColor(InkTheme.pine)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(InkTheme.pine.opacity(0.08)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .inkScreen()
        .navigationTitle("云渡 UsqueCF")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showNodePicker) {
            NavigationStack { NodesView() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("墨守一径 · 云渡八方")
                    .font(.caption)
                    .foregroundColor(InkTheme.inkSoft)
                Spacer()
                InkPill(text: vpn.statusText,
                        tint: vpn.isConnected ? InkTheme.pine : (vpn.isActive ? InkTheme.gold : InkTheme.inkSoft))
            }
            Text(vpn.statusDetail)
                .font(.footnote)
                .foregroundColor(InkTheme.inkSoft)
        }
        .padding(.top, 6)
    }

    private var dialBlock: some View {
        VStack(spacing: 12) {
            InkDial(progress: vpn.isConnected ? 1 : (vpn.isActive ? 0.6 : 0.18),
                    isActive: vpn.isActive,
                    isConnected: vpn.isConnected,
                    symbol: vpn.isConnected ? "shield.lefthalf.filled" : "power",
                    caption: vpn.isActive ? "轻点断开" : "轻点连接") {
                Task { await vpn.toggle(state: state) }
            }
            HStack(spacing: 16) {
                Label(VPNTraffic.formatRate(traffic.uploadRate), systemImage: "arrow.up")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(InkTheme.inkSoft)
                Label(VPNTraffic.formatRate(traffic.downloadRate), systemImage: "arrow.down")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(InkTheme.inkSoft)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var sceneRow: some View {
        HStack(spacing: 12) {
            Image(systemName: state.draft.chain.enabled ? "link" : (state.draft.globalProxy ? "globe.asia.australia" : "arrow.triangle.branch"))
                .foregroundColor(InkTheme.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text("当前场景")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
                Text(state.activeScene?.name ?? "自定义配置（\(state.draft.modeTitle)）")
                    .font(.subheadline).foregroundColor(InkTheme.ink)
            }
            Spacer()
            Menu {
                ForEach(ScenePreset.allCases) { preset in
                    Button {
                        state.apply(preset: preset)
                        restartIfNeeded()
                    } label: {
                        Label(preset.title, systemImage: preset.symbol)
                    }
                }
                if !state.scenes.isEmpty {
                    Divider()
                    ForEach(state.scenes) { scene in
                        Button {
                            state.apply(scene: scene)
                            restartIfNeeded()
                        } label: {
                            Label(scene.name, systemImage: scene.symbol)
                        }
                    }
                }
            } label: {
                Text("切换")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(InkTheme.gold.opacity(0.15)))
                    .foregroundColor(InkTheme.gold)
            }
        }
        .inkCard()
    }

    @ViewBuilder
    private var endpointRow: some View {
        if let subscription = state.subscription(id: state.draft.subscriptionID) ?? state.activeSubscription {
            HStack(spacing: 12) {
                Image(systemName: "cloud")
                    .foregroundColor(InkTheme.azurite)
                VStack(alignment: .leading, spacing: 2) {
                    Text("端点 · \(subscription.name)")
                        .font(.caption2).foregroundColor(InkTheme.inkSoft)
                    Text(subscription.activeEndpoint?.fullText ?? "未选端点")
                        .font(.subheadline).foregroundColor(InkTheme.ink)
                        .lineLimit(1)
                }
                Spacer()
                if let result = subscription.activeEndpoint.flatMap({ state.probeResults[$0.id] }) {
                    Text(result.label)
                        .font(.caption.monospacedDigit())
                        .foregroundColor(result.isReachable ? InkTheme.pine : InkTheme.cinnabar)
                }
                Menu {
                    ForEach(subscription.sortedEndpoints.prefix(30)) { endpoint in
                        Button {
                            state.selectEndpoint(endpoint.id, in: subscription.id)
                            restartIfNeeded()
                        } label: {
                            Text(endpoint.fullText)
                        }
                    }
                } label: {
                    Text("换")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(InkTheme.azurite.opacity(0.15)))
                        .foregroundColor(InkTheme.azurite)
                }
            }
            .inkCard()
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            InkSectionHeader(title: "生效链路", subtitle: "连接时按这里的顺序下发配置")
            ForEach(summary, id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(InkTheme.cinnabar.opacity(0.6)).frame(width: 5, height: 5).padding(.top, 6)
                    Text(line).font(.footnote).foregroundColor(InkTheme.ink)
                }
            }
            if let issue = state.endpointBindingIssue() {
                Text(issue)
                    .font(.caption)
                    .foregroundColor(InkTheme.gold)
            }
            HStack(spacing: 8) {
                Text(plan.chain.enabled ? "链式两跳" : "单跳直出")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
                Spacer()
                Text(state.draft.dns.summary)
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
                    .lineLimit(1)
            }
        }
        .inkCard()
    }

    private var trafficCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            InkSectionHeader(title: "流量", subtitle: "累计数据保存在本机，重置不影响配置")
            HStack {
                StatCell(title: "本次上行", value: VPNTraffic.formatBytes(traffic.sessionUp))
                StatCell(title: "本次下行", value: VPNTraffic.formatBytes(traffic.sessionDown))
            }
            HStack {
                StatCell(title: "累计上行", value: VPNTraffic.formatBytes(traffic.totalUp), tint: InkTheme.inkSoft)
                StatCell(title: "累计下行", value: VPNTraffic.formatBytes(traffic.totalDown), tint: InkTheme.inkSoft)
            }
            HStack(spacing: 10) {
                Button("本次归零") { traffic.resetSession() }
                    .font(.caption)
                Button("全部归零") { traffic.resetAll() }
                    .font(.caption)
                    .foregroundColor(InkTheme.cinnabar)
            }
        }
        .inkCard()
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            InkSectionHeader(title: "快捷操作")
            HStack(spacing: 10) {
                actionButton("节点测速", symbol: "speedometer") {
                    Task { await state.testNodes() }
                }
                actionButton("端点测速", symbol: "antenna.radiowaves.left.and.right") {
                    if let subscription = state.subscription(id: state.draft.subscriptionID) ?? state.activeSubscription {
                        Task { await state.probeEndpoints(subscription.id) }
                    } else {
                        state.banner = "还没有端点订阅，先在「端点」里添加"
                    }
                }
                actionButton("重新连接", symbol: "arrow.clockwise") {
                    Task { await vpn.restartIfActive(state: state) }
                }
            }
        }
        .inkCard()
    }

    private func actionButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 18, weight: .light))
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(InkTheme.paperDeep.opacity(0.5)))
            .foregroundColor(InkTheme.ink)
        }
        .buttonStyle(.plain)
    }

    private func restartIfNeeded() {
        Task { await vpn.restartIfActive(state: state) }
    }
}
