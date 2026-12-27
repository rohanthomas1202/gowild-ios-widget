import SwiftUI
import WidgetKit

struct DealWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DealEntry

    var body: some View {
        switch family {
        case .systemSmall: SmallDealView(entry: entry)
        case .systemLarge: LargeDealView(entry: entry)
        case .accessoryRectangular: RectangularDealView(entry: entry)
        case .accessoryInline: InlineDealView(entry: entry)
        default: MediumDealView(entry: entry)
        }
    }
}

// MARK: - Home Screen

/// The best deal overall. A small widget is a single tap target, so all of it opens the booking page.
struct SmallDealView: View {
    let entry: DealEntry

    var body: some View {
        Group {
            if let deal = entry.board.best {
                // On a small phone or with larger text, the price, route and date matter most.
                ViewThatFits(in: .vertical) {
                    content(deal, showsDetails: true)
                    content(deal, showsDetails: false)
                }
            } else {
                VStack(alignment: .leading) {
                    EmptyMessage(section: entry.board.domestic)
                    Spacer(minLength: 0)
                    FreshnessLabel(entry: entry)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .opensBooking(entry.board.best)
    }

    private func content(_ deal: Deal, showsDetails: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(deal.origin) → \(deal.dest)").font(.subheadline.weight(.semibold))
            if showsDetails { Text(Airports.city(deal.dest)).font(.caption).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
            PriceText(deal: deal, style: showsDetails ? .largeTitle : .title)
            Text(DisplayText.day(deal.date)).font(.caption.weight(.medium))
            if showsDetails {
                Text([deal.depart, deal.stops].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            FreshnessLabel(entry: entry)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MediumDealView: View {
    let entry: DealEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetHeader(title: domesticTitle(entry), entry: entry)
            DealRows(section: entry.board.domestic, count: 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

struct LargeDealView: View {
    let entry: DealEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: domesticTitle(entry), entry: entry)
            DealRows(section: entry.board.domestic, count: 4)
            Divider()
            // The dates are never cut off: without them this would read as all of the next 10 days.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    internationalTitle
                    Spacer()
                    internationalDates
                }
                VStack(alignment: .leading, spacing: 0) {
                    internationalTitle
                    internationalDates
                }
            }
            .lineLimit(1)
            DealRows(section: entry.board.international, count: 2, showsDate: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

private extension LargeDealView {
    var internationalTitle: some View {
        Text("International").font(.subheadline.weight(.semibold))
    }

    @ViewBuilder var internationalDates: some View {
        if let days = entry.snapshot?.internationalDates, !days.isEmpty {
            Text("\(DisplayText.dayList(days)) only").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

private func domesticTitle(_ entry: DealEntry) -> String {
    guard let day = entry.snapshot?.domesticDate else { return "GoWild Deals" }
    let relative = DisplayText.relativeDay(day, now: entry.date)
    return relative == DisplayText.day(day) ? relative : "\(relative), \(DisplayText.shortDay(day))"
}

private struct WidgetHeader: View {
    let title: String
    let entry: DealEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            FreshnessLabel(entry: entry)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

/// The best deals, one per route. When space is short the rows shrink to one line, and only then
/// are there fewer of them. Rows are never cut off.
private struct DealRows: View {
    let section: DealBoard.Section
    let count: Int
    var showsDate = false

    var body: some View {
        let deals = Array(DealBoard.onePerRoute(section.deals).prefix(count))
        if deals.isEmpty {
            EmptyMessage(section: section)
        } else {
            ViewThatFits(in: .vertical) {
                rows(deals, isCompact: false)
                ForEach((1...deals.count).reversed(), id: \.self) { rows(deals.prefix($0), isCompact: true) }
            }
        }
    }

    private func rows(_ deals: some RandomAccessCollection<Deal>, isCompact: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(deals) { deal in
                if deal != deals.first { Spacer(minLength: isCompact ? 2 : 4).frame(maxHeight: 10) }
                WidgetDealRow(deal: deal, showsDate: showsDate, isCompact: isCompact)
            }
        }
    }
}

private struct WidgetDealRow: View {
    let deal: Deal
    let showsDate: Bool
    let isCompact: Bool

    var body: some View {
        Link(destination: BookingLink.url(for: deal.route)) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    if isCompact {
                        Text("\(Text(route).fontWeight(.semibold))  \(Text(shortTime).foregroundStyle(Color.secondary))")
                            .font(.footnote)
                    } else {
                        Text(route).font(.footnote.weight(.semibold))
                        ViewThatFits(in: .horizontal) {
                            details([date, deal.timesText, deal.stops, deal.seatsText])
                            details([date, deal.depart, deal.stops, deal.seatsText])
                            details([date, deal.depart, deal.stops])
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PriceText(deal: deal, style: isCompact ? .body : .title3)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        // Set here because a Link would otherwise tint its text.
        .foregroundStyle(Color.primary)
        .accessibilityLabel(deal.spokenSummary)
    }

    private var route: String { "\(deal.origin) → \(Airports.city(deal.dest))" }
    private var date: String? { showsDate ? DisplayText.shortDay(deal.date) : nil }
    private var shortTime: String { date ?? deal.depart ?? "" }

    private func details(_ parts: [String?]) -> some View {
        Text(parts.compactMap { $0 }.joined(separator: " · ")).font(.caption2).foregroundStyle(Color.secondary)
    }
}

// MARK: - Lock Screen

struct RectangularDealView: View {
    let entry: DealEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let deal = entry.board.best {
                Text("\(DisplayText.roundedPrice(deal.gowildFare))  \(deal.origin) → \(deal.dest)")
                    .font(.headline)
                    .widgetAccentable()
                Text([DisplayText.day(deal.date), deal.depart].compactMap { $0 }.joined(separator: ", "))
            } else {
                EmptyMessage(section: entry.board.domestic)
            }
            FreshnessLabel(entry: entry)
        }
        .lineLimit(2)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opensBooking(entry.board.best)
    }
}

struct InlineDealView: View {
    let entry: DealEntry

    var body: some View {
        if let deal = entry.board.best {
            Label("\(DisplayText.roundedPrice(deal.gowildFare)) \(deal.origin)→\(deal.dest) \(DisplayText.shortDay(deal.date))",
                  systemImage: entry.isStale ? "clock.badge.exclamationmark" : "airplane")
                .opensBooking(deal)
        } else {
            Label("No GoWild deals", systemImage: "airplane")
        }
    }
}

// MARK: - Pieces

private extension View {
    func opensBooking(_ deal: Deal?) -> some View {
        widgetURL(deal.map { BookingLink.url(for: $0.route) })
    }
}

private struct PriceText: View {
    let deal: Deal
    let style: Font.TextStyle

    var body: some View {
        Text(DisplayText.roundedPrice(deal.gowildFare))
            // Not the rounded design the app uses: WidgetKit draws that without its bold weight.
            .font(.system(style, weight: .bold))
            .foregroundStyle(Color("AccentColor"))
            .widgetAccentable()
            .accessibilityLabel(DisplayText.price(deal.gowildFare))
    }
}

/// When the deals were fetched, always visible, and orange with a symbol once they are stale.
private struct FreshnessLabel: View {
    let entry: DealEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            HStack(spacing: 3) {
                if entry.isStale { Image(systemName: "clock.badge.exclamationmark") }
                Text(DisplayText.freshness(snapshot, now: entry.date))
            }
            .font(.caption2)
            .foregroundStyle(entry.isStale ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
    }
}

private struct EmptyMessage: View {
    let section: DealBoard.Section

    var body: some View {
        Text((section.emptyReason ?? .noFares).message)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(4)
    }
}
