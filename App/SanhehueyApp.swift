import SwiftUI
import NetworkExtension

@main
struct SanhehueyApp: App {
    @StateObject private var vpn = VPNManager.shared
    @StateObject private var site = SiteSession()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(vpn)
                .environmentObject(site)
                .preferredColorScheme(.dark)
                // В режиме «Без сервера» сами к сайту не обращаемся (он на том же сервере).
                .task {
                    await LegacyActivityCleanup.endAll()
                    if vpn.mode != .direct { await site.refresh() }
                }
                .onReceive(NotificationCenter.default.publisher(for: .siteNetworkChanged)) { _ in
                    guard scenePhase == .active, vpn.mode != .direct else { return }
                    Task { await site.refresh(networkChanged: true) }
                }
                .onChange(of: vpn.routeState) { _, value in
                    guard vpn.mode != .direct, value.hasPrefix("cdn-") || value.hasPrefix("fi-") || value == "backup" else { return }
                    Task {
                        await SiteRoutes.shared.tunnelReady()
                        await site.refresh(networkChanged: true)
                    }
                }
                .onChange(of: vpn.status) { _, value in
                    if value == .connected && vpn.mode != .direct { Task { await site.refresh(networkChanged: true) } }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        site.resumeLoginCheck()
                        if vpn.mode != .direct { Task { await site.refresh() } }
                    }
                }
        }
    }
}
