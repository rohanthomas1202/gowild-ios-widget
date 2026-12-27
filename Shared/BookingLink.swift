import Foundation

/// Frontier's public results page. The scan reads it, and a tap on a deal opens it.
enum BookingLink {
    static func url(for route: RouteJob) -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "booking.flyfrontier.com"
        parts.path = "/Flight/InternalSelect"
        parts.queryItems = [
            URLQueryItem(name: "o1", value: route.origin),
            URLQueryItem(name: "d1", value: route.dest),
            URLQueryItem(name: "dd1", value: route.date),
            URLQueryItem(name: "ADT", value: "1"),
            URLQueryItem(name: "mon", value: "true"),
            URLQueryItem(name: "promo", value: ""),
        ]
        return parts.url!
    }

    /// Widget taps arrive in the app as a URL. Only this page is handed on to the browser.
    static func isBookingPage(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "booking.flyfrontier.com" && url.path == "/Flight/InternalSelect"
    }
}
