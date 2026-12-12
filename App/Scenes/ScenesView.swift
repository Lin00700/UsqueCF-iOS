import SwiftUI

struct ScenesView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager

    @State private var showSave = false
    @State private var sceneName = ""

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                InkSectionHeader(title: "预设场景", subtitle: "点一下即切换节点、链路、规则与 DNS 组合")
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(ScenePreset.allCases) { preset in
                        Button {
                            state.apply(preset: preset)
                            Task { await vpn.restartIfActive(state: state) }
                        } label: {
                            presetCard(preset)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack {
                    InkSectionHeader(title: "我的场景")
                    Spacer()
                    Button {
                        sceneName = ""
                        showSave = true
                    } label: {
                        Label("保存当前", systemImage: "square.and.arrow.down")
                            .font(.caption)
                    }
                }

                if state.scenes.isEmpty {
                    InkEmpty(title: "还没有保存的场景", detail: "调好节点、链路与规则后可以存成场景，一键切换", symbol: "bookmark")
                } else {
                    VStack(spacing: 10) {
                        ForEach(state.scenes) { scene in
                            sceneRow(scene)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("当前配置：\(state.draft.name) · \(state.draft.modeTitle)")
                        .font(.caption).foregroundColor(InkTheme.inkSoft)
                    Text("代理 \(state.draft.bypassCN ? "国内直连" : "全量") · \(state.draft.adBlock ? "广告拦截开" : "广告拦截关") · \(state.draft.dns.summary)")
                        .font(.caption2).foregroundColor(InkTheme.inkSoft)
                }
                .padding(.top, 4)
            }
            .padding(16)
        }
        .inkScreen()
        .navigationTitle("场景")
        .navigationBarTitleDisplayMode(.inline)
        .alert("保存为场景", isPresented: $showSave) {
            TextField("场景名称", text: $sceneName)
            Button("保存") {
                state.saveCurrentAsScene(named: sceneName)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会把当前的节点、链路、规则与 DNS 一起存下来")
        }
    }

    private func presetCard(_ preset: ScenePreset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: preset.symbol)
                    .font(.system(size: 18, weight: .light))
                    .foregroundColor(tint(preset))
                Spacer()
                if state.draft.preset == preset {
                    InkPill(text: "当前", tint: tint(preset))
                }
            }
            Text(preset.title).font(.subheadline.weight(.medium)).foregroundColor(InkTheme.ink)
            Text(preset.detail)
                .font(.caption2).foregroundColor(InkTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .inkCard(padding: 12)
    }

    private func tint(_ preset: ScenePreset) -> Color {
        switch preset.tint {
        case "pine": return InkTheme.pine
        case "azurite": return InkTheme.azurite
        case "gold": return InkTheme.gold
        default: return InkTheme.cinnabar
        }
    }

    private func sceneRow(_ scene: Scene) -> some View {
        HStack(spacing: 12) {
            Image(systemName: scene.symbol).foregroundColor(InkTheme.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(scene.name).font(.subheadline).foregroundColor(InkTheme.ink)
                Text(scene.modeTitle + " · " + scene.dns.summary)
                    .font(.caption2).foregroundColor(InkTheme.inkSoft).lineLimit(1)
            }
            Spacer()
            Button {
                state.apply(scene: scene)
                Task { await vpn.restartIfActive(state: state) }
            } label: {
                Text(state.activeSceneID == scene.id ? "已应用" : "应用")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(InkTheme.pine.opacity(0.15)))
                    .foregroundColor(InkTheme.pine)
            }
            .buttonStyle(.plain)
            Menu {
                Button("用当前配置更新此场景") { state.updateSceneFromDraft(scene.id) }
                Button("删除场景", role: .destructive) { state.deleteScene(scene.id) }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundColor(InkTheme.inkSoft)
            }
        }
        .inkCard(padding: 12)
    }
}
