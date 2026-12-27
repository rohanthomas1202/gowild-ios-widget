import Foundation

/// Settings in the App Group's defaults, so the widget follows the app's filters.
struct SharedSettings {
    static let shared = SharedSettings(defaults: AppGroup.identifier.flatMap(UserDefaults.init) ?? .standard)

    let defaults: UserDefaults

    private enum Key {
        static let origin = "filter.origin"
        static let nonstopOnly = "filter.nonstopOnly"
        static let maxPrice = "filter.maxPrice"
        static let remoteAddress = "remoteJSONAddress"
        static let skipScanOnLaunch = "skipScanOnLaunch"
        static let lastScanEnded = "lastScanEnded"
        static let notifies = "notifiesAboutDeals"
        static let notifiedDeals = "notifiedDealIDs"
    }

    var filter: DealFilter {
        get {
            DealFilter(
                origin: defaults.string(forKey: Key.origin).flatMap(DealFilter.Origin.init) ?? .both,
                nonstopOnly: defaults.bool(forKey: Key.nonstopOnly),
                maxPrice: defaults.object(forKey: Key.maxPrice) as? Double)
        }
        nonmutating set {
            defaults.set(newValue.origin.rawValue, forKey: Key.origin)
            defaults.set(newValue.nonstopOnly, forKey: Key.nonstopOnly)
            defaults.set(newValue.maxPrice, forKey: Key.maxPrice)
        }
    }

    /// Empty when the phone does its own scans.
    var remoteAddress: String {
        get { defaults.string(forKey: Key.remoteAddress) ?? "" }
        nonmutating set { defaults.set(newValue, forKey: Key.remoteAddress) }
    }

    var remoteSource: RemoteJSONSource? { RemoteJSONSource(address: remoteAddress) }

    var scansOnLaunch: Bool {
        get { !defaults.bool(forKey: Key.skipScanOnLaunch) }
        nonmutating set { defaults.set(!newValue, forKey: Key.skipScanOnLaunch) }
    }

    /// When this phone's last scan of Frontier finished, failed or was cancelled.
    var lastScanEnded: Date? {
        get { defaults.object(forKey: Key.lastScanEnded) as? Date }
        nonmutating set { defaults.set(newValue, forKey: Key.lastScanEnded) }
    }

    var notifies: Bool {
        get { defaults.bool(forKey: Key.notifies) }
        nonmutating set { defaults.set(newValue, forKey: Key.notifies) }
    }

    /// Deals already announced, so a second scan doesn't repeat them.
    var notifiedDeals: Set<String> {
        get { Set(defaults.stringArray(forKey: Key.notifiedDeals) ?? []) }
        nonmutating set { defaults.set(Array(newValue), forKey: Key.notifiedDeals) }
    }
}
