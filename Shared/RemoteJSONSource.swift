import Foundation

/// Downloads one ready-made deals.json, such as the one .github/workflows/scan.yml publishes.
struct RemoteJSONSource: DealSource {
    let url: URL
    var client: HTTPClient = URLSessionHTTPClient(timeout: 15)

    /// nil unless the text is a complete https address.
    init?(address: String, client: HTTPClient? = nil) {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
        self.url = url
        if let client { self.client = client }
    }

    func fetchDeals(
        plan: ScanPlan, onProgress: @escaping @Sendable (ScanProgress) async -> Void
    ) async throws -> DealSnapshot {
        let response: HTTPResponse
        do {
            response = try await client.get(url)
        } catch {
            try Task.checkCancellation()
            throw DealSourceError(error)
        }
        guard response.status == 200 else { throw DealSourceError.httpStatus(response.status) }
        guard let snapshot = try? JSONDecoder().decode(DealSnapshot.self, from: response.body) else {
            throw DealSourceError.notDealsJSON
        }
        return snapshot
    }
}
