import Foundation

/// The 47 route/date requests of one scan, in the order gowild_fetch.py makes them.
struct ScanPlan: Equatable, Sendable {
    let jobs: [RouteJob]

    static let domestic: [(origin: String, dests: [String])] = [
        ("DFW", ["DEN", "LAS", "MCO", "LGA", "ATL", "PHX", "SAN", "MIA", "ORD", "SLC", "LAX",
                 "BNA", "MSY", "TPA", "RSW", "FLL", "SEA"]),
        ("AUS", ["DEN", "LAS", "MCO", "ATL", "PHX", "ORD"]),
    ]

    static let internationalOffsets = [3, 6, 10]

    static func daily(now: Date) -> ScanPlan {
        let tomorrow = Chicago.day(now, adding: 1)
        var jobs = domestic.flatMap { origin, dests in
            dests.map { RouteJob(origin: origin, dest: $0, date: tomorrow) }
        }
        for origin in Airports.origins {
            for dest in Airports.international {
                for offset in internationalOffsets {
                    jobs.append(RouteJob(origin: origin, dest: dest, date: Chicago.day(now, adding: offset)))
                }
            }
        }
        return ScanPlan(jobs: jobs)
    }
}
