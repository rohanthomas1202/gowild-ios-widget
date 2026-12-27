import XCTest

final class SnapshotTests: XCTestCase {
    private let scanned = chicago("2026-12-27", "12:06 AM")

    func testReadsTheSampleFile() throws {
        let sample = try Fixture.sample()
        XCTAssertEqual(sample.fetchedAt, chicago("2026-12-27", "12:09 AM").addingTimeInterval(25))
        XCTAssertEqual(sample.domesticDate, "2026-12-28")
        XCTAssertEqual(sample.internationalDates, ["2027-01-06"])
        XCTAssertEqual(sample.answeredCount, 3)
        // 15 in `deals`, and 23 more that only appear in this trimmed file's `results`.
        XCTAssertEqual(sample.deals.count, 38)
        XCTAssertEqual(Set(sample.deals.map(\.id)).count, 38)
        XCTAssertEqual(sample.routes.map(\.goWildCount).reduce(0, +), 23)
    }

    func testSurvivesSavingAndLoading() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DealStore(directory: folder)
        XCTAssertNil(store.load())

        let sample = try Fixture.sample()
        try store.save(sample)
        XCTAssertEqual(store.load(), sample)

        try Data("half a fi".utf8).write(to: folder.appendingPathComponent("deals.json"))
        XCTAssertNil(store.load())
    }

    func testRouteGroups() {
        let snapshot = snapshot(fetchedAt: scanned, statuses: [.ok, .noFlights, .blocked, .error, .notChecked])
        XCTAssertEqual(snapshot.routes(in: .noGoWild).map(\.status), [.ok])
        XCTAssertEqual(snapshot.routes(in: .unknown).map(\.status), [.noFlights, .blocked, .error, .notChecked])
    }

    func testStaleAfter26Hours() {
        let snapshot = snapshot(fetchedAt: scanned)
        XCTAssertFalse(snapshot.isStale(at: scanned.addingTimeInterval(26 * 3600 - 1)))
        XCTAssertTrue(snapshot.isStale(at: scanned.addingTimeInterval(26 * 3600)))
    }

    // MARK: Keeping the last good cache

    func testABlockedScanNeverReplacesTheCache() {
        let blocked = snapshot(fetchedAt: scanned, statuses: Array(repeating: .blocked, count: 10))
        let yesterday = snapshot(fetchedAt: scanned, date: "2026-12-27", statuses: [.ok])
        XCTAssertFalse(ScanPolicy.shouldReplace(yesterday, with: blocked))
        XCTAssertFalse(ScanPolicy.shouldReplace(nil, with: blocked))
    }

    func testAMostlyBlockedScanReplacesOnlyAnotherDaysCache() {
        let good = snapshot(fetchedAt: scanned, statuses: Array(repeating: .ok, count: 10))
        let yesterday = snapshot(fetchedAt: scanned, date: "2026-12-27", statuses: Array(repeating: .ok, count: 10))
        let poor = snapshot(fetchedAt: scanned, statuses: Array(repeating: .ok, count: 4) + Array(repeating: .blocked, count: 6))
        let fair = snapshot(fetchedAt: scanned, statuses: Array(repeating: .ok, count: 5) + Array(repeating: .blocked, count: 5))
        XCTAssertFalse(ScanPolicy.shouldReplace(good, with: poor))
        XCTAssertTrue(ScanPolicy.shouldReplace(good, with: fair))
        XCTAssertTrue(ScanPolicy.shouldReplace(yesterday, with: poor))
        XCTAssertTrue(ScanPolicy.shouldReplace(nil, with: poor))
    }

    func testAnOlderScanNeverReplacesTheCache() {
        let cached = snapshot(fetchedAt: scanned, statuses: [.ok])
        let older = snapshot(fetchedAt: scanned.addingTimeInterval(-60), date: "2026-12-27", statuses: [.ok])
        XCTAssertFalse(ScanPolicy.shouldReplace(cached, with: older))
    }

    func testOpeningTheAppScansOnlyWhenNeeded() {
        func scans(cachedAt: Date?, ended: Date?, now: Date) -> Bool {
            ScanPolicy.shouldScanOnOpen(
                cached: cachedAt.map { snapshot(fetchedAt: $0, statuses: [.ok]) }, lastScanEnded: ended, now: now)
        }
        let noon = chicago("2026-12-27", "12:00 PM")
        XCTAssertTrue(scans(cachedAt: nil, ended: nil, now: noon))
        XCTAssertTrue(scans(cachedAt: scanned, ended: scanned, now: noon))
        XCTAssertFalse(scans(cachedAt: noon.addingTimeInterval(-600), ended: nil, now: noon))
        XCTAssertFalse(scans(cachedAt: scanned, ended: noon.addingTimeInterval(-600), now: noon), "blocked a moment ago")
        let beforeMidnight = chicago("2026-12-27", "11:50 PM")
        XCTAssertTrue(scans(cachedAt: beforeMidnight, ended: beforeMidnight, now: chicago("2026-12-28", "12:05 AM")))
    }

    func testPartialResultsReplaceOnlyTheRoutesTheyCover() {
        let plan = ScanPlan.daily(now: scanned)
        let cached = snapshot(
            fetchedAt: scanned, deals: [deal(15, "DFW", "DEN"), deal(40, "DFW", "LAS"), deal(9, "DFW", "DEN", on: "2026-12-27")],
            statuses: [.ok, .ok])
        let partial = snapshot(fetchedAt: scanned.addingTimeInterval(3600), statuses: [.blocked])
        let shown = cached.overlaid(with: partial, plan: plan)
        XCTAssertEqual(shown.deals.map(\.gowildFare), [40], "DEN is now unknown, and the 27th is not in today's plan")
        XCTAssertEqual(shown.routes.map(\.status), [.blocked, .ok])
    }

    func testAlertsAreForCheapNonstopsAndCheapInternational() {
        let scan = snapshot(fetchedAt: scanned, deals: [
            deal(29.99), deal(30, "DFW", "BNA"), deal(16, "DFW", "DEN", stops: "1 Stop LAS"), deal(28, "DFW", "LAS", cash: 20),
            deal(95, "DFW", "CUN", on: "2026-12-30", stops: "1 Stop MCO"), deal(100, "AUS", "CUN", on: "2026-12-30"),
        ])
        XCTAssertEqual(DealAlert.deals(in: scan, now: scanned).map(\.gowildFare), [29.99, 95])
    }

    // MARK: The widget's schedule

    func testWidgetEntriesCoverMidnightStalenessAndDepartures() {
        let snapshot = snapshot(fetchedAt: scanned, deals: [deal(15, depart: "6:00 AM"), deal(40, "DFW", "BNA", depart: "1:00 AM")])
        let noon = chicago("2026-12-27", "12:00 PM")
        XCTAssertEqual(WidgetSchedule.entryDates(snapshot: snapshot, filter: DealFilter(), now: noon), [
            noon,
            chicago("2026-12-28", "12:00 AM"),
            chicago("2026-12-28", "1:00 AM"),
            chicago("2026-12-28", "2:06 AM"),
            chicago("2026-12-28", "6:00 AM"),
        ])
        XCTAssertEqual(WidgetSchedule.entryDates(snapshot: nil, filter: DealFilter(), now: noon), [noon])
    }

    func testWidgetEntriesAreBounded() {
        let deals = (0..<60).map { deal(15 + Double($0), "DFW", "D\($0)", depart: "\($0 / 6 + 1):\(10 + $0 % 6) PM") }
        let dates = WidgetSchedule.entryDates(snapshot: snapshot(fetchedAt: scanned, deals: deals), filter: DealFilter(), now: scanned)
        XCTAssertEqual(dates.count, WidgetSchedule.maxEntries)
        XCTAssertEqual(dates, dates.sorted())
    }

    func testReloadsJustAfterMidnightInChicago() {
        let evening = chicago("2026-12-27", "9:00 PM")
        let today = snapshot(fetchedAt: scanned, statuses: [.ok])
        let expected = chicago("2026-12-28", "12:02 AM")
        XCTAssertEqual(WidgetSchedule.nextReload(snapshot: today, usesRemote: false, now: evening), expected)
        XCTAssertEqual(WidgetSchedule.nextReload(snapshot: today, usesRemote: true, now: evening), expected)
        XCTAssertEqual(WidgetSchedule.nextReload(snapshot: nil, usesRemote: false, now: evening), expected)
    }

    func testRemoteFileNotOutYetIsCheckedAgainSoon() {
        let afterMidnight = chicago("2026-12-28", "12:02 AM")
        let yesterdays = snapshot(fetchedAt: scanned, statuses: [.ok])
        XCTAssertEqual(
            WidgetSchedule.nextReload(snapshot: yesterdays, usesRemote: true, now: afterMidnight),
            chicago("2026-12-28", "12:47 AM"))
    }

    func testMidnightAcrossDaylightSaving() {
        // 2027-03-14 is 23 hours long in Chicago.
        let evening = chicago("2027-03-13", "11:00 PM")
        XCTAssertEqual(Chicago.nextMidnight(after: evening), evening.addingTimeInterval(3600))
        XCTAssertEqual(Chicago.nextMidnight(after: evening.addingTimeInterval(3600)), evening.addingTimeInterval(24 * 3600))
        XCTAssertEqual(Chicago.day(evening, adding: 1), "2027-03-14")
    }

    // MARK: Text

    func testText() {
        XCTAssertEqual(DisplayText.price(98.99), "$98.99")
        XCTAssertEqual(DisplayText.price(95), "$95")
        XCTAssertEqual(DisplayText.roundedPrice(98.99), "$99")
        XCTAssertEqual(DisplayText.dayList(["2026-12-30", "2027-01-02", "2027-01-06"]), "Dec 30, Jan 2, and Jan 6")
        XCTAssertEqual(DisplayText.relativeDay("2026-12-28", now: scanned), "Tomorrow")
        XCTAssertEqual(DisplayText.relativeDay("2026-12-27", now: scanned), "Today")

        func freshness(at now: Date) -> String {
            // A plain space: newer systems put a narrow one before AM.
            DisplayText.freshness(snapshot(fetchedAt: scanned), now: now).replacingOccurrences(of: "\u{202F}", with: " ")
        }
        XCTAssertTrue(freshness(at: scanned).hasPrefix("Updated "))
        XCTAssertTrue(freshness(at: scanned.addingTimeInterval(27 * 3600)).hasPrefix("Stale · "))

        let overnight = Deal(
            origin: "DFW", dest: "SJU", date: "2027-01-06", gowildFare: 98.99, seatsRemaining: "1 Seat Left!",
            discountDenFare: nil, stops: "Nonstop", duration: nil, depart: "11:55 PM", arrive: "6:31 AM", flight: nil)
        XCTAssertEqual(overnight.timesText, "11:55 PM – 6:31 AM +1")
        XCTAssertEqual(overnight.seatsText, "1 left")
        XCTAssertEqual(Chicago.minutes(ofClock: "12:22 AM"), 22)
        XCTAssertEqual(Chicago.minutes(ofClock: "12:22 PM"), 742)
        XCTAssertNil(Chicago.minutes(ofClock: "soon"))
    }

    func testArrivalDay() {
        func times(_ depart: String, _ arrive: String, _ duration: String?) -> String? {
            Deal(origin: "DFW", dest: "SJU", date: "2027-01-06", gowildFare: 1, seatsRemaining: nil, discountDenFare: nil,
                 stops: nil, duration: duration, depart: depart, arrive: arrive, flight: nil).timesText
        }
        XCTAssertEqual(times("3:33 PM", "6:55 PM", "2 hrs 22 min"), "3:33 PM – 6:55 PM")
        XCTAssertEqual(times("7:52 AM", "9:28 AM", "3 hrs 36 min"), "7:52 AM – 9:28 AM", "west, clocks go back")
        XCTAssertEqual(times("11:55 PM", "6:31 AM", "4 hrs 36 min"), "11:55 PM – 6:31 AM +1")
        XCTAssertEqual(times("1:28 PM", "2:41 PM", "23 hrs 13 min"), "1:28 PM – 2:41 PM +1", "a full day later")
        XCTAssertEqual(times("8:59 PM", "2:23 AM", "1 day(s) 3 hrs 24 min"), "8:59 PM – 2:23 AM +2")
        XCTAssertEqual(times("11:30 PM", "12:10 AM", "40 min"), "11:30 PM – 12:10 AM +1")
        XCTAssertEqual(times("11:55 PM", "6:31 AM", nil), "11:55 PM – 6:31 AM +1", "no duration to go by")
    }

    func testSettingsRoundTrip() throws {
        let name = "test-\(UUID().uuidString)"
        let settings = SharedSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
        defer { settings.defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(settings.filter, DealFilter())
        XCTAssertTrue(settings.scansOnLaunch)
        XCTAssertFalse(settings.notifies, "off until switched on")

        settings.filter = DealFilter(origin: .AUS, nonstopOnly: true, maxPrice: 120)
        XCTAssertEqual(settings.filter, DealFilter(origin: .AUS, nonstopOnly: true, maxPrice: 120))
        settings.filter = DealFilter()
        XCTAssertNil(settings.filter.maxPrice)
    }
}
