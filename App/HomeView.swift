import SwiftUI

struct HomeView: View {
    @Environment(ScanController.self) private var scan
    @Environment(\.openURL) private var openURL
    @State private var sheet: Sheet?

    private enum Sheet: Identifiable {
        case filters, settings
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            // Every minute, so departed flights and the stale notice don't wait for a tap.
            TimelineView(.everyMinute) { context in
                DealList(now: context.date)
            }
            .navigationTitle("GoWild Deals")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { sheet = .settings }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Filters", systemImage: scan.filter.isActive
                        ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
                        sheet = .filters
                    }
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .filters: FiltersView()
            case .settings: SettingsView()
            }
        }
        // A tap on a deal in the widget opens the app with that deal's booking link.
        .onOpenURL(perform: openBooking)
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            activity.webpageURL.map(openBooking)
        }
        .tint(Color("AccentColor"))
    }

    private func openBooking(_ url: URL) {
        if BookingLink.isBookingPage(url) { openURL(url) }
    }
}

private struct DealList: View {
    @Environment(ScanController.self) private var scan
    let now: Date

    var body: some View {
        let snapshot = scan.shown
        let board = DealBoard(snapshot: snapshot, filter: scan.filter, now: now)

        List {
            StatusSection(snapshot: snapshot, now: now)

            if let snapshot {
                DealSection(
                    title: domesticTitle(snapshot),
                    note: snapshot.domesticDate.map(DisplayText.day),
                    section: board.domestic)
                DealSection(
                    title: "International next 10 days",
                    note: internationalNote(snapshot),
                    section: board.international)
                RouteGroups(snapshot: snapshot, origin: scan.filter.origin)
            } else if !scan.isScanning {
                ContentUnavailableView {
                    Label("No scan yet", systemImage: "airplane.departure")
                } description: {
                    Text("Pull down to check all 47 routes on Frontier. It takes about 4 to 8 minutes with the app open.")
                } actions: {
                    Button("Scan now") { scan.refresh() }.buttonStyle(.borderedProminent)
                }
                .listRowBackground(Color.clear)
            }
        }
        // Returns at once: the scan runs on its own, with its own progress and cancel button.
        .refreshable { scan.refresh() }
    }

    private var origins: String {
        scan.filter.origin == .both ? Airports.origins.joined(separator: "/") : scan.filter.origin.rawValue
    }

    private func domesticTitle(_ snapshot: DealSnapshot) -> String {
        guard let day = snapshot.domesticDate else { return "Domestic from \(origins)" }
        return "\(DisplayText.relativeDay(day, now: now)) from \(origins)"
    }

    private func internationalNote(_ snapshot: DealSnapshot) -> String? {
        let days = snapshot.internationalDates
        guard !days.isEmpty else { return nil }
        return "Checked \(DisplayText.dayList(days)) only"
    }
}

// MARK: - Status

private struct StatusSection: View {
    @Environment(ScanController.self) private var scan
    let snapshot: DealSnapshot?
    let now: Date

    var body: some View {
        Section {
            if let progress = scan.progress { ScanProgressRow(progress: progress) }
            if let notice = scan.notice {
                Label(notice, systemImage: "exclamationmark.bubble").font(.subheadline)
            }
            if !scan.isScanning, let snapshot, scan.partial == nil {
                if snapshot.isStale(at: now) {
                    Label("\(DisplayText.freshness(snapshot, now: now)). Prices and seats have probably changed.",
                          systemImage: "clock.badge.exclamationmark")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                } else {
                    Text(DisplayText.freshness(snapshot, now: now))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
            }
        }
    }
}

private struct ScanProgressRow: View {
    @Environment(ScanController.self) private var scan
    let progress: ScanProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline).monospacedDigit()
                Spacer()
                Button("Cancel") { scan.cancel() }.buttonStyle(.bordered).controlSize(.small)
            }
            ProgressView(value: Double(progress.completed), total: Double(progress.total))
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var title: String {
        progress.total == 1
            ? "Getting deals.json" : "Route \(min(progress.completed + 1, progress.total)) of \(progress.total)"
    }

    private var detail: String {
        guard let route = progress.current else {
            return progress.total == 1 ? "One download from your link." : "Keep the app open until it's done."
        }
        let name = "\(route.origin) → \(route.dest), \(DisplayText.shortDay(route.date))"
        return progress.isWaitingToRetry
            ? "\(name) gave no answer. Trying once more in 20 seconds." : "\(name). Keep the app open."
    }
}

// MARK: - Deals

private struct DealSection: View {
    @Environment(ScanController.self) private var scan
    @State private var showsAll = false
    let title: String
    let note: String?
    let section: DealBoard.Section

    private let shortCount = 8

    var body: some View {
        Section {
            if let reason = section.emptyReason {
                VStack(alignment: .leading, spacing: 8) {
                    Text(reason.message).foregroundStyle(.secondary)
                    if reason == .filteredOut {
                        Button("Clear filters") {
                            scan.filter = DealFilter()
                            scan.reloadWidgets()
                        }
                    }
                }
            }
            ForEach(showsAll ? section.deals : Array(section.deals.prefix(shortCount))) { DealRow(deal: $0) }
            if section.deals.count > shortCount {
                Button(showsAll ? "Show fewer" : "Show all \(section.deals.count)") { showsAll.toggle() }
            }
            if !section.skips.isEmpty {
                DisclosureGroup("Skip: cash is cheaper (\(section.skips.count))") {
                    ForEach(section.skips) { DealRow(deal: $0) }
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.bold()).foregroundStyle(Color.primary)
                if let note { Text(note).font(.subheadline) }
            }
            .textCase(nil)
            .padding(.bottom, 4)
        }
    }
}

private struct DealRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let deal: Deal

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))

        Link(destination: BookingLink.url(for: deal.route)) {
            layout {
                details.frame(maxWidth: .infinity, alignment: .leading)
                Text(DisplayText.price(deal.gowildFare))
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(deal.isSkip ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityHint("Opens Frontier's booking page")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(Text(Airports.city(deal.dest)).font(.headline)) \(Text(deal.dest).foregroundStyle(.secondary))")
            Text([deal.origin, deal.timesText].compactMap { $0 }.joined(separator: "  "))
                .font(.subheadline)
            Text([DisplayText.day(deal.date), deal.stops, deal.duration].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let seats = deal.seatsText {
                Text(seats)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.orange.opacity(0.18), in: Capsule())
            }
            if let saving = deal.cashSaving, let cash = deal.discountDenFare {
                Text("Discount Den is \(DisplayText.price(cash)), \(DisplayText.price(saving)) less")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }
}

// MARK: - Routes without a deal

private struct RouteGroups: View {
    let snapshot: DealSnapshot
    let origin: DealFilter.Origin

    var body: some View {
        let noGoWild = routes(in: .noGoWild)
        let unknown = routes(in: .unknown)

        if !noGoWild.isEmpty {
            Section {
                DisclosureGroup("No GoWild fare (\(noGoWild.count))") {
                    ForEach(noGoWild, id: \.route) { RouteRow(route: $0.route, reason: nil) }
                }
            } footer: {
                Text("Frontier listed flights on these routes, but none with a GoWild price.")
            }
        }
        if !unknown.isEmpty {
            Section {
                DisclosureGroup("Blocked or unknown (\(unknown.count))") {
                    ForEach(unknown, id: \.route) { RouteRow(route: $0.route, reason: $0.unknownReason) }
                }
            } footer: {
                Text("Unknown doesn't mean sold out. Tap a route to look on Frontier's site.")
            }
        }
    }

    private func routes(in group: RouteOutcome.Group) -> [RouteOutcome] {
        snapshot.routes(in: group).filter { origin == .both || $0.route.origin == origin.rawValue }
    }
}

private struct RouteRow: View {
    let route: RouteJob
    let reason: String?

    var body: some View {
        Link(destination: BookingLink.url(for: route)) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(route.origin) → \(Airports.city(route.dest)), \(DisplayText.shortDay(route.date))")
                if let reason { Text(reason).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .foregroundStyle(.primary)
    }
}
