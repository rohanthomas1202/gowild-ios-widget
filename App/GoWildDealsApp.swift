import SwiftUI
import UserNotifications

@main
struct GoWildDealsApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var scan = ScanController()

    init() {
        UNUserNotificationCenter.current().delegate = ForegroundNotifications.shared
    }

    var body: some Scene {
        WindowGroup {
            HomeView().environment(scan)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: scan.appOpened()
            case .background: scan.appClosed()
            default: break
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await scan.runInBackground()
        }
    }
}
