import SwiftUI

struct DNSView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager

    private var dns: EncryptedDNS { state.draft.dns }

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(dns.proxyKindTitle).font(.caption).foregroundColor(InkTheme.azurite)
                    Spacer()
                    Text(DNSValidator.shortLabel(dns.proxyServer))
                        .font(.caption.monospaced()).foregroundColor(InkTheme.inkSoft)
                }
                TextField("https:// 或 tls:// 地址", text: Binding(
                    get: { state.draft.dns.proxyServer },
                    set: { state.draft.dns.proxyServer = $0 }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.footnote, design: .monospaced))
                if !DNSValidator.isValid(dns.proxyServer) {
                    Text("格式不对：需要 https:// / tls:// / quic:// 开头").font(.caption2).foregroundColor(InkTheme.cinnabar)
                }
                ForEach(DNSValidator.presets) { preset in
                    Button {
                        state.draft.dns.proxyServer = preset.address
                    } label: {
                        presetRow(preset, selected: preset.address == state.draft.dns.proxyServer)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                InkSectionHeader(title: "代理出口 DNS", subtitle: "匹配代理规则的域名用这套解析，走代理链路")
            }

            Section {
                HStack {
                    Text(dns.directKindTitle).font(.caption).foregroundColor(InkTheme.pine)
                    Spacer()
                    Text(DNSValidator.shortLabel(dns.directServer))
                        .font(.caption.monospaced()).foregroundColor(InkTheme.inkSoft)
                }
                TextField("https:// 或 tls:// 地址", text: Binding(
                    get: { state.draft.dns.directServer },
                    set: { state.draft.dns.directServer = $0 }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.footnote, design: .monospaced))
                if !DNSValidator.isValid(dns.directServer) {
                    Text("格式不对：需要 https:// / tls:// / quic:// 开头").font(.caption2).foregroundColor(InkTheme.cinnabar)
                }
                Text("国内域名与直连规则用这套解析，密码、订阅地址等敏感查询不会绕到境外。")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
                ForEach(DNSValidator.presets) { preset in
                    Button {
                        state.draft.dns.directServer = preset.address
                    } label: {
                        presetRow(preset, selected: preset.address == state.draft.dns.directServer)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                InkSectionHeader(title: "直连 DNS", subtitle: "直连规则与国内域名用这套解析")
            }

            Section {
                TextField("代理侧备用（可留空）", text: Binding(
                    get: { state.draft.dns.proxyBackup },
                    set: { state.draft.dns.proxyBackup = $0 }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.footnote, design: .monospaced))
                TextField("直连侧备用（可留空）", text: Binding(
                    get: { state.draft.dns.directBackup },
                    set: { state.draft.dns.directBackup = $0 }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.footnote, design: .monospaced))
                Toggle("优先 IPv4", isOn: Binding(
                    get: { state.draft.dns.preferIPv4 },
                    set: { state.draft.dns.preferIPv4 = $0 }))
                Toggle("独立 DNS 缓存", isOn: Binding(
                    get: { state.draft.dns.independentCache },
                    set: { state.draft.dns.independentCache = $0 }))
            } header: {
                InkSectionHeader(title: "备用与策略", subtitle: "移动网络下优先 IPv4 更稳")
            }

            Section {
                Button {
                    Task { await vpn.restartIfActive(state: state) }
                } label: {
                    Label("应用并重连", systemImage: "arrow.clockwise")
                }
                Text("连接中的隧道会重启一次，让新的 DNS 生效。")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
            }
        }
        .navigationTitle("加密 DNS")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func presetRow(_ preset: DNSPreset, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .foregroundColor(selected ? InkTheme.pine : InkTheme.inkSoft)
                .font(.system(size: 14))
            VStack(alignment: .leading, spacing: 2) {
                Text(preset.title).font(.footnote).foregroundColor(InkTheme.ink)
                Text(preset.address + " · " + preset.region)
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
                    .lineLimit(1)
            }
            Spacer()
            Text(preset.kindTitle).font(.caption2).foregroundColor(InkTheme.azurite)
        }
        .padding(.vertical, 2)
    }
}
