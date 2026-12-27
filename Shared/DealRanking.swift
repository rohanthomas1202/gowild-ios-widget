import Foundation

enum DealRanking {
    /// Fares within this many dollars of the cheapest in a group count as a similar price.
    static let similarPrice = 5.0

    /// Cheapest first. Among similar prices nonstops come first, then price, then departure time.
    ///
    /// Similarity is measured from the cheapest fare of each group rather than pairwise,
    /// because "within $5 of each other" on its own is not a consistent sort order.
    static func ranked(_ deals: [Deal]) -> [Deal] {
        var ranked: [Deal] = []
        var group: [Deal] = []
        for deal in deals.sorted(by: { $0.gowildFare < $1.gowildFare }) {
            if let cheapest = group.first, deal.gowildFare - cheapest.gowildFare > similarPrice {
                ranked += group.sorted(by: precedes)
                group = []
            }
            group.append(deal)
        }
        return ranked + group.sorted(by: precedes)
    }

    private static func precedes(_ a: Deal, _ b: Deal) -> Bool {
        if a.isNonstop != b.isNonstop { return a.isNonstop }
        if a.gowildFare != b.gowildFare { return a.gowildFare < b.gowildFare }
        let (aDeparts, bDeparts) = (a.departure ?? .distantFuture, b.departure ?? .distantFuture)
        if aDeparts != bDeparts { return aDeparts < bDeparts }
        return a.id < b.id
    }
}

struct DealFilter: Equatable, Sendable {
    enum Origin: String, CaseIterable, Sendable {
        case both, DFW, AUS
    }

    var origin = Origin.both
    var nonstopOnly = false
    /// nil means any price.
    var maxPrice: Double?

    var isActive: Bool { self != DealFilter() }

    func matches(_ deal: Deal) -> Bool {
        (origin == .both || deal.origin == origin.rawValue)
            && (!nonstopOnly || deal.isNonstop)
            && (maxPrice.map { deal.gowildFare <= $0 } ?? true)
    }
}

/// What the app and the widget show from a snapshot at one moment: filters applied,
/// flights that have already left removed, and skips kept apart from deals.
struct DealBoard: Sendable {
    struct Section: Sendable {
        var deals: [Deal] = []
        var skips: [Deal] = []
        /// Why there are no deals. nil when there are some.
        var emptyReason: EmptyReason?
    }

    enum EmptyReason: Sendable {
        case notScanned, noFares, departed, filteredOut, onlySkips
    }

    let domestic: Section
    let international: Section

    init(snapshot: DealSnapshot?, filter: DealFilter, now: Date) {
        func section(international: Bool) -> Section {
            guard let snapshot else { return Section(emptyReason: .notScanned) }
            let all = snapshot.deals.filter { $0.route.isInternational == international }
            let upcoming = all.filter { deal in
                if let departure = deal.departure { return departure > now }
                return deal.date >= Chicago.day(now)
            }
            let matching = upcoming.filter(filter.matches)

            var section = Section(
                deals: DealRanking.ranked(matching.filter { !$0.isSkip }),
                skips: DealRanking.ranked(matching.filter(\.isSkip)))
            if section.deals.isEmpty {
                section.emptyReason = all.isEmpty ? .noFares
                    : upcoming.isEmpty ? .departed
                    : matching.isEmpty ? .filteredOut
                    : .onlySkips
            }
            return section
        }
        domestic = section(international: false)
        international = section(international: true)
    }

    /// The single best deal across both sections.
    var best: Deal? {
        DealRanking.ranked(domestic.deals + international.deals).first
    }

    /// The best flight of each route and date. The booking link opens a route and date, not a
    /// flight, so on a widget several times for one route would be rows with the same link.
    static func onePerRoute(_ deals: [Deal]) -> [Deal] {
        var seen = Set<RouteJob>()
        return deals.filter { seen.insert($0.route).inserted }
    }
}
