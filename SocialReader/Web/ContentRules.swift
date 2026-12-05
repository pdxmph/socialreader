import WebKit

/// The two content rule lists, compiled once each and cached for the life of the process.
enum ContentRules {
    /// Hidden extractor: nothing loads, from anywhere.
    static let blockEverything = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#
    /// Display view: every http(s) load is blocked; images arrive only through `socialreader-img:`.
    static let blockHTTP = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#

    private static var cache: [String: WKContentRuleList] = [:]

    static func list(identifier: String, json: String) async throws -> WKContentRuleList {
        if let hit = cache[identifier] { return hit }
        guard let list = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        cache[identifier] = list
        return list
    }

    static func blockEverythingList() async throws -> WKContentRuleList {
        try await list(identifier: "socialreader.block-everything.v1", json: blockEverything)
    }

    static func blockHTTPList() async throws -> WKContentRuleList {
        try await list(identifier: "socialreader.block-http.v1", json: blockHTTP)
    }
}
