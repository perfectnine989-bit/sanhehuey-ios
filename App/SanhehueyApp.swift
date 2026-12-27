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
                .task { await LegacyActivityCleanup.endAll() }
                .onChange(of: scenePhase) { _, phase in
                    // Only resume a login explicitly started by the user.
                    if phase == .active { site.resumeLoginCheck() }
                }
        }
    }
}
