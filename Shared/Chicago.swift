import Foundation

/// Day arithmetic in America/Chicago. The booking windows, the scan dates and both
/// departure airports (DFW, AUS) are all on Chicago time. Days are "yyyy-MM-dd" strings,
/// the form Frontier's URL and the Python scanner use.
enum Chicago {
    static let timeZone = TimeZone(identifier: "America/Chicago")!

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    static func day(_ date: Date, adding days: Int = 0) -> String {
        let shifted = calendar.date(byAdding: .day, value: days, to: date) ?? date
        let parts = calendar.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func nextMidnight(after date: Date) -> Date {
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? date.addingTimeInterval(86_400)
    }

    /// The moment of a Frontier clock time such as "3:33 PM" on a given day.
    static func instant(day: String, clock: String?) -> Date? {
        let numbers = day.split(separator: "-").compactMap { Int($0) }
        guard numbers.count == 3, let minutes = minutes(ofClock: clock) else { return nil }
        return calendar.date(from: DateComponents(
            year: numbers[0], month: numbers[1], day: numbers[2],
            hour: minutes / 60, minute: minutes % 60))
    }

    /// Minutes after midnight for "3:33 PM"; nil when the text isn't in that form.
    static func minutes(ofClock clock: String?) -> Int? {
        guard let clock else { return nil }
        let words = clock.uppercased().split(whereSeparator: \.isWhitespace)
        guard words.count == 2, words[1] == "AM" || words[1] == "PM" else { return nil }
        let numbers = words[0].split(separator: ":").compactMap { Int($0) }
        guard numbers.count == 2, (1...12).contains(numbers[0]), (0...59).contains(numbers[1]) else { return nil }
        return (numbers[0] % 12 + (words[1] == "PM" ? 12 : 0)) * 60 + numbers[1]
    }
}
