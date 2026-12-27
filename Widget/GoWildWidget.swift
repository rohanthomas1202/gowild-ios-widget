import SwiftUI
import WidgetKit

@main
struct GoWildWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GoWildDeals", provider: DealProvider()) { entry in
            DealWidgetView(entry: entry)
                .tint(Color("AccentColor"))
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("GoWild Deals")
        .description("The best GoWild fares from the last scan.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline,
        ])
    }
}

struct DealEntry: TimelineEntry {
    let date: Date
    let snapshot: DealSnapshot?
    let board: DealBoard

    init(date: Date, snapshot: DealSnapshot?, filter: DealFilter) {
        self.date = date
        self.snapshot = snapshot
        board = DealBoard(snapshot: snapshot, filter: filter, now: date)
    }

    var isStale: Bool { snapshot?.isStale(at: date) ?? false }
}

/// Shows the cached deals.json. The widget never scans Frontier; the only request it can make is
/// a single download of the remote deals.json, if there is a link to one in Settings.
struct DealProvider: TimelineProvider {
    private var filter: DealFilter { SharedSettings.shared.filter }

    func placeholder(in context: Context) -> DealEntry {
        DealEntry(date: Date(), snapshot: DealStore.shared.load(), filter: filter)
    }

    func getSnapshot(in context: Context, completion: @escaping (DealEntry) -> Void) {
        completion(placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DealEntry>) -> Void) {
        Task {
            let remote = SharedSettings.shared.remoteSource
            if let remote, let scan = try? await remote.fetchDeals(plan: .daily(now: Date()), onProgress: { _ in }) {
                // If the download or the save fails, the cache is still there to show.
                _ = try? DealStore.shared.adopt(scan)
            }
            let now = Date()
            let snapshot = DealStore.shared.load()
            let entries = WidgetSchedule.entryDates(snapshot: snapshot, filter: filter, now: now)
                .map { DealEntry(date: $0, snapshot: snapshot, filter: filter) }
            let reload = WidgetSchedule.nextReload(snapshot: snapshot, usesRemote: remote != nil, now: now)
            completion(Timeline(entries: entries, policy: .after(reload)))
        }
    }
}
