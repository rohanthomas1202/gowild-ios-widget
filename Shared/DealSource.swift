import Foundation

/// Somewhere a full set of deals can come from.
protocol DealSource: Sendable {
    /// Throws `CancellationError` when the task is cancelled, or a `DealSourceError`.
    func fetchDeals(
        plan: ScanPlan, onProgress: @escaping @Sendable (ScanProgress) async -> Void
    ) async throws -> DealSnapshot
}

struct ScanProgress: Sendable {
    /// The route being checked now; nil once the last one is done.
    var current: RouteJob?
    var completed: Int
    var total: Int
    /// Frontier returned nothing for `current`, and the scan is waiting to ask once more.
    var isWaitingToRetry = false
    var partial: DealSnapshot
}

enum DealSourceError: Error, Equatable {
    case offline
    case httpStatus(Int)
    case notDealsJSON
    case network(String)

    init(_ error: Error) {
        if let error = error as? DealSourceError {
            self = error
        } else if let error = error as? URLError,
                  [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(error.code) {
            self = .offline
        } else {
            self = .network(error.localizedDescription)
        }
    }
}

struct HTTPResponse: Sendable {
    let status: Int
    let body: Data
}

/// The one network call the sources need, so tests can answer it without a network.
protocol HTTPClient: Sendable {
    func get(_ url: URL) async throws -> HTTPResponse
}
