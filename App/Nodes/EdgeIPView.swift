import SwiftUI

/// Cloudflare 优选 IP：给「域名在 Cloudflare 后面」的节点换一个更快的边缘 IP。
struct EdgeIPView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager
    @Environment(\.dismiss) private var dismiss

    let node: ProxyNode

    @State private var results: [EdgeProbeResult] = []
    @State private var isScanning = false
    @State private var count = 24
    @State private var currentServer = ""

    private var hint: String? {
        node.p("sni") ?? node.p("host") ?? node.p("peer")
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Text("当前地址")
                    Spacer()
                    Text(currentServer.isEmpty ? node.server : currentServer)
                        .font(.caption.monospaced())
                        .foregroundColor(InkTheme.inkSoft)
                }
                if let hint {
                    HStack {
                        Text("SNI / Host")
                        Spacer()
                        Text(hint).font(.caption.monospaced()).foregroundColor(InkTheme.inkSoft)
                    }
                    Text("只换 IP，SNI / Host / path 全部保留；适合节点域名由 Cloudflare 加速的情况。")
                        .font(.caption2).foregroundColor(InkTheme.inkSoft)
                } else {
                    Text("这个节点没有 SNI / Host，换成 Cloudflare IP 大概率连不上，建议先确认是 CF 加速的域名。")
                        .font(.caption2).foregroundColor(InkTheme.gold)
                }
            } header: {
                InkSectionHeader(title: "节点", subtitle: node.detail)
            }

            Section {
                Stepper(value: $count, in: 8...64, step: 8) {
                    HStack {
                        Text("候选数量")
                        Spacer()
                        Text("\(count) 个").foregroundColor(InkTheme.inkSoft)
                    }
                }
                Button {
                    Task { await scan(newBatch: false) }
                } label: {
                    HStack {
                        Label(isScanning ? "扫描中…" : "开始扫描", systemImage: "antenna.radiowaves.left.and.right")
                        if isScanning { ProgressView().padding(.leading, 4) }
                    }
                }
                .disabled(isScanning)
                Button {
                    Task { await scan(newBatch: true) }
                } label: {
                    Label("换一批再扫", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(isScanning)
                Text("从 Cloudflare 官方网段抽样，按到本机的 TCP 建连延迟排序。")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
            } header: {
                InkSectionHeader(title: "扫描", subtitle: "换批次会重新抽样，结果只在这台设备上")
            }

            Section {
                if results.isEmpty {
                    InkEmpty(title: "还没有结果", detail: "点「开始扫描」抽样测速", symbol: "globe")
                }
                ForEach(results) { result in
                    Button {
                        apply(result.ip)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: result.isReachable ? "checkmark.circle" : "xmark.circle")
                                .foregroundColor(result.isReachable ? InkTheme.pine : InkTheme.cinnabar)
                            Text(result.ip)
                                .font(.subheadline.monospaced())
                                .foregroundColor(InkTheme.ink)
                            Spacer()
                            Text(result.label)
                                .font(.caption.monospacedDigit())
                                .foregroundColor(result.isReachable ? InkTheme.pine : InkTheme.inkSoft)
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                InkSectionHeader(title: "结果", subtitle: "点一行即把节点地址换成该 IP")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .inkScreen()
        .navigationTitle("Cloudflare 优选 IP")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
        .onAppear { currentServer = node.server }
    }

    private func scan(newBatch: Bool) async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }
        let seed: UInt64 = newBatch ? UInt64(Date().timeIntervalSince1970) : 20261213
        let ips = EdgeOptimizer.sample(count: count, seed: seed)
        let probed = await EdgeOptimizer.probe(ips, port: node.port)
        results = probed
        let reachable = probed.filter(\.isReachable).count
        state.banner = "优选扫描完成：\(reachable)/\(probed.count) 个 IP 可连"
    }

    private func apply(_ ip: String) {
        var updated = node
        updated.server = ip
        state.updateNode(updated)
        currentServer = ip
        state.banner = "已把「\(node.name)」的地址换成 \(ip)"
        Task { await vpn.restartIfActive(state: state) }
    }
}
