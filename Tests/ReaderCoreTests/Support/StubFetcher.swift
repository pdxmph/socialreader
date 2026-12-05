import Foundation
import SocialSpecCore

struct StubResponse {
    var status: Int = 200
    var body: String
    var contentType: String = "text/plain"
    var finalURL: String? = nil
    var headers: [String: String] = [:]
    var delay: Duration? = nil
}

/// A `Fetching` that answers from a table keyed by absolute URL; anything else is a 404.
final class StubFetcher: Fetching, @unchecked Sendable {
    private let routes: [String: StubResponse]
    private let lock = NSLock()
    private var _requested: [URL] = []
    private var _requestedHeaders: [URL: [String: String]] = [:]
    private let networkFailure: Bool
    private var inFlight = 0
    private var _maxInFlight = 0
    var maxInFlight: Int { lock.withLock { _maxInFlight } }

    var requested: [URL] { lock.withLock { _requested } }
    var requestedHeaders: [URL: [String: String]] { lock.withLock { _requestedHeaders } }

    /// With `networkFailure`, an unrouted URL fails like a dropped connection (status 0) instead of a 404.
    init(_ routes: [String: StubResponse], networkFailure: Bool = false) {
        self.routes = routes
        self.networkFailure = networkFailure
    }

    func get(_ url: URL, headers: [String: String]) async -> FetchResult {
        lock.withLock {
            _requested.append(url); _requestedHeaders[url] = headers
            inFlight += 1; _maxInFlight = max(_maxInFlight, inFlight)
        }
        defer { lock.withLock { inFlight -= 1 } }
        if let delay = routes[url.absoluteString]?.delay { try? await Task.sleep(for: delay) }
        guard let r = routes[url.absoluteString] else {
            if networkFailure { return FetchResult(status: 0, body: nil, finalURL: url, contentType: "") }
            return FetchResult(status: 404, body: Data(), finalURL: url, contentType: "text/html")
        }
        return FetchResult(status: r.status, body: Data(r.body.utf8),
                           finalURL: r.finalURL.flatMap(URL.init(string:)) ?? url,
                           contentType: r.contentType, headers: r.headers)
    }
}
