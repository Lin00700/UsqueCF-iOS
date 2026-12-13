import SwiftUI

struct EndpointsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager

    @State private var showAddSubscription = false
    @State private var editingWarp: WarpProfile?
    @State private var showWarpEditor = false
    @State private var showConfImport = false
    @State private var confText = ""
    @State private var isRegistering = false

    var body: some View {
        List {
            Section {
                if state.warpProfiles.isEmpty {
                    InkEmpty(title: "还没有 WARP 账号",
                             detail: "可以一键注册免费 WARP 账号，或导入 wgcf 生成的 .conf",
                             symbol: "shield.lefthalf.filled")
                }
                ForEach(state.warpProfiles) { profile in
                    Button {
                        editingWarp = profile
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "shield.lefthalf.filled")
                                .foregroundColor(profile.isComplete ? InkTheme.pine : InkTheme.cinnabar)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(profile.name).font(.subheadline).foregroundColor(InkTheme.ink)
                                Text(profile.tier.title + " · " + profile.endpointText)
                                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if state.warpProfileID == profile.id {
                                InkPill(text: "当前", tint: InkTheme.pine)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    let ids = offsets.map { state.warpProfiles[$0].id }
                    for id in ids { state.deleteWarpProfile(id) }
                }
            } header: {
                InkSectionHeader(title: "WARP 账号", subtitle: "端点订阅按 Free / WARP+ / Zero Trust 等级一对一绑定")
            }

            Section {
                HStack(spacing: 10) {
                    Button {
                        Task { await registerWarp() }
                    } label: {
                        HStack {
                            Label("一键注册免费账号", systemImage: "plus.circle")
                            if isRegistering { ProgressView().padding(.leading, 4) }
                        }
                    }
                    .disabled(isRegistering)
                    Spacer()
                }
                Button {
                    showConfImport = true
                } label: {
                    Label("粘贴 WireGuard / wgcf 配置", systemImage: "doc.text")
                }
                Button {
                    showWarpEditor = true
                } label: {
                    Label("手动填写账号", systemImage: "square.and.pencil")
                }
            } header: {
                InkSectionHeader(title: "添加账号",
                                 subtitle: "注册走 Cloudflare 公共接口，可能随官方调整失效；失效时用 .conf 导入")
            }

            Section {
                if state.subscriptions.isEmpty {
                    InkEmpty(title: "还没有端点订阅",
                             detail: "导入 HTTPS 明文端点列表，按等级绑定后可在首页单步切换",
                             symbol: "cloud")
                }
                ForEach(state.subscriptions) { subscription in
                    NavigationLink {
                        SubscriptionDetailView(subscriptionID: subscription.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "cloud")
                                .foregroundColor(InkTheme.azurite)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(subscription.name).font(.subheadline).foregroundColor(InkTheme.ink)
                                    InkPill(text: subscription.tier.shortTitle, tint: InkTheme.azurite)
                                }
                                Text(subtitle(subscription))
                                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if state.activeSubscriptionID == subscription.id {
                                Image(systemName: "checkmark.circle.fill").foregroundColor(InkTheme.pine)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    let ids = offsets.map { state.subscriptions[$0].id }
                    for id in ids { state.deleteSubscription(id) }
                }
            } header: {
                InkSectionHeader(title: "端点订阅", subtitle: "最多 32 组、每组 512 个端点；https 明文列表")
            }

            if let issue = state.endpointBindingIssue() {
                Section {
                    Text(issue).font(.footnote).foregroundColor(InkTheme.gold)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .inkScreen()
        .navigationTitle("端点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showAddSubscription = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加订阅")
            }
        }
        .sheet(isPresented: $showAddSubscription) {
            SubscriptionAddView()
        }
        .sheet(isPresented: $showWarpEditor) {
            NavigationStack { WarpProfileEditorView(profile: nil) }
        }
        .sheet(item: $editingWarp) { profile in
            NavigationStack { WarpProfileEditorView(profile: profile) }
        }
        .sheet(isPresented: $showConfImport) {
            confImportSheet
        }
        .errorAlert($state.probeError)
    }

    private func subtitle(_ subscription: EndpointSubscription) -> String {
        var parts: [String] = []
        parts.append("\(subscription.endpoints.count) 个端点")
        if let active = subscription.activeEndpoint {
            parts.append(active.display)
        }
        if let error = subscription.lastError {
            parts.append(error)
        } else if let fetched = subscription.lastFetched {
            parts.append("更新于 " + Self.timeText(fetched))
        }
        if subscription.activeRemovedUpstream { parts.append("当前端点已不在最新订阅中") }
        return parts.joined(separator: " · ")
    }

    static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private var confImportSheet: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("粘贴 wgcf 生成的 .conf 全文（含 [Interface] / [Peer]）")
                    .font(.caption).foregroundColor(InkTheme.inkSoft)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TextEditor(text: $confText)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 240)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 12).fill(InkTheme.paper))
                Spacer()
            }
            .padding(16)
            .navigationTitle("导入 WireGuard 配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showConfImport = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        if let profile = WarpProfile.parseWireGuardConf(confText, name: "导入的 WARP") {
                            state.addWarpProfile(profile)
                            state.banner = "已导入 WARP 账号"
                            confText = ""
                            showConfImport = false
                        } else {
                            state.probeError = "没有找到 [Interface] PrivateKey 与 [Peer] PublicKey"
                        }
                    }
                    .disabled(confText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func registerWarp() async {
        guard !isRegistering else { return }
        isRegistering = true
        defer { isRegistering = false }
        do {
            let profile = try await WarpRegistrar.register()
            state.addWarpProfile(profile)
            state.banner = "已注册 \(profile.tier.title) 账号：" + profile.endpointText
        } catch {
            state.probeError = error.localizedDescription
        }
    }
}

struct SubscriptionAddView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var url = ""
    @State private var tier: WarpTier = .free
    @State private var refresh: SubscriptionRefresh = .daily
    @State private var isFetching = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("订阅名称（可留空）", text: $name)
                    TextField("https:// 端点列表地址", text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Picker("账号等级", selection: $tier) {
                        ForEach(WarpTier.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    Picker("刷新频率", selection: $refresh) {
                        ForEach(SubscriptionRefresh.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                } header: {
                    InkSectionHeader(title: "订阅信息", subtitle: "只接受 https；每行 IPv4:端口@备注 / [IPv6]:端口@备注 / 域名:端口")
                }
                Section {
                    Text(state.subscriptions.isEmpty ? "导入后会立刻拉一次列表" : "已有 \(state.subscriptions.count) 组订阅")
                        .font(.caption).foregroundColor(InkTheme.inkSoft)
                }
            }
            .navigationTitle("添加端点订阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await add() }
                    } label: {
                        if isFetching { ProgressView() } else { Text("添加") }
                    }
                    .disabled(isFetching || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func add() async {
        isFetching = true
        defer { isFetching = false }
        guard let subscription = state.addSubscription(url: url, name: name, tier: tier, refresh: refresh) else {
            return
        }
        await state.refreshSubscription(subscription.id)
        if state.subscription(id: subscription.id)?.lastError == nil {
            dismiss()
        }
    }
}

struct SubscriptionDetailView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager
    let subscriptionID: UUID

    @State private var isRefreshing = false

    private var subscription: EndpointSubscription? { state.subscription(id: subscriptionID) }

    var body: some View {
        List {
            if let subscription {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            InkPill(text: subscription.tier.title, tint: InkTheme.azurite)
                            Spacer()
                            Text("\(subscription.endpoints.count) / 512").font(.caption2).foregroundColor(InkTheme.inkSoft)
                        }
                        Text(subscription.url)
                            .font(.caption2)
                            .foregroundColor(InkTheme.inkSoft)
                            .lineLimit(2)
                        if let error = subscription.lastError {
                            Text(error).font(.caption).foregroundColor(InkTheme.cinnabar)
                        }
                        if subscription.activeRemovedUpstream {
                            Text("当前端点已不在最新订阅中，仍在沿用运行快照")
                                .font(.caption).foregroundColor(InkTheme.gold)
                        }
                    }
                }

                Section {
                    HStack(spacing: 10) {
                        Button {
                            Task { await refresh() }
                        } label: {
                            HStack {
                                Label(isRefreshing ? "刷新中…" : "刷新订阅", systemImage: "arrow.clockwise")
                                if isRefreshing { ProgressView().padding(.leading, 2) }
                            }
                        }
                        .disabled(isRefreshing)
                        Spacer()
                    }
                    Button {
                        Task { await state.probeEndpoints(subscription.id) }
                    } label: {
                        HStack {
                            Label(state.isProbingEndpoints ? "测速中…" : "握手测速", systemImage: "antenna.radiowaves.left.and.right")
                            if state.isProbingEndpoints { ProgressView().padding(.leading, 2) }
                        }
                    }
                    .disabled(state.isProbingEndpoints || subscription.endpoints.isEmpty)
                    Button {
                        if let best = state.selectFastestEndpoint(in: subscription.id) {
                            state.banner = "已选最快端点 " + best.display
                            Task { await vpn.restartIfActive(state: state) }
                        } else {
                            state.probeError = "先做一次握手测速，才有延迟数据可选"
                        }
                    } label: {
                        Label("自动优选并切换", systemImage: "wand.and.stars")
                    }
                } header: {
                    InkSectionHeader(title: "维护",
                                     subtitle: "握手测速会用账号私钥向端点发真实 WireGuard 握手包；443 等端口退回 TCP 建连。已连接时建议先断开再测速，未排除的端点可能被隧道捕获而超时。")
                }

                Section {
                    ForEach(subscription.sortedEndpoints) { endpoint in
                        endpointRow(endpoint, subscription: subscription)
                    }
                } header: {
                    InkSectionHeader(title: "端点列表", subtitle: "点一行切换；星标置顶。WG 端口能直接出网，MASQUE 端口只能测延迟")
                }

                Section {
                    Picker("刷新频率", selection: Binding(
                        get: { subscription.refresh },
                        set: { newValue in
                            var updated = subscription
                            updated.refresh = newValue
                            state.updateSubscription(updated)
                        })) {
                        ForEach(SubscriptionRefresh.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    Button(role: .destructive) {
                        state.deleteSubscription(subscription.id)
                    } label: {
                        Label("删除这组订阅", systemImage: "trash")
                    }
                } header: {
                    InkSectionHeader(title: "更多")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .inkScreen()
        .navigationTitle(subscription?.name ?? "端点订阅")
        .navigationBarTitleDisplayMode(.inline)
        .errorAlert($state.probeError)
    }

    private func endpointRow(_ endpoint: WarpEndpoint, subscription: EndpointSubscription) -> some View {
        Button {
            state.selectEndpoint(endpoint.id, in: subscription.id)
            Task { await vpn.restartIfActive(state: state) }
        } label: {
            HStack(spacing: 10) {
                Button {
                    state.togglePin(endpoint.id, in: subscription.id)
                } label: {
                    Image(systemName: subscription.isPinned(endpoint) ? "star.fill" : "star")
                        .font(.system(size: 13))
                        .foregroundColor(subscription.isPinned(endpoint) ? InkTheme.gold : InkTheme.inkSoft)
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(endpoint.display)
                            .font(.subheadline.monospaced())
                            .foregroundColor(InkTheme.ink)
                        InkPill(text: endpoint.transportLabel,
                                tint: endpoint.isWireGuardCapable ? InkTheme.pine : InkTheme.gold)
                    }
                    if !endpoint.note.isEmpty {
                        Text(endpoint.note).font(.caption2).foregroundColor(InkTheme.inkSoft)
                    }
                    if let trend = state.endpointTrends[endpoint.id], trend.count > 1 {
                        Text("趋势 " + trend.suffix(6).map(String.init).joined(separator: " · ") + " ms")
                            .font(.caption2).foregroundColor(InkTheme.inkSoft)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if let result = state.probeResults[endpoint.id] {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(result.label)
                            .font(.caption.monospacedDigit())
                            .foregroundColor(result.isReachable ? InkTheme.pine : InkTheme.cinnabar)
                        Text(result.mode.title).font(.caption2).foregroundColor(InkTheme.inkSoft)
                    }
                }
                if subscription.activeEndpointID == endpoint.id {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(InkTheme.pine)
                }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await state.refreshSubscription(subscriptionID)
    }
}

struct WarpProfileEditorView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    let profile: WarpProfile?

    @State private var name = ""
    @State private var tier: WarpTier = .free
    @State private var privateKey = ""
    @State private var peerPublicKey = ""
    @State private var localV4 = "172.16.0.2/32"
    @State private var localV6 = ""
    @State private var reserved = ""
    @State private var mtu = "1280"
    @State private var endpointHost = "engage.cloudflareclient.com"
    @State private var endpointPort = "2408"
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                TextField("名称", text: $name)
                Picker("等级", selection: $tier) {
                    ForEach(WarpTier.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                Text(tier.note).font(.caption2).foregroundColor(InkTheme.inkSoft)
            } header: {
                InkSectionHeader(title: "账号")
            }

            Section {
                TextField("私钥 PrivateKey", text: $privateKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.footnote, design: .monospaced))
                TextField("对端公钥 Peer PublicKey", text: $peerPublicKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.footnote, design: .monospaced))
                TextField("本地 IPv4（含 /32）", text: $localV4)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("本地 IPv6（可留空）", text: $localV6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("reserved，三个数字用逗号分隔（可留空）", text: $reserved)
                    .keyboardType(.numbersAndPunctuation)
            } header: {
                InkSectionHeader(title: "密钥", subtitle: "WARP 的 reserved 来自注册返回的 client_id 前三字节")
            }

            Section {
                TextField("默认入口地址", text: $endpointHost)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Text("端口")
                    Spacer()
                    TextField("2408", text: $endpointPort)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Text("MTU")
                    Spacer()
                    TextField("1280", text: $mtu)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
                Text("选了端点订阅后，入口会被订阅选中的端点覆盖。")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
            } header: {
                InkSectionHeader(title: "入口")
            }

            Section {
                Button {
                    save(select: true)
                } label: {
                    Label(profile == nil ? "添加账号" : "保存修改", systemImage: "checkmark.circle")
                }
                .disabled(privateKey.trimmingCharacters(in: .whitespaces).isEmpty
                          || peerPublicKey.trimmingCharacters(in: .whitespaces).isEmpty)
                if let profile {
                    Button(role: .destructive) {
                        state.deleteWarpProfile(profile.id)
                        dismiss()
                    } label: {
                        Label("删除账号", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle(profile == nil ? "添加 WARP 账号" : "编辑 WARP 账号")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save(select: profile == nil) }
                    .disabled(privateKey.trimmingCharacters(in: .whitespaces).isEmpty
                              || peerPublicKey.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let profile else { return }
        name = profile.name
        tier = profile.tier
        privateKey = profile.privateKey
        peerPublicKey = profile.peerPublicKey
        localV4 = profile.localV4
        localV6 = profile.localV6
        reserved = profile.reserved.map(String.init).joined(separator: ",")
        mtu = String(profile.mtu)
        endpointHost = profile.endpointHost
        endpointPort = String(profile.endpointPort)
    }

    private func save(select: Bool) {
        let reservedValues = reserved.split(whereSeparator: { $0 == "," || $0 == " " })
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { (0...255).contains($0) }
        var updated = profile ?? WarpProfile(name: "", privateKey: "", peerPublicKey: "")
        updated.tier = tier
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? tier.title + " 账号" : name
        updated.privateKey = privateKey.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.peerPublicKey = peerPublicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.localV4 = localV4.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.localV6 = localV6.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.reserved = reservedValues.count == 3 ? reservedValues : []
        updated.mtu = Int(mtu) ?? 1280
        updated.endpointHost = endpointHost.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.endpointPort = Int(endpointPort) ?? 2408
        if profile == nil {
            state.addWarpProfile(updated, select: select)
        } else {
            state.updateWarpProfile(updated)
        }
        dismiss()
    }
}
