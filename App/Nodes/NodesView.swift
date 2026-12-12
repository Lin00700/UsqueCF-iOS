import SwiftUI

struct NodesView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager

    @State private var showImport = false
    @State private var showScanner = false
    @State private var editing: ProxyNode?
    @State private var edgeNode: ProxyNode?
    @State private var importText = ""
    @State private var subscriptionURL = ""
    @State private var isFetching = false

    var body: some View {
        List {
            Section {
                if state.nodes.isEmpty {
                    InkEmpty(title: "还没有节点",
                             detail: "支持 vless / vmess / trojan / ss / hy2 / tuic / wireguard 分享链接与 sing-box JSON",
                             symbol: "point.3.connected.trianglepath.dotted")
                }
                ForEach(state.nodes) { node in
                    nodeRow(node)
                }
                .onDelete { offsets in
                    var ids = Set<UUID>()
                    for index in offsets { ids.insert(state.nodes[index].id) }
                    state.deleteNodes(ids)
                }
            } header: {
                InkSectionHeader(title: "代理节点", subtitle: "点一行即切为当前落地；左滑删除")
            }

            Section {
                HStack(spacing: 10) {
                    Button {
                        Task { await state.testNodes() }
                    } label: {
                        Label(state.isTestingNodes ? "测速中…" : "全部测速", systemImage: "speedometer")
                    }
                    .disabled(state.isTestingNodes || state.nodes.isEmpty)
                    Spacer()
                    Button {
                        Task {
                            if await state.testNodesAndSelectFastest() != nil {
                                await vpn.restartIfActive(state: state)
                            }
                        }
                    } label: {
                        Label("测速并选最快", systemImage: "wand.and.stars")
                            .font(.caption)
                    }
                    .disabled(state.isTestingNodes || state.nodes.isEmpty)
                }
                if vpn.isConnected {
                    Text("已连接：测速会走 sing-box 的真实代理延迟；未连接时显示 TCP 建连延迟。")
                        .font(.caption2).foregroundColor(InkTheme.inkSoft)
                }
            } header: {
                InkSectionHeader(title: "测速")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .inkScreen()
        .navigationTitle("节点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        showImport = true
                    } label: {
                        Label("粘贴链接 / JSON", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        showScanner = true
                    } label: {
                        Label("扫描二维码", systemImage: "qrcode.viewfinder")
                    }
                    Divider()
                    Button {
                        edgeNode = state.selectedNode
                    } label: {
                        Label("Cloudflare 优选 IP", systemImage: "globe.asia.australia")
                    }
                    .disabled(state.selectedNode == nil)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("导入节点")
            }
        }
        .sheet(isPresented: $showImport) {
            importSheet
        }
        .sheet(isPresented: $showScanner) {
            QRScannerSheet { code in
                state.importNodes(from: code)
            }
        }
        .sheet(item: $editing) { node in
            NavigationStack {
                NodeEditorView(node: node)
            }
        }
        .sheet(item: $edgeNode) { node in
            NavigationStack {
                EdgeIPView(node: node)
            }
        }
    }

    private func nodeRow(_ node: ProxyNode) -> some View {
        Button {
            state.selectNode(node.id)
            Task { await vpn.restartIfActive(state: state) }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(state.selectedNodeID == node.id ? InkTheme.pine.opacity(0.18) : InkTheme.paperDeep.opacity(0.5))
                        .frame(width: 34, height: 34)
                    Image(systemName: state.selectedNodeID == node.id ? "checkmark" : "network")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(state.selectedNodeID == node.id ? InkTheme.pine : InkTheme.inkSoft)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(node.name)
                        .font(.subheadline)
                        .foregroundColor(InkTheme.ink)
                        .lineLimit(1)
                    Text(node.detail)
                        .font(.caption2)
                        .foregroundColor(InkTheme.inkSoft)
                        .lineLimit(1)
                    if let chain = chainLabel(node) {
                        Text(chain)
                            .font(.caption2)
                            .foregroundColor(InkTheme.gold)
                            .lineLimit(1)
                    }
                    if let reason = SingBoxConfig.unsupportedReason(node) {
                        Text(reason)
                            .font(.caption2)
                            .foregroundColor(InkTheme.cinnabar)
                            .lineLimit(2)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if let latency = state.nodeLatency[node.id] {
                        Text(latency.label)
                            .font(.caption.monospacedDigit())
                            .foregroundColor(latency.isReachable ? InkTheme.pine : InkTheme.cinnabar)
                    } else {
                        Text("未测")
                            .font(.caption2)
                            .foregroundColor(InkTheme.inkSoft)
                    }
                    Text(ProxyProtocol.title(node.proto))
                        .font(.caption2)
                        .foregroundColor(InkTheme.inkSoft)
                }
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                state.deleteNodes([node.id])
            } label: {
                Label("删除", systemImage: "trash")
            }
            Button {
                editing = node
            } label: {
                Label("编辑", systemImage: "slider.horizontal.3")
            }
            .tint(InkTheme.azurite)
        }
    }

    private func chainLabel(_ node: ProxyNode) -> String? {
        let chain = SingBoxConfig.detourChain(nodes: state.nodes, node: node)
        guard !chain.isEmpty else { return nil }
        return "前置 " + chain.map(\.name).reversed().joined(separator: " → ")
    }

    private var importSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $importText)
                        .frame(minHeight: 140)
                        .font(.system(.footnote, design: .monospaced))
                } header: {
                    InkSectionHeader(title: "粘贴内容", subtitle: "分享链接可多行；也接受 Base64 订阅、sing-box JSON、WireGuard 配置")
                }
                Section {
                    TextField("https:// 订阅地址", text: $subscriptionURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button {
                        Task { await fetchSubscription() }
                    } label: {
                        HStack {
                            Label("拉取订阅并导入", systemImage: "arrow.down.circle")
                            Spacer()
                            if isFetching { ProgressView() }
                        }
                    }
                    .disabled(isFetching || subscriptionURL.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    InkSectionHeader(title: "代理订阅", subtitle: "机场订阅链接，导入后节点留在本机")
                }
                Section {
                    Button {
                        let count = state.importNodes(from: importText)
                        if count > 0 { showImport = false }
                    } label: {
                        Label("导入粘贴内容", systemImage: "tray.and.arrow.down")
                    }
                    .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("导入节点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showImport = false }
                }
            }
            .errorAlert($state.banner)
        }
    }

    private func fetchSubscription() async {
        let url = subscriptionURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsedURL = URL(string: url), parsedURL.scheme != nil else {
            state.banner = "订阅地址格式不对"
            return
        }
        isFetching = true
        defer { isFetching = false }
        do {
            let nodes = try await LinkParser.fetchSubscription(url)
            var added = 0
            for node in nodes {
                state.addNode(node)
                added += 1
            }
            state.banner = added > 0 ? "订阅导入 \(added) 个节点" : "订阅里没有可用节点"
            if added > 0 {
                importText = ""
                subscriptionURL = ""
                showImport = false
            }
        } catch {
            state.banner = "订阅拉取失败：" + error.localizedDescription
        }
    }
}

struct NodeEditorView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var draft: ProxyNode
    @State private var paramText = ""
    @State private var detourID: UUID?

    init(node: ProxyNode) {
        _draft = State(initialValue: node)
        _detourID = State(initialValue: node.detourID)
    }

    var body: some View {
        Form {
            Section {
                TextField("名称", text: $draft.name)
                TextField("协议（vless / vmess / trojan / ss / hysteria2 / tuic / wireguard）", text: $draft.proto)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("服务器地址", text: $draft.server)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                HStack {
                    Text("端口")
                    Spacer()
                    TextField("443", value: $draft.port, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
                TextField("密码 / UUID / 私钥", text: $draft.secret)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                InkSectionHeader(title: "基本参数")
            }

            Section {
                TextEditor(text: $paramText)
                    .frame(minHeight: 120)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                InkSectionHeader(title: "扩展参数", subtitle: "每行 key=value，例如 sni=example.com、type=ws、path=/ws")
            }

            Section {
                Picker("前置节点（链式）", selection: $detourID) {
                    Text("不使用前置").tag(UUID?.none)
                    ForEach(state.nodes.filter { $0.id != draft.id }) { candidate in
                        Text(candidate.name).tag(Optional(candidate.id))
                    }
                }
            } header: {
                InkSectionHeader(title: "链式代理", subtitle: "选一个前置节点，本节点会先经它再落地")
            }

            if let reason = SingBoxConfig.unsupportedReason(draft) {
                Section {
                    Text(reason).font(.footnote).foregroundColor(InkTheme.cinnabar)
                }
            }
        }
        .navigationTitle(draft.name.isEmpty ? "编辑节点" : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
            }
        }
        .onAppear {
            if paramText.isEmpty {
                paramText = draft.params.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value }.joined(separator: "\n")
            }
        }
    }

    private func save() {
        var params: [String: String] = [:]
        for line in paramText.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let text = String(line).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, let equal = text.firstIndex(of: "=") else { continue }
            let key = String(text[..<equal]).trimmingCharacters(in: .whitespaces)
            let value = String(text[text.index(after: equal)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { params[key] = value }
        }
        draft.params = params
        draft.detourID = detourID
        state.updateNode(draft)
        dismiss()
    }
}
