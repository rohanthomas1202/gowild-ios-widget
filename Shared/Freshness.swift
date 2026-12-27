import Foundation

extension DealSnapshot {
    static let staleAfter: TimeInterval = 26 * 3600

    var staleAt: Date { fetchedAt.addingTimeInterval(Self.staleAfter) }

    func isStale(at now: Date) -> Bool { now >= staleAt }

    /// Whether the domestic fares are for tomorrow, the day GoWild now sells.
    func coversTomorrow(at now: Date) -> Bool { domesticDate == Chicago.day(now, adding: 1) }
}

enum ScanPolicy {
    /// Whether a finished scan should replace the cached one. A scan without a single answer
    /// never does, and neither does an older one. A scan that got less than half the answers of
    /// a cache for the same day was mostly blocked, so the cache stays then too.
    static func shouldReplace(_ cached: DealSnapshot?, with scan: DealSnapshot) -> Bool {
        guard scan.answeredCount > 0 else { return false }
        guard let cached else { return true }
        guard scan.fetchedAt >= cached.fetchedAt else { return false }
        return cached.domesticDate != scan.domesticDate || scan.answeredCount * 2 >= cached.answeredCount
    }

    static let minimumGap: TimeInterval = 3600

    /// Whether opening the app should start a scan of Frontier. Not when the deals are recent,
    /// and not right after a scan that was blocked or cancelled. A new day always qualifies.
    static func shouldScanOnOpen(cached: DealSnapshot?, lastScanEnded: Date?, now: Date) -> Bool {
        func isRecent(_ date: Date?) -> Bool {
            guard let date else { return false }
            return now.timeIntervalSince(date) < minimumGap && Chicago.day(date) == Chicago.day(now)
        }
        return !isRecent(cached?.fetchedAt) && !isRecent(lastScanEnded)
    }
}

extension DealSnapshot {
    /// This snapshot with the routes that a running scan has already checked replaced, for
    /// showing results as they arrive. Routes that aren't part of today's plan are dropped.
    func overlaid(with partial: DealSnapshot, plan: ScanPlan) -> DealSnapshot {
        let checked = Set(partial.routes.map(\.route))
        let waiting = Set(plan.jobs).subtracting(checked)
        return DealSnapshot(
            fetchedAt: partial.fetchedAt,
            deals: DealRanking.ranked(partial.deals + deals.filter { waiting.contains($0.route) }),
            routes: partial.routes + routes.filter { waiting.contains($0.route) })
    }
}

/// Which deals are worth a notification.
enum DealAlert {
    static let domesticLimit = 30.0
    static let internationalLimit = 100.0

    static func deals(in snapshot: DealSnapshot, now: Date) -> [Deal] {
        let board = DealBoard(snapshot: snapshot, filter: DealFilter(), now: now)
        return board.domestic.deals.filter { $0.isNonstop && $0.gowildFare < domesticLimit }
            + board.international.deals.filter { $0.gowildFare < internationalLimit }
    }
}

/// When the widget changes, worked out ahead of time. WidgetKit may skip or delay a reload,
/// but it does switch between entries on time, so the stale state is always one of them.
enum WidgetSchedule {
    static let maxEntries = 24

    static func entryDates(snapshot: DealSnapshot?, filter: DealFilter, now: Date) -> [Date] {
        guard let snapshot else { return [now] }
        let fixed = [Chicago.nextMidnight(after: now), snapshot.staleAt]
        var dates = [now]
        while dates.count < maxEntries, let current = dates.last {
            // A shown flight leaving is a change too: the next deal takes its row.
            let board = DealBoard(snapshot: snapshot, filter: filter, now: current)
            let shown = DealBoard.onePerRoute(board.domestic.deals).prefix(4)
                + DealBoard.onePerRoute(board.international.deals).prefix(2)
            guard let next = (fixed + shown.compactMap(\.departure)).filter({ $0 > current }).min() else { break }
            dates.append(next)
        }
        return dates
    }

    /// Just after midnight in Chicago, when the next day's domestic window opens. With a remote
    /// file that isn't out for tomorrow yet, sooner, because that scan runs after midnight.
    static func nextReload(snapshot: DealSnapshot?, usesRemote: Bool, now: Date) -> Date {
        let afterMidnight = Chicago.nextMidnight(after: now).addingTimeInterval(120)
        guard usesRemote, snapshot?.coversTomorrow(at: now) != true else { return afterMidnight }
        return min(afterMidnight, now.addingTimeInterval(45 * 60))
    }
}
