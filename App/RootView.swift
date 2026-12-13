import SwiftUI

@main
struct UsqueCFApp: App {
    @StateObject private var state = AppState.shared
    @StateObject private var vpn = VPNManager.shared

    var body: some SwiftUI.Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .environmentObject(vpn)
                .preferredColorScheme(state.skin.lockedScheme)
                .onAppear {
                    AppEnv.sharedDefaults.set(state.skin.rawValue, forKey: "appearance.skin")
                }
                .task {
                    await vpn.load()
                    if vpn.status == .connected {
                        VPNTraffic.shared.startMonitoring()
                        ConnectionMonitor.shared.start()
                    }
                    await state.refreshAllDueSubscriptions()
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var vpn: VPNManager
    @State private var tab = 0
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                HomeView()
                    .toolbar { settingsToolbar }
            }
            .tabItem { Label("首页", systemImage: "house") }
            .tag(0)

            NavigationStack {
                NodesView()
                    .toolbar { settingsToolbar }
            }
            .tabItem { Label("节点", systemImage: "point.3.connected.trianglepath.dotted") }
            .tag(1)

            NavigationStack {
                EndpointsView()
                    .toolbar { settingsToolbar }
            }
            .tabItem { Label("端点", systemImage: "cloud") }
            .tag(2)

            NavigationStack {
                RulesHubView()
                    .toolbar { settingsToolbar }
            }
            .tabItem { Label("分流", systemImage: "arrow.triangle.branch") }
            .tag(3)

            NavigationStack {
                DiagnosticsView()
                    .toolbar { settingsToolbar }
            }
            .tabItem { Label("诊断", systemImage: "waveform.path.ecg") }
            .tag(4)
        }
        .tint(InkTheme.cinnabar)
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView() }
        }
        .onAppear { AppEnv.sharedDefaults.set(state.skin.rawValue, forKey: "appearance.skin") }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                Task { await state.refreshAllDueSubscriptions() }
            }
        }
        .onChange(of: state.skin) { newValue in
            AppEnv.sharedDefaults.set(newValue.rawValue, forKey: "appearance.skin")
        }
    }

    @ToolbarContentBuilder
    private var settingsToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("设置")
        }
    }
}
