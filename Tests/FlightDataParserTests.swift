import XCTest

final class FlightDataParserTests: XCTestCase {
    private let route = RouteJob(origin: "DFW", dest: "ATL", date: "2026-12-28")

    private func parse(_ html: String, status: Int = 200) -> FlightDataParser.Page {
        FlightDataParser.parse(html: html, httpStatus: status, route: route)
    }

    func testReadsEveryFlightAndKeepsOnlyRealGoWildFares() throws {
        let page = parse(try Fixture.text("select_page.html"))
        XCTAssertEqual(page.status, .ok)
        XCTAssertEqual(page.flightCount, 6)
        XCTAssertEqual(page.deals.map(\.gowildFare), [15.41, 18.98, 1158.99, 41])
    }

    func testNonstopDetails() throws {
        let deal = parse(try Fixture.text("select_page.html")).deals[0]
        XCTAssertEqual(deal.route, route)
        XCTAssertEqual(deal.seatsRemaining, "3 Seats Left!")
        XCTAssertEqual(deal.discountDenFare, 48.98)
        XCTAssertEqual(deal.stops, "Nonstop")
        XCTAssertEqual(deal.duration, "2 hrs 22 min")
        XCTAssertEqual(deal.depart, "3:33 PM")
        XCTAssertEqual(deal.arrive, "6:55 PM")
        XCTAssertEqual(deal.flight, "2496")
        XCTAssertFalse(deal.isSkip)
    }

    func testObjectFareGivesTheTotalNotTheOneCentAirfare() throws {
        let deal = parse(try Fixture.text("select_page.html")).deals[1]
        XCTAssertEqual(deal.gowildFare, 18.98)
        XCTAssertEqual(deal.discountDenFare, 52.98)
        XCTAssertNil(deal.seatsRemaining)
    }

    func testConnectionArrivesWithItsLastLegAndIsASkip() throws {
        let deal = parse(try Fixture.text("select_page.html")).deals[2]
        XCTAssertEqual(deal.stops, "1 Stop MCO")
        XCTAssertEqual(deal.depart, "1:28 PM")
        XCTAssertEqual(deal.arrive, "12:22 AM")
        XCTAssertEqual(deal.flight, "2966")
        XCTAssertTrue(deal.isSkip)
    }

    func testMissingStopsTextFallsBackToStopCount() throws {
        let deal = parse(try Fixture.text("select_page.html")).deals[3]
        XCTAssertEqual(deal.stops, "Nonstop")
        XCTAssertNil(deal.discountDenFare)
        XCTAssertFalse(deal.isSkip, "no cash fare to compare with")
    }

    func testChallengePageIsBlockedWhateverTheHTTPStatus() throws {
        let html = try Fixture.text("challenge_page.html")
        XCTAssertEqual(parse(html, status: 200).status, .blocked)
        XCTAssertEqual(parse(html, status: 403).status, .blocked)
    }

    func testRefusalWithoutAMessageIsBlocked() {
        XCTAssertEqual(parse("", status: 403).status, .blocked)
        XCTAssertEqual(parse("", status: 429).status, .blocked)
    }

    func testPageWithoutFlightsIsNotCalledBlocked() {
        XCTAssertEqual(parse("<html><body>Select flights</body></html>").status, .noFlights)
        XCTAssertEqual(parse("FlightData = '{&quot;journeys&quot;:[]}';").status, .noFlights)
    }

    func testBlockWordsDoNotMatterWhenFlightsWereFound() throws {
        let html = try Fixture.text("select_page.html") + "<p>Popup blocked? Contact captcha support.</p>"
        XCTAssertEqual(parse(html).status, .ok)
    }

    func testFallsBackToFlightJSONInAnotherScript() {
        let html = """
            <SCRIPT>function start() { return "goWildFare}"; }
            window.page = {"list": [{"isGoWildFareEnabled": true, "goWildFare": 22.5, "stopCount": 2, "legs": []}]};</SCRIPT>
            """
        let page = parse(html)
        XCTAssertEqual(page.deals.map(\.gowildFare), [22.5])
        XCTAssertEqual(page.deals.first?.stops, "2 Stops")
        XCTAssertNil(page.deals.first?.depart)
    }

    func testLargePage() {
        let flight = #"{"isGoWildFareEnabled":true,"goWildFare":15.41,"legs":[]}"#
        let json = #"{"journeys":[{"flights":["# + Array(repeating: flight, count: 20_000).joined(separator: ",") + "]}]}"
        let html = "<script>FlightData = '" + json.replacingOccurrences(of: "\"", with: "&quot;") + "';</script>"
        XCTAssertGreaterThan(html.utf8.count, 1_500_000)
        XCTAssertEqual(parse(html).deals.count, 20_000)
    }

    func testUnescapesEntitiesOnce() {
        XCTAssertEqual(
            FlightDataParser.unescapeHTML("&quot;O&#39;Hare&#x27; &lt;T3&gt; &amp;quot; AT&T &bogus; &"),
            "\"O'Hare' <T3> &quot; AT&T &bogus; &")
    }

    func testFareShapes() {
        XCTAssertEqual(FlightDataParser.fare(15.41), 15.41)
        XCTAssertEqual(FlightDataParser.fare("$1,158.99"), 1158.99)
        XCTAssertEqual(FlightDataParser.fare(["amount": ["value": 20]]), 20)
        XCTAssertNil(FlightDataParser.fare(["airfare": 0.01]))
        XCTAssertNil(FlightDataParser.fare("sold out"))
        XCTAssertNil(FlightDataParser.fare(nil))
    }
}
