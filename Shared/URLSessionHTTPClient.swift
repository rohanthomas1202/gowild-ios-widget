import Foundation

struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    init(timeout: TimeInterval, headers: [String: String] = [:]) {
        // Ephemeral: cookies last for one scan, and nothing from Frontier is kept on disk.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = headers
        session = URLSession(configuration: configuration)
    }

    /// For Frontier's page: the headers and timeout reference/gowild_fetch.py sends.
    static func frontier() -> URLSessionHTTPClient {
        URLSessionHTTPClient(timeout: 45, headers: [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
                + "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
            "Accept-Language": "en-US",
        ])
    }

    func get(_ url: URL) async throws -> HTTPResponse {
        let (body, response) = try await session.data(from: url)
        return HTTPResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: body)
    }
}
