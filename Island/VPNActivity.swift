import ActivityKit
import Foundation

// Migration only: dismiss activities started by older releases.
struct VPNActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: Int
        var since: Date?
        var mode: String
    }
}

@MainActor
enum LegacyActivityCleanup {
    static func endAll() async {
        for activity in Activity<VPNActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
