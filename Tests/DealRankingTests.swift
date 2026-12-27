import XCTest

final class DealRankingTests: XCTestCase {
    /// Just after the sample was fetched.
    private let sampleTime = chicago("2026-12-27", "12:10 AM")

    func testCheapestFirst() {
        XCTAssertEqual(DealRanking.ranked([deal(40), deal(15), deal(99)]).map(\.gowildFare), [15, 40, 99])
    }

    func testNonstopBeatsAConnectionOnlyAtASimilarPrice() {
        let ranked = DealRanking.ranked([
            deal(15, stops: "1 Stop DEN"), deal(19), deal(40, stops: "1 Stop DEN"), deal(60),
        ])
        XCTAssertEqual(ranked.map(\.gowildFare), [19, 15, 40, 60])
    }

    func testEarlierDepartureBreaksTies() {
        let ranked = DealRanking.ranked([
            deal(15, depart: "12:43 PM"), deal(15, depart: "6:00 AM"), deal(15, depart: "9:15 AM"),
        ])
        XCTAssertEqual(ranked.map(\.depart), ["6:00 AM", "9:15 AM", "12:43 PM"])
    }

    func testOrderDoesNotDependOnTheInput() throws {
        let deals = try Fixture.sample().deals
        for _ in 0..<20 { XCTAssertEqual(DealRanking.ranked(deals.shuffled()), deals) }
    }

    func testSampleSplitsDealsFromSkips() throws {
        let board = DealBoard(snapshot: try Fixture.sample(), filter: DealFilter(), now: sampleTime)

        // Every GoWild fare that costs more than Discount Den is a skip, however low its rank.
        XCTAssertTrue(board.domestic.deals.allSatisfy { $0.gowildFare <= $0.discountDenFare! })
        XCTAssertTrue(board.domestic.skips.allSatisfy { $0.gowildFare > $0.discountDenFare! })
        XCTAssertTrue(board.domestic.skips.contains { $0.dest == "MIA" && $0.gowildFare == 158.99 })
        XCTAssertFalse(board.domestic.deals.contains { $0.dest == "MIA" })

        XCTAssertEqual(board.international.deals.map(\.gowildFare), [98.99, 164.78])
        XCTAssertEqual(board.international.deals.map(\.origin), ["DFW", "AUS"])
        XCTAssertEqual(board.best?.dest, "SJU")
        XCTAssertEqual(board.best?.gowildFare, 98.99)
    }

    func testSampleFilters() throws {
        let sample = try Fixture.sample()
        func board(_ filter: DealFilter) -> DealBoard { DealBoard(snapshot: sample, filter: filter, now: sampleTime) }

        let austin = board(DealFilter(origin: .AUS))
        XCTAssertEqual(austin.international.deals.map(\.origin), ["AUS"])
        XCTAssertEqual(austin.domestic.emptyReason, .filteredOut)

        let nonstop = board(DealFilter(nonstopOnly: true))
        XCTAssertTrue((nonstop.domestic.deals + nonstop.domestic.skips).allSatisfy(\.isNonstop))
        XCTAssertEqual(nonstop.international.deals.map(\.gowildFare), [98.99])

        XCTAssertEqual(board(DealFilter(maxPrice: 100)).domestic.emptyReason, .filteredOut)
        XCTAssertEqual(board(DealFilter(maxPrice: 98.99)).best?.gowildFare, 98.99, "the limit is included")
    }

    func testDepartedFlightsDropOut() {
        let snapshot = snapshot(
            fetchedAt: sampleTime,
            deals: [deal(15, depart: "6:00 AM"), deal(40, depart: "8:00 PM"), deal(95, "DFW", "CUN", on: "2026-12-30")])
        func domestic(_ clock: String) -> DealBoard.Section {
            DealBoard(snapshot: snapshot, filter: DealFilter(), now: chicago("2026-12-28", clock)).domestic
        }
        XCTAssertEqual(domestic("5:59 AM").deals.count, 2)
        XCTAssertEqual(domestic("6:00 AM").deals.map(\.gowildFare), [40])
        XCTAssertEqual(domestic("9:00 PM").emptyReason, .departed)
    }

    func testEmptyReasons() {
        func reason(_ deals: [Deal]) -> DealBoard.EmptyReason? {
            DealBoard(snapshot: snapshot(fetchedAt: sampleTime, deals: deals), filter: DealFilter(), now: sampleTime)
                .domestic.emptyReason
        }
        XCTAssertNil(reason([deal(15)]))
        XCTAssertEqual(reason([]), .noFares)
        XCTAssertEqual(reason([deal(178.99, cash: 92.98)]), .onlySkips)
        XCTAssertEqual(DealBoard(snapshot: nil, filter: DealFilter(), now: sampleTime).domestic.emptyReason, .notScanned)
    }

    func testOnePerRouteKeepsTheBestOfEach() {
        let deals = [deal(15, flight: "1"), deal(16, flight: "2"), deal(20, "DFW", "BNA"), deal(25, "AUS", "ATL")]
        XCTAssertEqual(DealBoard.onePerRoute(deals).map(\.gowildFare), [15, 20, 25])
    }

    func testEqualToCashIsNotASkip() {
        XCTAssertFalse(deal(92.98, cash: 92.98).isSkip)
        XCTAssertTrue(deal(92.99, cash: 92.98).isSkip)
        XCTAssertFalse(deal(92.98, cash: 0).isSkip)
    }
}
