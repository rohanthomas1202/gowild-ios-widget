import Foundation

/// Reads the flight JSON embedded in Frontier's Select page. A port of `extract_flights`,
/// `_fare` and `normalize` in reference/gowild_fetch.py; docs/API.md describes the page.
enum FlightDataParser {
    struct Page {
        var status: RouteStatus
        /// Flights listed on the page, with or without a GoWild fare.
        var flightCount: Int
        var deals: [Deal]
    }

    private static let blockMarkers = [
        "captcha", "perimeterx", "px-captcha", "are you a human",
        "verify you are human", "access denied", "blocked",
    ]

    static func parse(html: String, httpStatus: Int, route: RouteJob) -> Page {
        let flights = flights(in: html)
        if flights.isEmpty {
            let lowercased = html.lowercased()
            let isBlocked = httpStatus == 403 || httpStatus == 429
                || blockMarkers.contains { lowercased.contains($0) }
            return Page(status: isBlocked ? .blocked : .noFlights, flightCount: 0, deals: [])
        }
        return Page(status: .ok, flightCount: flights.count, deals: flights.compactMap { deal($0, on: route) })
    }

    // MARK: Finding the flights

    static func flights(in html: String) -> [[String: Any]] {
        if let literal = flightDataLiteral(in: html),
           let page = json(unescapeHTML(literal)) as? [String: Any] {
            let journeys = page["journeys"] as? [[String: Any]] ?? []
            let flights = journeys.flatMap { $0["flights"] as? [[String: Any]] ?? [] }
            if !flights.isEmpty { return flights }
        }
        return flightsInScripts(html)
    }

    /// The text between the quotes of `FlightData = '...';`. Plain searching instead of a
    /// regular expression: the text can be hundreds of kilobytes, enough for a lazy match to
    /// run into NSRegularExpression's backtracking limit and silently find nothing.
    private static func flightDataLiteral(in html: String) -> Substring? {
        var rest = html[...]
        while let name = rest.range(of: "FlightData") {
            rest = rest[name.upperBound...]
            let afterName = rest.drop(while: \.isWhitespace)
            guard afterName.first == "=" else { continue }
            let value = afterName.dropFirst().drop(while: \.isWhitespace)
            guard value.first == "'" else { continue }
            let text = value.dropFirst()
            guard let end = text.range(of: "';") else { return nil }
            return text[..<end.lowerBound]
        }
        return nil
    }

    /// Fallback when FlightData is missing: any JSON inside a script that mentions goWildFare.
    private static func flightsInScripts(_ html: String) -> [[String: Any]] {
        var rest = html[...]
        while let open = rest.range(of: "<script", options: .caseInsensitive),
              let tagEnd = rest[open.upperBound...].range(of: ">"),
              let close = rest[tagEnd.upperBound...].range(of: "</script>", options: .caseInsensitive) {
            let script = rest[tagEnd.upperBound..<close.lowerBound]
            rest = rest[close.upperBound...]
            guard script.contains("goWildFare") else { continue }
            let flights = jsonValues(in: unescapeHTML(script)).flatMap(flightObjects)
            if !flights.isEmpty { return flights }
        }
        return []
    }

    /// The outermost JSON objects and arrays in a piece of JavaScript.
    private static func jsonValues(in script: String) -> [Any] {
        let bytes = Array(script.utf8)
        var values: [Any] = []
        var start = 0
        var attempts = 0
        while start < bytes.count, attempts < 400 {
            guard bytes[start] == UInt8(ascii: "{") || bytes[start] == UInt8(ascii: "[") else {
                start += 1
                continue
            }
            attempts += 1
            if let end = closingBracket(in: bytes, from: start),
               let value = try? JSONSerialization.jsonObject(with: Data(bytes[start...end])) {
                values.append(value)
                start = end
            }
            start += 1
        }
        return values
    }

    private static func closingBracket(in bytes: [UInt8], from start: Int) -> Int? {
        var depth = 0
        var inString = false
        var index = start
        while index < bytes.count {
            switch bytes[index] {
            case UInt8(ascii: "\\") where inString: index += 1
            case UInt8(ascii: "\""): inString.toggle()
            case UInt8(ascii: "{") where !inString, UInt8(ascii: "[") where !inString: depth += 1
            case UInt8(ascii: "}") where !inString, UInt8(ascii: "]") where !inString:
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
            index += 1
        }
        return nil
    }

    private static func flightObjects(in value: Any) -> [[String: Any]] {
        if let object = value as? [String: Any] {
            let isFlight = object["goWildFare"] != nil || object["isGoWildFareEnabled"] != nil
            return (isFlight ? [object] : []) + object.values.flatMap(flightObjects)
        }
        return (value as? [Any])?.flatMap(flightObjects) ?? []
    }

    private static func json(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8))
    }

    // MARK: Reading one flight

    private static func deal(_ flight: [String: Any], on route: RouteJob) -> Deal? {
        guard flight["isGoWildFareEnabled"] as? Bool == true,
              let total = fare(flight["goWildFare"]), total > 0 else { return nil }
        let legs = flight["legs"] as? [[String: Any]] ?? []
        return Deal(
            origin: route.origin, dest: route.dest, date: route.date,
            gowildFare: total,
            seatsRemaining: text(flight["goWildFareSeatsRemaining"]),
            discountDenFare: fare(flight["discountDenFare"]),
            stops: text(flight["stopsText"]) ?? stops(count: flight["stopCount"] as? Int),
            duration: text(flight["duration"]),
            depart: text(legs.first?["departureDateFormatted"]) ?? text(legs.first?["departureTime"]),
            arrive: text(legs.last?["arrivalDateFormatted"]) ?? text(legs.last?["arrivalTime"]),
            flight: text(legs.first?["flightNumber"]) ?? text(flight["flightNumber"]))
    }

    /// A fare is a number, text such as "$1,158.99", or an object. In an object `total` comes
    /// first, because the bare airfare is $0.01 and is not what gets charged.
    static func fare(_ value: Any?) -> Double? {
        if let object = value as? [String: Any] {
            let key = ["total", "amount", "price", "fare", "value"].first { object[$0] != nil }
            return key.flatMap { fare(object[$0]) }
        }
        if let text = value as? String {
            let number = text.drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "," || $0 == "." }
            return Double(number.filter { $0 != "," })
        }
        return (value as? NSNumber)?.doubleValue
    }

    private static func stops(count: Int?) -> String? {
        count.map { $0 == 0 ? "Nonstop" : $0 == 1 ? "1 Stop" : "\($0) Stops" }
    }

    private static func text(_ value: Any?) -> String? {
        if let text = value as? String { return text.isEmpty ? nil : text }
        return (value as? NSNumber)?.stringValue
    }

    // MARK: HTML entities

    /// One pass, so "&amp;quot;" becomes "&quot;" as in Python's html.unescape.
    static func unescapeHTML(_ text: Substring) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var rest = text
        while let ampersand = rest.utf8.firstIndex(of: UInt8(ascii: "&")) {
            result += rest[..<ampersand]
            let entity = rest[ampersand...].dropFirst()
            if let end = entity.prefix(10).firstIndex(of: ";"), let character = character(named: entity[..<end]) {
                result.append(character)
                rest = entity[end...].dropFirst()
            } else {
                result.append("&")
                rest = entity
            }
        }
        return result + rest
    }

    private static func character(named name: Substring) -> Character? {
        switch name {
        case "quot": return "\""
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "apos": return "'"
        case "nbsp": return "\u{A0}"
        default:
            guard name.first == "#" else { return nil }
            let digits = name.dropFirst()
            let code = digits.first == "x" || digits.first == "X"
                ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            return code.flatMap(Unicode.Scalar.init).map(Character.init)
        }
    }
}
