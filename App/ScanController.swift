import Observation
import UIKit
import WidgetKit

/// Runs scans and holds what the app shows. The cache and the widget only ever get finished
/// scans; partial results stay in the app.
@MainActor @Observable
final class ScanController {
    /// The last good scan, as the widget sees it.
    private(set) var cached: DealSnapshot?
    /// Results of a scan that is running, or that was stopped before the end.
    private(set) var partial: DealSnapshot?
    /// nil when no scan is running.
    private(set) var progress: ScanProgress?
    /// What went wrong with the last scan, in plain language.
    private(set) var notice: String?

    var filter: DealFilter {
        didSet { settings.filter = filter }
    }

    @ObservationIgnored let settings = SharedSettings.shared
    @ObservationIgnored private let store = DealStore.shared
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var extraTime = UIBackgroundTaskIdentifier.invalid

    init() {
        filter = SharedSettings.shared.filter
        cached = DealStore.shared.load()
    }

    var isScanning: Bool { progress != nil }

    /// What to list: the cache, with partial results on top once there are some.
    var shown: DealSnapshot? {
        guard let partial, partial.answeredCount > 0 else { return cached }
        return cached?.overlaid(with: partial, plan: .daily(now: Date())) ?? partial
    }

    // MARK: Starting and stopping

    func appOpened() {
        endExtraTime()
        // The widget may have downloaded a newer remote file.
        if !isScanning { cached = store.load() ?? cached }
        guard settings.scansOnLaunch else { return }
        if settings.remoteSource != nil || needsPhoneScan { refresh() }
    }

    func appClosed() {
        BackgroundRefresh.schedule(snapshot: cached)
        guard isScanning, extraTime == .invalid else { return }
        // iOS allows a little more time, enough for a scan to survive a quick look at another app.
        extraTime = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.endExtraTime() }
        }
    }

    private func endExtraTime() {
        guard extraTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(extraTime)
        extraTime = .invalid
    }

    private var needsPhoneScan: Bool {
        ScanPolicy.shouldScanOnOpen(cached: cached, lastScanEnded: settings.lastScanEnded, now: Date())
    }

    /// Uses the remote file if there is one, and scans Frontier from this phone otherwise.
    func refresh() {
        if let remote = settings.remoteSource { start(remote) } else { scanFromPhone() }
    }

    func scanFromPhone() {
        start(FrontierDirectSource(checkpoint: store.checkpoint))
    }

    func cancel() { task?.cancel() }

    private func start(_ source: some DealSource) {
        guard !isScanning else { return }
        task = Task { await run(source) }
    }

    func runInBackground() async {
        BackgroundRefresh.schedule(snapshot: cached)
        if isScanning {
            // A scan was suspended along with the app. Staying awake lets it continue; a second
            // one next to it would double the pace.
            try? await Task.sleep(for: .seconds(25))
        } else if let remote = settings.remoteSource {
            await run(remote, inBackground: true)
        } else if needsPhoneScan {
            await run(FrontierDirectSource(checkpoint: store.checkpoint), inBackground: true)
        }
        // Again, because the next useful time is midnight if this run got tomorrow's deals.
        BackgroundRefresh.schedule(snapshot: cached)
    }

    // MARK: One scan

    private func run(_ source: some DealSource, inBackground: Bool = false) async {
        let plan = ScanPlan.daily(now: Date())
        let isPhoneScan = source is FrontierDirectSource
        partial = nil
        notice = nil
        progress = ScanProgress(
            completed: 0, total: isPhoneScan ? plan.jobs.count : 1,
            partial: DealSnapshot(fetchedAt: Date(), deals: [], routes: []))
        // A phone scan takes longer than the auto-lock, and stops when the phone locks.
        UIApplication.shared.isIdleTimerDisabled = isPhoneScan && !inBackground
        defer {
            progress = nil
            UIApplication.shared.isIdleTimerDisabled = false
            endExtraTime()
        }

        do {
            let scan = try await source.fetchDeals(plan: plan) { [weak self] in await self?.show($0) }
            if isPhoneScan { settings.lastScanEnded = Date() }
            await finish(scan, isPhoneScan: isPhoneScan)
        } catch is CancellationError {
            if inBackground {
                // iOS ended it. The cache stays as it is, and the next scan resumes this one.
                partial = nil
            } else {
                settings.lastScanEnded = Date()
                if partial?.answeredCount == 0 { partial = nil }
                notice = "Scan stopped after \(progress?.completed ?? 0) of \(plan.jobs.count) routes. "
                    + "The widget keeps the last full scan. Scan again within 2 hours to pick up where this one stopped."
            }
        } catch {
            let error = DealSourceError(error)
            if isPhoneScan, error != .offline { settings.lastScanEnded = Date() }
            partial = nil
            notice = "\(error.message) \(fallbackText)"
        }
    }

    private func show(_ update: ScanProgress) {
        progress = update
        partial = update.partial
    }

    private func finish(_ scan: DealSnapshot, isPhoneScan: Bool) async {
        partial = nil
        do {
            if try store.adopt(scan) {
                cached = scan
                reloadWidgets()
                await DealNotifier.announce(scan, settings: settings)
                return
            }
        } catch {
            cached = scan
            notice = "The deals couldn't be saved for the widget: \(error.localizedDescription)"
            return
        }

        // The remote file hasn't changed since last time.
        if !isPhoneScan, let cached, scan.fetchedAt <= cached.fetchedAt { return }
        if scan.answeredCount > 0 {
            notice = "Frontier answered only \(scan.answeredCount) of \(scan.routes.count) routes. \(fallbackText)"
        } else if scan.routes.contains(where: { $0.status == .blocked }) {
            notice = "Frontier blocked the scan. \(fallbackText) Blocked doesn't mean sold out."
        } else {
            notice = "Frontier returned no flights, which can mean throttling. \(fallbackText)"
        }
    }

    private var fallbackText: String {
        guard let cached else { return "There is no earlier scan to show." }
        return "Showing deals from \(DisplayText.time(cached.fetchedAt, now: Date()))."
    }

    func reloadWidgets() { WidgetCenter.shared.reloadAllTimelines() }
}
