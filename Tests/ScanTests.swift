import XCTest

/// Answers requests from a closure, and records them along with the pauses between.
private actor FakeFrontier: HTTPClient {
    enum Event: Equatable {
        case request(String)
        case pause(TimeInterval)
    }

    private(set) var events: [Event] = []
    private var asked: [String: Int] = [:]
    private let answer: @Sendable (_ route: String, _ attempt: Int) throws -> HTTPResponse

    init(answer: @escaping @Sendable (String, Int) throws -> HTTPResponse) { self.answer = answer }

    var requests: [String] {
        events.compactMap { if case .request(let route) = $0 { route } else { nil } }
    }

    func get(_ url: URL) async throws -> HTTPResponse {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        func value(_ name: String) -> String { query.first { $0.name == name }!.value! }
        let route = "\(value("o1"))-\(value("d1"))-\(value("dd1"))"
        events.append(.request(route))
        asked[route, default: 0] += 1
        return try answer(route, asked[route]!)
    }

    func pause(_ seconds: TimeInterval) { events.append(.pause(seconds)) }
}

private actor ProgressLog {
    private(set) var all: [ScanProgress] = []
    func add(_ progress: ScanProgress) { all.append(progress) }
}

private func page(fare: Double) -> HTTPResponse {
    let json = #"{"journeys":[{"flights":[{"isGoWildFareEnabled":true,"goWildFare":\#(fare),"stopsText":"Nonstop","legs":[]}]}]}"#
    let html = "FlightData = '\(json.replacingOccurrences(of: "\"", with: "&quot;"))';"
    return HTTPResponse(status: 200, body: Data(html.utf8))
}

private let refused = HTTPResponse(status: 403, body: Data())
private let empty = HTTPResponse(status: 200, body: Data("<html></html>".utf8))

final class ScanTests: XCTestCase {
    private let now = chicago("2026-12-27", "12:06 AM")
    private var checkpoint: ScanCheckpoint!

    override func setUp() {
        checkpoint = ScanCheckpoint(
            file: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/scan.json"))
    }

    override func tearDown() { checkpoint.clear() }

    private func source(_ frontier: FakeFrontier, at time: Date? = nil) -> FrontierDirectSource {
        let time = time ?? now
        return FrontierDirectSource(
            client: frontier, checkpoint: checkpoint, now: { time }, sleep: { await frontier.pause($0) })
    }

    private func plan(_ count: Int) -> ScanPlan { ScanPlan(jobs: Array(ScanPlan.daily(now: now).jobs.prefix(count))) }

    // MARK: The plan

    func testDailyPlanMatchesThePythonScanner() {
        let jobs = ScanPlan.daily(now: now).jobs
        XCTAssertEqual(jobs.count, 47)
        XCTAssertEqual(Set(jobs).count, 47)
        XCTAssertEqual(jobs.filter { !$0.isInternational }.count, 23)
        XCTAssertEqual(jobs.first, RouteJob(origin: "DFW", dest: "DEN", date: "2026-12-28"))
        XCTAssertEqual(jobs[17], RouteJob(origin: "AUS", dest: "DEN", date: "2026-12-28"))
        XCTAssertEqual(jobs[23...25].map(\.date), ["2026-12-30", "2027-01-02", "2027-01-06"])
        XCTAssertEqual(jobs.last, RouteJob(origin: "AUS", dest: "SJU", date: "2027-01-06"))
    }

    func testTomorrowIsChicagosTomorrow() {
        // 11:30 PM on the 27th in Chicago is already the 28th in UTC.
        let late = chicago("2026-12-27", "11:30 PM")
        XCTAssertEqual(ScanPlan.daily(now: late).jobs[0].date, "2026-12-28")
        XCTAssertEqual(ScanPlan.daily(now: late.addingTimeInterval(1800)).jobs[0].date, "2026-12-29")
    }

    func testBookingLink() {
        let url = BookingLink.url(for: RouteJob(origin: "DFW", dest: "BNA", date: "2026-12-25"))
        XCTAssertEqual(
            url.absoluteString,
            "https://booking.flyfrontier.com/Flight/InternalSelect?o1=DFW&d1=BNA&dd1=2026-12-25&ADT=1&mon=true&promo=")
        XCTAssertTrue(BookingLink.isBookingPage(url))
        XCTAssertFalse(BookingLink.isBookingPage(URL(string: "https://example.com/Flight/InternalSelect")!))
    }

    // MARK: Pacing, retries and blocks

    func testRoutesAreCheckedInOrderThreeSecondsApart() async throws {
        let frontier = FakeFrontier { _, _ in page(fare: 15.41) }
        let result = try await source(frontier).fetchDeals(plan: plan(3)) { _ in }
        let events = await frontier.events
        XCTAssertEqual(events, [
            .request("DFW-DEN-2026-12-28"), .pause(3),
            .request("DFW-LAS-2026-12-28"), .pause(3),
            .request("DFW-MCO-2026-12-28"),
        ])
        XCTAssertEqual(result.deals.count, 3)
        XCTAssertEqual(result.answeredCount, 3)
    }

    func testAnEmptyPageGetsOneRetryAfterTwentySeconds() async throws {
        let frontier = FakeFrontier { _, attempt in attempt == 1 ? empty : page(fare: 20) }
        let result = try await source(frontier).fetchDeals(plan: plan(1)) { _ in }
        let events = await frontier.events
        XCTAssertEqual(events, [.request("DFW-DEN-2026-12-28"), .pause(20), .request("DFW-DEN-2026-12-28")])
        XCTAssertEqual(result.deals.map(\.gowildFare), [20])
    }

    func testABlockedRouteIsUnknownAfterASingleRetry() async throws {
        let frontier = FakeFrontier { route, _ in route.contains("LAS") ? refused : page(fare: 20) }
        let result = try await source(frontier).fetchDeals(plan: plan(3)) { _ in }
        let requests = await frontier.requests
        XCTAssertEqual(requests.filter { $0.contains("LAS") }.count, 2)
        XCTAssertEqual(result.routes.map(\.status), [.ok, .blocked, .ok])
        XCTAssertEqual(result.routes(in: .unknown).map(\.route.dest), ["LAS"])
        XCTAssertTrue(result.routes(in: .noGoWild).isEmpty, "blocked must never read as no fare")
    }

    func testAFailedRequestDoesNotEndTheScan() async throws {
        let frontier = FakeFrontier { route, _ in
            if route.contains("LAS") { throw URLError(.timedOut) }
            return page(fare: 20)
        }
        let result = try await source(frontier).fetchDeals(plan: plan(3)) { _ in }
        XCTAssertEqual(result.routes.map(\.status), [.ok, .error, .ok])
    }

    func testAScanThatGetsNoAnswersStopsAfterFiveRoutes() async throws {
        let frontier = FakeFrontier { _, _ in refused }
        let result = try await source(frontier).fetchDeals(plan: plan(47)) { _ in }
        let requests = await frontier.requests
        XCTAssertEqual(requests.count, 10, "five routes, one retry each")
        XCTAssertEqual(result.routes.count, 47)
        XCTAssertEqual(result.routes.filter { $0.status == .notChecked }.count, 42)
        XCTAssertEqual(result.routes(in: .unknown).count, 47)
    }

    func testBlocksLaterInTheScanDoNotStopIt() async throws {
        let frontier = FakeFrontier { route, _ in
            route.contains("CUN") || route.contains("PUJ") || route.contains("MBJ") ? refused : page(fare: 20)
        }
        let result = try await source(frontier).fetchDeals(plan: plan(47)) { _ in }
        XCTAssertEqual(result.answeredCount, 29)
        XCTAssertFalse(result.routes.contains { $0.status == .notChecked })
    }

    func testOfflineEndsTheScan() async {
        let frontier = FakeFrontier { _, _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await source(frontier).fetchDeals(plan: plan(47)) { _ in }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? DealSourceError, .offline)
        }
    }

    func testProgressCountsRoutesAndCarriesPartialResults() async throws {
        let log = ProgressLog()
        let frontier = FakeFrontier { _, _ in page(fare: 20) }
        _ = try await source(frontier).fetchDeals(plan: plan(2)) { await log.add($0) }
        let all = await log.all
        XCTAssertEqual(all.map(\.completed), [0, 1, 2])
        XCTAssertEqual(all.map(\.partial.deals.count), [0, 1, 2])
        XCTAssertEqual(all.map(\.current?.dest), ["DEN", "LAS", nil])
        XCTAssertTrue(all.allSatisfy { $0.total == 2 })
    }

    // MARK: Interruptions

    private func scanCancelledAfterThreeRoutes() async throws {
        let frontier = FakeFrontier { _, _ in page(fare: 20) }
        let interrupted = Task { [plan = plan(5), source = source(frontier)] in
            try await source.fetchDeals(plan: plan) { progress in
                if progress.completed == 3 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await interrupted.value
            XCTFail("expected a cancellation")
        } catch is CancellationError {}
    }

    func testAnInterruptedScanCarriesOnWhereItStopped() async throws {
        try await scanCancelledAfterThreeRoutes()

        let frontier = FakeFrontier { _, _ in page(fare: 30) }
        let later = now.addingTimeInterval(600)
        let result = try await source(frontier, at: later).fetchDeals(plan: plan(5)) { _ in }
        let requests = await frontier.requests
        XCTAssertEqual(requests, ["DFW-LGA-2026-12-28", "DFW-ATL-2026-12-28"])
        XCTAssertEqual(result.deals.map(\.gowildFare), [20, 20, 20, 30, 30])
        XCTAssertEqual(result.fetchedAt, now, "as old as its oldest price")
        XCTAssertNil(checkpoint.load(for: plan(5), now: later), "a finished scan leaves nothing to resume")
    }

    func testOldOrOtherDaysProgressIsNotReused() async throws {
        try await scanCancelledAfterThreeRoutes()
        XCTAssertEqual(checkpoint.load(for: plan(5), now: now)?.routes.count, 3)
        XCTAssertNil(checkpoint.load(for: plan(5), now: now.addingTimeInterval(3 * 3600)))
        XCTAssertNil(checkpoint.load(for: ScanPlan.daily(now: now.addingTimeInterval(86_400)), now: now))
    }

    // MARK: Remote file

    func testRemoteSourceReadsThePythonOutput() async throws {
        let sample = try Fixture.data("sample_latest_gowild.json")
        let client = FakeRemote(response: HTTPResponse(status: 200, body: sample))
        let source = try XCTUnwrap(RemoteJSONSource(address: " https://example.com/deals.json\n", client: client))
        let result = try await source.fetchDeals(plan: plan(47)) { _ in }
        XCTAssertEqual(result, try Fixture.sample())
    }

    func testRemoteSourceErrors() async throws {
        func error(_ status: Int, _ body: String) async throws -> DealSourceError? {
            let client = FakeRemote(response: HTTPResponse(status: status, body: Data(body.utf8)))
            let source = try XCTUnwrap(RemoteJSONSource(address: "https://example.com/deals.json", client: client))
            do {
                _ = try await source.fetchDeals(plan: plan(47)) { _ in }
                return nil
            } catch { return error as? DealSourceError }
        }
        let missing = try await error(404, "")
        let webPage = try await error(200, "<html></html>")
        XCTAssertEqual(missing, .httpStatus(404))
        XCTAssertEqual(webPage, .notDealsJSON)
    }

    func testRemoteAddressMustBeHTTPS() {
        for address in ["", "deals.json", "http://example.com/deals.json", "https://"] {
            XCTAssertNil(RemoteJSONSource(address: address), address)
        }
    }
}

private struct FakeRemote: HTTPClient {
    let response: HTTPResponse
    func get(_ url: URL) async throws -> HTTPResponse { response }
}
