import BackgroundTasks
import Foundation

/// Best effort. iOS decides whether and when this runs, and gives it about 30 seconds. That is
/// plenty for a remote deals.json but only a handful of routes of a phone scan, so a phone scan
/// saves its progress and picks it up the next time it runs or the app is opened.
enum BackgroundRefresh {
    /// Matches BGTaskSchedulerPermittedIdentifiers in Config/App-Info.plist.
    static let identifier = (Bundle.main.bundleIdentifier ?? "") + ".refresh"

    static func schedule(snapshot: DealSnapshot?, now: Date = Date()) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = snapshot?.coversTomorrow(at: now) == true
            ? Chicago.nextMidnight(after: now).addingTimeInterval(120)
            : now.addingTimeInterval(20 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
