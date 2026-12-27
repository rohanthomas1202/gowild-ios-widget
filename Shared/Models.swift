import Foundation

/// One route on one date: a single request to Frontier.
struct RouteJob: Hashable, Codable, Sendable {
    let origin: String
    let dest: String
    let date: String

    var isInternational: Bool { Airports.isInternational(dest) }
}

/// One flight that Frontier sells with a GoWild fare.
struct Deal: Hashable, Identifiable, Sendable {
    let origin: String
    let dest: String
    let date: String
    /// The total to pay: $0.01 airfare plus taxes, fees and any peak-day charge.
    let gowildFare: Double
    let seatsRemaining: String?
    let discountDenFare: Double?
    let stops: String?
    let duration: String?
    let depart: String?
    let arrive: String?
    let flight: String?

    var route: RouteJob { RouteJob(origin: origin, dest: dest, date: date) }

    /// Connections can share a first leg, so the arrival and stops are part of the identity.
    var id: String {
        [origin, dest, date, flight, depart, arrive, stops].map { $0 ?? "" }.joined(separator: "|")
    }

    var isNonstop: Bool { stops?.lowercased().hasPrefix("nonstop") ?? false }

    var departure: Date? { Chicago.instant(day: date, clock: depart) }

    /// How much less the Discount Den fare costs on this flight; nil when GoWild is no worse,
    /// or when Frontier gave no cash fare to compare with.
    var cashSaving: Double? {
        guard let discountDenFare, discountDenFare > 0, gowildFare - discountDenFare > 0.005 else { return nil }
        return gowildFare - discountDenFare
    }

    /// GoWild costs more than cash, so this is not a deal.
    var isSkip: Bool { cashSaving != nil }
}

enum RouteStatus: String, Codable, Sendable {
    case ok
    case noFlights = "no_flights"
    case blocked
    case error
    /// The scan stopped before reaching this route.
    case notChecked = "not_checked"

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        self = RouteStatus(rawValue: text) ?? .error
    }
}

/// What Frontier answered for one route.
struct RouteOutcome: Hashable, Sendable {
    let route: RouteJob
    let status: RouteStatus
    var httpStatus: Int?
    var goWildCount = 0
    var checkedAt: Date?

    enum Group { case hasGoWild, noGoWild, unknown }

    /// Only a page that listed flights says anything about GoWild. An empty page may be
    /// throttling, so it counts as unknown and never as sold out.
    var group: Group {
        guard status == .ok else { return .unknown }
        return goWildCount > 0 ? .hasGoWild : .noGoWild
    }
}

/// The result of a scan, and the content of deals.json.
///
/// The JSON has the same shape as the output of reference/gowild_fetch.py, so one decoder
/// reads both. The copy this app writes leaves out each route's full flight list.
struct DealSnapshot: Equatable, Sendable {
    var fetchedAt: Date
    var deals: [Deal]
    var routes: [RouteOutcome]

    var answeredCount: Int { routes.filter { $0.status == .ok }.count }

    /// The day the domestic fares are for.
    var domesticDate: String? { dates(international: false).last }

    /// The international dates that were sampled.
    var internationalDates: [String] { dates(international: true) }

    private func dates(international: Bool) -> [String] {
        let all = routes.map(\.route) + deals.map(\.route)
        return Set(all.filter { $0.isInternational == international }.map(\.date)).sorted()
    }

    func routes(in group: RouteOutcome.Group) -> [RouteOutcome] {
        routes.filter { $0.group == group }
    }
}

// MARK: - JSON

/// A flight as gowild_fetch.py writes it. `gowild_fare` is null for flights without one.
private struct FlightRecord: Codable {
    var origin: String
    var dest: String
    var date: String
    var gowild_fare: Double?
    var gowild_seats_remaining: String?
    var discount_den_fare: Double?
    var stops: String?
    var duration: String?
    var depart: String?
    var arrive: String?
    var flight: FlightNumber?

    init(_ deal: Deal) {
        origin = deal.origin
        dest = deal.dest
        date = deal.date
        gowild_fare = deal.gowildFare
        gowild_seats_remaining = deal.seatsRemaining
        discount_den_fare = deal.discountDenFare
        stops = deal.stops
        duration = deal.duration
        depart = deal.depart
        arrive = deal.arrive
        flight = deal.flight.map(FlightNumber.init)
    }

    var deal: Deal? {
        guard let gowild_fare, gowild_fare > 0 else { return nil }
        return Deal(
            origin: origin, dest: dest, date: date, gowildFare: gowild_fare,
            seatsRemaining: gowild_seats_remaining, discountDenFare: discount_den_fare,
            stops: stops, duration: duration, depart: depart, arrive: arrive, flight: flight?.text)
    }
}

/// Frontier's flight number is a JSON number today; text is accepted too.
private struct FlightNumber: Codable {
    let text: String

    init(_ text: String) { self.text = text }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let number = try? value.decode(Int.self) {
            text = String(number)
        } else {
            text = try value.decode(String.self)
        }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        if let number = Int(text) { try value.encode(number) } else { try value.encode(text) }
    }
}

private struct RouteRecord: Codable {
    var origin: String
    var dest: String
    var date: String
    var status: RouteStatus
    var http_status: Int?
    var flights: [FlightRecord]?
    var gowild_count: Int?
    var checked_at: String?
}

extension DealSnapshot: Codable {
    private enum CodingKeys: String, CodingKey {
        case fetched_at, routes_checked, deals, results
    }

    init(from decoder: Decoder) throws {
        let json = try decoder.container(keyedBy: CodingKeys.self)
        let stamp = try json.decode(String.self, forKey: .fetched_at)
        guard let fetchedAt = Timestamp.date(from: stamp) else {
            throw DecodingError.dataCorruptedError(
                forKey: .fetched_at, in: json, debugDescription: "Unreadable time: \(stamp)")
        }
        let records = try json.decodeIfPresent([RouteRecord].self, forKey: .results) ?? []
        let listed = try json.decode([FlightRecord].self, forKey: .deals).compactMap(\.deal)
        let nested = records.flatMap { $0.flights ?? [] }.compactMap(\.deal)

        var seen = Set<String>()
        self.fetchedAt = fetchedAt
        deals = DealRanking.ranked((listed + nested).filter { seen.insert($0.id).inserted })
        routes = records.map { record in
            RouteOutcome(
                route: RouteJob(origin: record.origin, dest: record.dest, date: record.date),
                status: record.status,
                httpStatus: record.http_status,
                goWildCount: record.gowild_count ?? (record.flights ?? []).compactMap(\.deal).count,
                checkedAt: record.checked_at.flatMap(Timestamp.date(from:)))
        }
    }

    func encode(to encoder: Encoder) throws {
        var json = encoder.container(keyedBy: CodingKeys.self)
        try json.encode(Timestamp.string(from: fetchedAt), forKey: .fetched_at)
        try json.encode(routes.count, forKey: .routes_checked)
        try json.encode(deals.map(FlightRecord.init), forKey: .deals)
        try json.encode(routes.map { outcome in
            RouteRecord(
                origin: outcome.route.origin, dest: outcome.route.dest, date: outcome.route.date,
                status: outcome.status, http_status: outcome.httpStatus,
                gowild_count: outcome.goWildCount,
                checked_at: outcome.checkedAt.map(Timestamp.string(from:)))
        }, forKey: .results)
    }
}

/// Python's `%Y-%m-%dT%H:%M:%S%z`, for example 2026-12-27T06:09:25+0000.
enum Timestamp {
    static func date(from text: String) -> Date? {
        for format in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ssXXXXX"] {
            if let date = formatter(format).date(from: text) { return date }
        }
        return nil
    }

    static func string(from date: Date) -> String {
        formatter("yyyy-MM-dd'T'HH:mm:ssZ").string(from: date)
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = format
        return formatter
    }
}
