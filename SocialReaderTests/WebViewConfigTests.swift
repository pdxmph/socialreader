import Foundation
import Testing
import WebKit
import ReaderCore
import SocialSpecCore
@testable import SocialReader

private final class RecordingFetcher: Fetching, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requested: [URL] = []
    var body: Data?
    func get(_ url: URL, headers: [String: String]) async -> FetchResult {
        lock.lock(); requested.append(url); lock.unlock()
        return FetchResult(status: body == nil ? 500 : 200, body: body, finalURL: url, contentType: "image/png")
    }
}

@MainActor
struct WebViewConfigTests {
    let listed = URL(string: "https://example.com/a.png")!

    @Test func displayConfigHasJavaScriptOff() async throws {
        let handler = ImageSchemeHandler(allowedImages: [listed], fetcher: RecordingFetcher())
        let config = try await ReadingWebViewConfig.make(imageHandler: handler)
        #expect(config.defaultWebpagePreferences.allowsContentJavaScript == false)
        #expect(config.urlSchemeHandler(forURLScheme: "socialreader-img") != nil)
        #expect(config.websiteDataStore.isPersistent == false)
        #expect(ContentRules.blockHTTP == #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#)
    }

    @Test func imageHandlerRefusesUnlistedURL() async throws {
        let fetcher = RecordingFetcher()
        let handler = ImageSchemeHandler(allowedImages: [listed], fetcher: fetcher)
        let enc = "https%3A%2F%2Fevil%2Eexample%2Fa%2Epng"
        let url = try #require(URL(string: "socialreader-img:\(enc)"))
        #expect(handler.allowedURL(for: url) == nil)
        #expect(await handler.image(for: url) == nil)
        #expect(fetcher.requested.isEmpty)
    }

    @Test func imageHandlerDecodesOnceAndMatchesListed() throws {
        let handler = ImageSchemeHandler(allowedImages: [listed], fetcher: RecordingFetcher())
        let ok = try #require(URL(string: "socialreader-img:https%3A%2F%2Fexample%2Ecom%2Fa%2Epng"))
        #expect(handler.allowedURL(for: ok) == listed)
        // Double-encoded must not match: it decodes once to a string that still has escapes.
        let twice = try #require(URL(string: "socialreader-img:https%253A%252F%252Fexample%252Ecom%252Fa%252Epng"))
        #expect(handler.allowedURL(for: twice) == nil)
        let other = try #require(URL(string: "other:https%3A%2F%2Fexample%2Ecom%2Fa%2Epng"))
        #expect(handler.allowedURL(for: other) == nil)
    }

    @Test func listedImageIsFetchedAndDecodedAtMost1600() async throws {
        // 2000x10 PNG
        let png = try makePNG(width: 2000, height: 10)
        let fetcher = RecordingFetcher(); fetcher.body = png
        let handler = ImageSchemeHandler(allowedImages: [listed], fetcher: fetcher)
        let url = try #require(URL(string: "socialreader-img:https%3A%2F%2Fexample%2Ecom%2Fa%2Epng"))
        let out = try #require(await handler.image(for: url))
        #expect(out.mime == "image/png" || out.mime == "image/jpeg")
        let src = try #require(CGImageSourceCreateWithData(out.data as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        #expect((props[kCGImagePropertyPixelWidth] as? Int ?? 9999) <= 1600)
    }

    @Test func navigationPolicy() throws {
        let action = try #require(URL(string: "socialreader-action:follow?site=https%3A%2F%2Fa%2Eexample"))
        let web = try #require(URL(string: "https://example.com/x"))
        #expect(NavigationPolicy.decide(url: action, type: .linkActivated, isMainFrame: true, expectingInitialLoad: false) == .action(action))
        #expect(NavigationPolicy.decide(url: web, type: .linkActivated, isMainFrame: true, expectingInitialLoad: false) == .route(web))
        #expect(NavigationPolicy.decide(url: web, type: .other, isMainFrame: true, expectingInitialLoad: true) == .allow)
        #expect(NavigationPolicy.decide(url: web, type: .other, isMainFrame: true, expectingInitialLoad: false) == .cancel)
        #expect(NavigationPolicy.decide(url: web, type: .other, isMainFrame: false, expectingInitialLoad: true) == .cancel)
        #expect(NavigationPolicy.decide(url: action, type: .formSubmitted, isMainFrame: true, expectingInitialLoad: false) == .cancel)
    }
}

import ImageIO
import UniformTypeIdentifiers

private func makePNG(width: Int, height: Int) throws -> Data {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let img = try #require(ctx.makeImage())
    let data = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
    return data as Data
}
