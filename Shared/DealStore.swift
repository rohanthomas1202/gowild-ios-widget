import Foundation

/// The files the app and the widget share.
struct DealStore: Sendable {
    let directory: URL

    /// The App Group container. Without one (the group isn't set up in Signing yet) the app
    /// still works from its own folder, but the widget can't see the deals.
    static let shared = DealStore(directory: AppGroup.container ?? URL.applicationSupportDirectory)

    private var file: URL { directory.appending(path: "deals.json") }

    func load() -> DealSnapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(DealSnapshot.self, from: data)
    }

    /// Atomic, so the widget never reads a half-written file.
    func save(_ snapshot: DealSnapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
    }

    /// Saves a finished scan unless the cached one is better. Returns whether it was saved.
    func adopt(_ scan: DealSnapshot) throws -> Bool {
        guard ScanPolicy.shouldReplace(load(), with: scan) else { return false }
        try save(scan)
        return true
    }

    var checkpoint: ScanCheckpoint {
        ScanCheckpoint(file: directory.appending(path: "scan-in-progress.json"))
    }
}

/// The routes an unfinished scan has already checked. A scan takes minutes and iOS suspends
/// apps within seconds, so without this every interruption would start over from route 1.
struct ScanCheckpoint: Sendable {
    let file: URL

    /// Prices older than this are checked again.
    static let lifetime: TimeInterval = 2 * 3600

    func load(for plan: ScanPlan, now: Date) -> DealSnapshot? {
        guard let data = try? Data(contentsOf: file),
              var saved = try? JSONDecoder().decode(DealSnapshot.self, from: data) else { return nil }
        let planned = Set(plan.jobs)
        saved.routes.removeAll { outcome in
            guard let checkedAt = outcome.checkedAt else { return true }
            return !planned.contains(outcome.route) || outcome.status == .error
                || now.timeIntervalSince(checkedAt) > Self.lifetime
        }
        let kept = Set(saved.routes.map(\.route))
        saved.deals.removeAll { !kept.contains($0.route) }
        return saved.routes.isEmpty ? nil : saved
    }

    func save(_ scan: DealSnapshot) {
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(scan).write(to: file, options: .atomic)
    }

    func clear() {
        try? FileManager.default.removeItem(at: file)
    }
}

enum AppGroup {
    /// Set once in Config/Signing.xcconfig and passed on through each target's Info.plist.
    static let identifier = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String

    static let container = identifier.flatMap {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
    }
}
