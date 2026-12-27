import Foundation

/// Scans Frontier's public results pages from this phone, one route at a time.
///
/// The pacing is that of reference/gowild_fetch.py: 3 seconds between routes, and one retry
/// after 20 seconds. A block is recorded and left alone; nothing here tries to get past it.
struct FrontierDirectSource: DealSource {
    var client: HTTPClient = URLSessionHTTPClient.frontier()
    /// Where progress is kept, so that an interrupted scan can carry on. nil keeps none.
    var checkpoint: ScanCheckpoint?
    var now: @Sendable () -> Date = { Date() }
    var sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    static let routeDelay: TimeInterval = 3
    static let retryPause: TimeInterval = 20

    /// If none of the first routes gets an answer, Frontier is turning this phone away.
    /// The scan stops there instead of sending dozens more requests.
    static let earlyStopCount = 5

    func fetchDeals(
        plan: ScanPlan, onProgress: @escaping @Sendable (ScanProgress) async -> Void
    ) async throws -> DealSnapshot {
        var scan = checkpoint?.load(for: plan, now: now()) ?? DealSnapshot(fetchedAt: now(), deals: [], routes: [])
        let done = Set(scan.routes.map(\.route))
        let remaining = plan.jobs.filter { !done.contains($0) }

        func report(_ route: RouteJob?, waiting: Bool = false) async {
            await onProgress(ScanProgress(
                current: route, completed: scan.routes.count, total: plan.jobs.count,
                isWaitingToRetry: waiting, partial: scan))
        }

        for (index, route) in remaining.enumerated() {
            if index > 0 { try await sleep(Self.routeDelay) }
            await report(route)

            var result = try await check(route)
            if result.outcome.status != .ok {
                // Python retries empty and blocked pages. Failed requests share that single
                // retry here, because iOS drops the open request when the app is suspended.
                await report(route, waiting: true)
                try await sleep(Self.retryPause)
                let second = try await check(route)
                if second.outcome.status == .ok { result = second }
            }

            scan.routes.append(result.outcome)
            scan.deals = DealRanking.ranked(scan.deals + result.deals)
            // The age of a scan is the age of its oldest price, also when it was resumed.
            scan.fetchedAt = scan.routes.compactMap(\.checkedAt).min() ?? now()
            checkpoint?.save(scan)

            if scan.routes.count >= Self.earlyStopCount, scan.answeredCount == 0 { break }
        }

        let reached = Set(scan.routes.map(\.route))
        scan.routes += plan.jobs.filter { !reached.contains($0) }
            .map { RouteOutcome(route: $0, status: .notChecked) }
        checkpoint?.clear()
        await report(nil)
        return scan
    }

    private func check(_ route: RouteJob) async throws -> (outcome: RouteOutcome, deals: [Deal]) {
        try Task.checkCancellation()
        do {
            let response = try await client.get(BookingLink.url(for: route))
            let page = FlightDataParser.parse(
                html: String(decoding: response.body, as: UTF8.self), httpStatus: response.status, route: route)
            let outcome = RouteOutcome(
                route: route, status: page.status, httpStatus: response.status,
                goWildCount: page.deals.count, checkedAt: now())
            return (outcome, page.deals)
        } catch {
            try Task.checkCancellation()
            if DealSourceError(error) == .offline { throw DealSourceError.offline }
            return (RouteOutcome(route: route, status: .error, checkedAt: now()), [])
        }
    }
}
