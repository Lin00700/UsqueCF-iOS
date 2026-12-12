import SwiftUI

struct ChainView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager

    @State private var chain = ChainConfig()
    @State private var loaded = false

    private var canRun: Bool {
        chain.isRunnable(resolveNode: { state.node(id: $0) }, resolveWarp: { state.warp(id: $0) })
    }

    var body: some View {
        Form {
            Section {
                Toggle("启用链式代理", isOn: $chain.enabled)
                Text("入口先接手你的流量，落地再把它送出去：sing-box 里是 `detour` 出站链。")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
            } header: {
                InkSectionHeader(title: "总开关")
            }

            Section {
                Picker("入口类型", selection: $chain.entryKind) {
                    ForEach(ChainEntryKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                switch chain.entryKind {
                case .warp:
                    Picker("WARP 账号", selection: $chain.entryWarpProfileID) {
                        Text("未选择").tag(UUID?.none)
                        ForEach(state.warpProfiles) { profile in
                            Text(profile.name + " · " + profile.tier.shortTitle).tag(Optional(profile.id))
                        }
                    }
                    if let profile = state.warp(id: chain.entryWarpProfileID) {
                        Text("入口端点：" + (state.activeEndpoint?.fullText ?? profile.endpointText))
                            .font(.caption2).foregroundColor(InkTheme.inkSoft)
                    }
                case .node:
                    Picker("代理节点", selection: $chain.entryNodeID) {
                        Text("未选择").tag(UUID?.none)
                        ForEach(state.nodes) { node in
                            Text(node.name + " · " + ProxyProtocol.title(node.proto)).tag(Optional(node.id))
                        }
                    }
                }
            } header: {
                InkSectionHeader(title: "① 前置入口", subtitle: "WARP 入口适合做隐蔽前置；节点入口适合两地接力")
            }

            Section {
                Picker("落地类型", selection: $chain.exitKind) {
                    ForEach(ChainExitKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                switch chain.exitKind {
                case .node:
                    Picker("代理节点", selection: $chain.exitNodeID) {
                        Text("未选择").tag(UUID?.none)
                        ForEach(state.nodes) { node in
                            Text(node.name + " · " + ProxyProtocol.title(node.proto)).tag(Optional(node.id))
                        }
                    }
                case .warp:
                    Picker("WARP 账号", selection: $chain.exitWarpProfileID) {
                        Text("未选择").tag(UUID?.none)
                        ForEach(state.warpProfiles) { profile in
                            Text(profile.name + " · " + profile.tier.shortTitle).tag(Optional(profile.id))
                        }
                    }
                case .socks5:
                    TextField("SOCKS5 地址", text: $chain.socksHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        Text("端口")
                        Spacer()
                        TextField("1080", value: $chain.socksPort, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    TextField("用户名（可选）", text: $chain.socksUser)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码（可选）", text: $chain.socksPass)
                case .http:
                    TextField("HTTP 代理地址", text: $chain.httpHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        Text("端口")
                        Spacer()
                        TextField("8080", value: $chain.httpPort, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    TextField("用户名（可选）", text: $chain.httpUser)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码（可选）", text: $chain.httpPass)
                }
            } header: {
                InkSectionHeader(title: "② 落地出口", subtitle: "真正出网的节点；支持 WireGuard / SOCKS5 / HTTP / 代理节点")
            }

            Section {
                Text(chain.summary(resolveNode: { state.node(id: $0) }, resolveWarp: { state.warp(id: $0) }))
                    .font(.footnote)
                    .foregroundColor(canRun ? InkTheme.pine : InkTheme.cinnabar)
                if !canRun && chain.enabled {
                    Text("入口与落地都选齐、且不是同一个节点之后才能生成链。")
                        .font(.caption2).foregroundColor(InkTheme.inkSoft)
                }
            } header: {
                InkSectionHeader(title: "③ 链路预览")
            }

            Section {
                Button {
                    state.draft.chain = chain
                    state.banner = canRun ? "链路已更新" : "链路未完整，连接时会提示"
                    Task { await vpn.restartIfActive(state: state) }
                } label: {
                    Label("保存链路", systemImage: "checkmark.circle")
                }
            }
        }
        .navigationTitle("链式组装")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            chain = state.draft.chain
        }
    }
}
