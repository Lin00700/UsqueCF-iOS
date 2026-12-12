import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager
    @Environment(\.dismiss) private var dismiss

    @State private var showClearConfirm = false

    static var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return version + " (" + build + ")"
    }

    var body: some View {
        Form {
            Section {
                Picker("外观", selection: Binding(
                    get: { state.skin },
                    set: { newValue in
                        state.skin = newValue
                        AppEnv.sharedDefaults.set(newValue.rawValue, forKey: "appearance.skin")
                    })) {
                    ForEach(ChineseSkin.allCases) { skin in
                        Label(skin.title, systemImage: skin.symbol).tag(skin)
                    }
                }
                .pickerStyle(.inline)
                Text("宣纸日间用米色纸面，夜墨夜间用墨色底；跟随系统会随深色模式切换。")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
            } header: {
                InkSectionHeader(title: "外观")
            }

            Section {
                Toggle(isOn: $state.onDemand) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("断线自动重连")
                        Text("按需连接规则，换网或掉线后由系统拉起隧道").font(.caption2).foregroundColor(InkTheme.inkSoft)
                    }
                }
                Toggle(isOn: $state.compactLog) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("精简日志（省内存）")
                        Text("扩展只记 warn 级别，适合长期连接").font(.caption2).foregroundColor(InkTheme.inkSoft)
                    }
                }
                Stepper(value: $state.autoIntervalMinutes, in: 1...30) {
                    HStack {
                        Text("自动优选间隔")
                        Spacer()
                        Text("\(state.autoIntervalMinutes) 分钟").foregroundColor(InkTheme.inkSoft)
                    }
                }
                Stepper(value: $state.autoToleranceMilliseconds, in: 0...500, step: 10) {
                    HStack {
                        Text("切换容差")
                        Spacer()
                        Text("\(state.autoToleranceMilliseconds) ms").foregroundColor(InkTheme.inkSoft)
                    }
                }
                Text("容差越大越不容易来回切换节点。")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
            } header: {
                InkSectionHeader(title: "连接")
            }

            Section {
                HStack {
                    Text("节点")
                    Spacer()
                    Text("\(state.nodes.count) 个").foregroundColor(InkTheme.inkSoft)
                }
                HStack {
                    Text("WARP 账号")
                    Spacer()
                    Text("\(state.warpProfiles.count) 个").foregroundColor(InkTheme.inkSoft)
                }
                HStack {
                    Text("端点订阅")
                    Spacer()
                    Text("\(state.subscriptions.count) / 32").foregroundColor(InkTheme.inkSoft)
                }
                HStack {
                    Text("日志占用")
                    Spacer()
                    Text("\(AppLog.sizeBytes() / 1024) KB").foregroundColor(InkTheme.inkSoft)
                }
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label("清空共享日志", systemImage: "trash")
                }
            } header: {
                InkSectionHeader(title: "数据")
            }

            Section {
                HStack {
                    Text("版本")
                    Spacer()
                    Text(Self.versionText).foregroundColor(InkTheme.inkSoft)
                }
                HStack {
                    Text("主 App")
                    Spacer()
                    Text(AppEnv.appBundleID).font(.caption2.monospaced()).foregroundColor(InkTheme.inkSoft)
                }
                HStack {
                    Text("隧道扩展")
                    Spacer()
                    Text(vpn.extensionBundleID ?? AppEnv.tunnelBundleID)
                        .font(.caption2.monospaced()).foregroundColor(InkTheme.inkSoft)
                }
                HStack {
                    Text("App Group")
                    Spacer()
                    Text(AppEnv.appGroup).font(.caption2.monospaced()).foregroundColor(InkTheme.inkSoft)
                }
                HStack {
                    Text("共享容器")
                    Spacer()
                    Text(AppEnv.containerURL == nil ? "不可用（重签时请勾选 App Group）" : "正常")
                        .font(.caption2)
                        .foregroundColor(AppEnv.containerURL == nil ? InkTheme.cinnabar : InkTheme.pine)
                }
                Text("自签说明：用全能签重签前先删除设备上的旧版；主 App、PacketTunnel 与控件三个 target 都要勾上 App Group，且版本号需一致。")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
            } header: {
                InkSectionHeader(title: "关于")
            }

            Section {
                Text("UsqueCF · 云渡")
                    .font(.footnote)
                    .foregroundColor(InkTheme.inkSoft)
                Text("sing-box (Libbox) 内核 + WireGuard/WARP 端点订阅 + 链式代理 + 场景分流。所有配置只留在这台设备上。")
                    .font(.caption2).foregroundColor(InkTheme.inkSoft)
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
        .confirmationDialog("清空共享日志？诊断历史会一起消失。",
                            isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空", role: .destructive) { AppLog.clear() }
            Button("取消", role: .cancel) {}
        }
    }
}
