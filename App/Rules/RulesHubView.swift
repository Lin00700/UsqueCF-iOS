import SwiftUI

struct RulesHubView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { state.draft.globalProxy },
                                     set: { newValue in
                                         state.draft.globalProxy = newValue
                                         Task { await vpn.restartIfActive(state: state) }
                                     })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("全局代理").foregroundColor(InkTheme.ink)
                        Text("所有流量都走代理，不做国内直连").font(.caption2).foregroundColor(InkTheme.inkSoft)
                    }
                }
                Toggle(isOn: Binding(get: { state.draft.bypassCN },
                                     set: { newValue in
                                         state.draft.bypassCN = newValue
                                         Task { await vpn.restartIfActive(state: state) }
                                     })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("国内直连").foregroundColor(InkTheme.ink)
                        Text("常见国内域名绕过代理，省流量省延迟").font(.caption2).foregroundColor(InkTheme.inkSoft)
                    }
                }
                Toggle(isOn: Binding(get: { state.draft.adBlock },
                                     set: { newValue in
                                         state.draft.adBlock = newValue
                                         Task { await vpn.restartIfActive(state: state) }
                                     })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("广告 / 追踪拦截").foregroundColor(InkTheme.ink)
                        Text("内置 \(AdBlockList.suffixes.count) 条域名走 REJECT").font(.caption2).foregroundColor(InkTheme.inkSoft)
                    }
                }
            } header: {
                InkSectionHeader(title: "快速开关", subtitle: "改动后已连接会自动重启隧道")
            }

            Section {
                NavigationLink {
                    ScenesView()
                } label: {
                    hubRow("场景", detail: state.activeScene?.name ?? "\(ScenePreset.allCases.count) 个预设 + \(state.scenes.count) 个自建",
                           symbol: "bookmark")
                }
                NavigationLink {
                    ChainView()
                } label: {
                    hubRow("链式组装", detail: state.draft.chain.enabled
                           ? state.draft.chain.summary(resolveNode: { state.node(id: $0) }, resolveWarp: { state.warp(id: $0) })
                           : "入口 → 落地两跳",
                           symbol: "link")
                }
                NavigationLink {
                    RulesView()
                } label: {
                    hubRow("分流规则", detail: "\(state.draft.rules.filter(\.enabled).count) 条自定义规则", symbol: "arrow.triangle.branch")
                }
                NavigationLink {
                    DNSView()
                } label: {
                    hubRow("加密 DNS", detail: state.draft.dns.summary, symbol: "shield.checkerboard")
                }
            } header: {
                InkSectionHeader(title: "细调")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .inkScreen()
        .navigationTitle("分流")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func hubRow(_ title: String, detail: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundColor(InkTheme.gold).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundColor(InkTheme.ink)
                Text(detail).font(.caption2).foregroundColor(InkTheme.inkSoft).lineLimit(1)
            }
        }
    }
}

struct RulesView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager

    @State private var showAdd = false
    @State private var kind: RoutingRule.Kind = .domainSuffix
    @State private var value = ""
    @State private var target: RoutingRule.Target = .proxy

    var body: some View {
        List {
            Section {
                if state.draft.rules.isEmpty {
                    InkEmpty(title: "还没有自定义规则",
                             detail: "域名后缀 / 关键词 / CIDR → 直连、代理或拦截",
                             symbol: "list.bullet.rectangle")
                }
                ForEach(state.draft.rules) { rule in
                    HStack(spacing: 10) {
                        Image(systemName: rule.target.symbol)
                            .foregroundColor(color(rule.target))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.value).font(.subheadline).foregroundColor(InkTheme.ink)
                            Text(rule.kind.title).font(.caption2).foregroundColor(InkTheme.inkSoft)
                        }
                        Spacer()
                        InkPill(text: rule.target.short, tint: color(rule.target))
                        Toggle("", isOn: Binding(
                            get: { rule.enabled },
                            set: { newValue in
                                if let index = state.draft.rules.firstIndex(where: { $0.id == rule.id }) {
                                    state.draft.rules[index].enabled = newValue
                                }
                            }))
                            .labelsHidden()
                    }
                }
                .onDelete { offsets in
                    state.draft.rules.remove(atOffsets: offsets)
                }
            } header: {
                InkSectionHeader(title: "自定义规则", subtitle: "按列表顺序生效，拦截优先")
            }

            Section {
                NavigationLink {
                    CustomAdView()
                } label: {
                    HStack {
                        Label("自定义拦截清单", systemImage: "shield.slash")
                        Spacer()
                        Text("\(state.customAdDomains.count) 条").font(.caption).foregroundColor(InkTheme.inkSoft)
                    }
                }
                Text("每行一个域名，也支持 AdGuard 的 ||example.com^ 写法。")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
            } header: {
                InkSectionHeader(title: "拦截清单")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .inkScreen()
        .navigationTitle("分流规则")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    kind = .domainSuffix
                    value = ""
                    target = .proxy
                    showAdd = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加规则")
            }
        }
        .sheet(isPresented: $showAdd) {
            addSheet
        }
    }

    private func color(_ target: RoutingRule.Target) -> Color {
        switch target {
        case .direct: return InkTheme.pine
        case .proxy: return InkTheme.azurite
        case .reject: return InkTheme.cinnabar
        }
    }

    private var addSheet: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("规则类型", selection: $kind) {
                        ForEach(RoutingRule.Kind.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    TextField(kind.placeholder, text: $value)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("去向", selection: $target) {
                        ForEach(RoutingRule.Target.allCases) { item in
                            Text(item.title + "（" + item.short + "）").tag(item)
                        }
                    }
                } header: {
                    InkSectionHeader(title: "新规则")
                }
                Section {
                    if !value.isEmpty && !RuleValidator.isValid(kind: kind, value: value) {
                        Text("格式不对：\(kind.placeholder)").font(.caption).foregroundColor(InkTheme.cinnabar)
                    }
                    Text("示例：netflix.com 走代理；doubleclick.net 拦截；1.2.3.0/24 直连。")
                        .font(.caption2).foregroundColor(InkTheme.inkSoft)
                }
            }
            .navigationTitle("添加规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAdd = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        state.draft.rules.append(RoutingRule(kind: kind, value: value, target: target))
                        showAdd = false
                        Task { await vpn.restartIfActive(state: state) }
                    }
                    .disabled(!RuleValidator.isValid(kind: kind, value: value))
                }
            }
        }
    }
}

struct CustomAdView: View {
    @EnvironmentObject private var state: AppState

    @State private var text = ""
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("已解析 \(state.customAdDomains.count) 条；保存后连接时生效。")
                .font(.caption).foregroundColor(InkTheme.inkSoft)
            TextEditor(text: $text)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 12).fill(InkTheme.paper))
            HStack {
                Button("保存清单") {
                    state.customAdText = text
                    state.applyCustomAdText()
                }
                .buttonStyle(.borderedProminent)
                .tint(InkTheme.cinnabar)
                Button("清空") {
                    text = ""
                    state.customAdText = ""
                    state.applyCustomAdText()
                }
                .buttonStyle(.bordered)
            }
            Spacer()
        }
        .padding(16)
        .inkScreen()
        .navigationTitle("自定义拦截清单")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            text = state.customAdText
        }
    }
}
