import Foundation

/// Wording shared by the app, the widget and notifications.
enum DisplayText {
    /// The app is in English, like the clock times that Frontier supplies.
    private static let locale = Locale(identifier: "en_US")

    /// "Mon, Dec 28"
    static func day(_ day: String) -> String {
        format(day, .init(locale: locale, timeZone: Chicago.timeZone).weekday(.abbreviated).month(.abbreviated).day())
    }

    /// "Dec 28"
    static func shortDay(_ day: String) -> String {
        format(day, .init(locale: locale, timeZone: Chicago.timeZone).month(.abbreviated).day())
    }

    private static func format(_ day: String, _ style: Date.FormatStyle) -> String {
        Chicago.instant(day: day, clock: "12:00 PM")?.formatted(style) ?? day
    }

    /// "Tomorrow" or "Today" while that is true; otherwise the date itself.
    static func relativeDay(_ day: String, now: Date) -> String {
        if day == Chicago.day(now, adding: 1) { return "Tomorrow" }
        if day == Chicago.day(now) { return "Today" }
        return self.day(day)
    }

    /// "$98.99", or "$95" for a whole amount.
    static func price(_ amount: Double) -> String {
        amount.rounded() == amount ? String(format: "$%.0f", amount) : String(format: "$%.2f", amount)
    }

    /// "Dec 30, Jan 2, and Jan 6"
    static func dayList(_ days: [String]) -> String {
        days.map(shortDay).formatted(.list(type: .and).locale(locale))
    }

    /// "$99"
    static func roundedPrice(_ amount: Double) -> String { String(format: "$%.0f", amount) }

    /// "12:06 AM", with the weekday in front if that wasn't today.
    static func time(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(locale: locale, timeZone: calendar.timeZone).hour().minute()
        if !calendar.isDate(date, inSameDayAs: now) {
            style = now.timeIntervalSince(date) < 6 * 86_400
                ? style.weekday(.abbreviated) : style.month(.abbreviated).day()
        }
        return date.formatted(style)
    }

    /// "Updated 12:06 AM", or "Stale · Sat 12:06 AM" once the scan is too old to rely on.
    static func freshness(_ snapshot: DealSnapshot, now: Date) -> String {
        (snapshot.isStale(at: now) ? "Stale · " : "Updated ") + time(snapshot.fetchedAt, now: now)
    }
}

extension DealBoard.EmptyReason {
    var message: String {
        switch self {
        case .notScanned: "No scan yet. Open the app to check Frontier."
        case .noFares: "No GoWild fares found."
        case .departed: "The flights in this scan have left. Scan again for new ones."
        case .filteredOut: "No deals match your filters."
        case .onlySkips: "No deals: every GoWild fare here costs more than cash."
        }
    }
}

extension RouteOutcome {
    /// Why a route is unknown.
    var unknownReason: String {
        switch status {
        case .blocked where httpStatus == 200: "Page without flights, treated as blocked"
        case .blocked: "Blocked by Frontier"
        case .noFlights: "Empty page, possibly throttled"
        case .error: "Request failed"
        case .notChecked, .ok: "Not checked"
        }
    }
}

extension Deal {
    /// "3:33 PM – 6:55 PM", with "+1" when it lands the next day.
    var timesText: String? {
        guard let depart else { return nil }
        guard let arrive else { return depart }
        return "\(depart) – \(arrive)" + (daysLater > 0 ? " +\(daysLater)" : "")
    }

    /// How many days after departure the flight lands.
    ///
    /// Clock times alone can't tell: 1:28 PM to 2:41 PM may be a connection of 24 hours. The
    /// duration can, because it differs from the clock difference by whole days plus a time zone
    /// shift of a few hours, and rounding removes the shift.
    private var daysLater: Int {
        guard let from = Chicago.minutes(ofClock: depart), let to = Chicago.minutes(ofClock: arrive) else { return 0 }
        guard let minutes = durationMinutes else { return to < from ? 1 : 0 }
        return Int((Double(minutes - (to - from)) / 1440).rounded())
    }

    /// Minutes in "2 hrs 22 min" or "1 day(s) 3 hrs 24 min".
    private var durationMinutes: Int? {
        let words = (duration ?? "").split(separator: " ")
        var minutes = 0
        for (count, unit) in zip(words, words.dropFirst()) {
            guard let count = Int(count) else { continue }
            if unit.hasPrefix("day") { minutes += count * 1440 }
            if unit.hasPrefix("hr") { minutes += count * 60 }
            if unit.hasPrefix("min") { minutes += count }
        }
        return minutes > 0 ? minutes : nil
    }

    /// "3 left" from Frontier's "3 Seats Left!"; its own words if there is no number in them.
    var seatsText: String? {
        guard let seatsRemaining else { return nil }
        let number = seatsRemaining.filter(\.isNumber)
        return number.isEmpty ? seatsRemaining : "\(number) left"
    }

    /// For VoiceOver, notifications and the inline widget.
    var spokenSummary: String {
        ["\(Airports.city(origin)) to \(Airports.city(dest))", DisplayText.price(gowildFare),
         DisplayText.day(date), timesText, stops, seatsText]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

extension DealSourceError {
    var message: String {
        switch self {
        case .offline: "You're offline."
        case .httpStatus(let code): "The remote deals.json couldn't be loaded (HTTP \(code))."
        case .notDealsJSON:
            "The remote address didn't return a deals.json. For GitHub, use the raw.githubusercontent.com link."
        case .network(let reason): "The network request failed: \(reason)"
        }
    }
}
