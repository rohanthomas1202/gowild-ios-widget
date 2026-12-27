import XCTest

/// Files from Tests/Fixtures, plus reference/sample_latest_gowild.json.
enum Fixture {
    private final class Token {}

    static func data(_ name: String) throws -> Data {
        let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
        let url = try XCTUnwrap(Bundle(for: Token.self).url(forResource: parts[0], withExtension: parts[1]), name)
        return try Data(contentsOf: url)
    }

    static func text(_ name: String) throws -> String { String(decoding: try data(name), as: UTF8.self) }

    static func sample() throws -> DealSnapshot {
        try JSONDecoder().decode(DealSnapshot.self, from: data("sample_latest_gowild.json"))
    }
}

func chicago(_ day: String, _ clock: String) -> Date { Chicago.instant(day: day, clock: clock)! }

func deal(
    _ fare: Double, _ origin: String = "DFW", _ dest: String = "ATL", on date: String = "2026-12-28",
    cash: Double? = nil, stops: String = "Nonstop", depart: String = "3:33 PM", flight: String = "1"
) -> Deal {
    Deal(origin: origin, dest: dest, date: date, gowildFare: fare, seatsRemaining: nil, discountDenFare: cash,
         stops: stops, duration: nil, depart: depart, arrive: nil, flight: flight)
}

/// A snapshot with one route per status, all for the same day.
func snapshot(
    fetchedAt: Date, date: String = "2026-12-28", deals: [Deal] = [], statuses: [RouteStatus] = []
) -> DealSnapshot {
    let routes = zip(ScanPlan.domestic[0].dests, statuses).map {
        RouteOutcome(route: RouteJob(origin: "DFW", dest: $0, date: date), status: $1, checkedAt: fetchedAt)
    }
    return DealSnapshot(fetchedAt: fetchedAt, deals: deals, routes: routes)
}
