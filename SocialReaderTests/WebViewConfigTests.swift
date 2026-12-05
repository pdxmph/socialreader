import Foundation
import Testing
import WebKit
import Network
import SwiftUI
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

private final class HitCounter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func increment() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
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

    @Test func oversizedImageIsRefusedBeforeDecoding() throws {
        let big = try makePNG(width: 8000, height: 7000)   // 56 MP
        #expect(ImageSchemeHandler.reencode(big) == nil)
        #expect(ImageSchemeHandler.reencode(try makePNG(width: 40, height: 40)) != nil)
    }

    /// The real display path: page HTML with loopback loads that must be blocked, plus one listed image.
    @Test(.timeLimit(.minutes(1))) func displayViewBlocksNetworkAndServesOnlyListedImage() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let hits = HitCounter()
        listener.newConnectionHandler = { conn in hits.increment(); conn.cancel() }
        let ready = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { state in
            if case .ready = state, let port = listener.port?.rawValue { ready.continuation.yield(port) }
        }
        listener.start(queue: .global())
        var port: UInt16 = 0
        for await p in ready.stream { port = p; break }
        defer { listener.cancel() }

        let fetcher = RecordingFetcher(); fetcher.body = try makePNG(width: 40, height: 40)
        let enc = "https%3A%2F%2Fexample%2Ecom%2Fa%2Epng"
        let html = """
        <html><head><style>body{background:url(http://127.0.0.1:\(port)/y.png)}</style></head><body>
        <img src="http://127.0.0.1:\(port)/x.png"><img src="socialreader-img:\(enc)"><p>hi</p></body></html>
        """
        let finished = AsyncStream<Void>.makeStream()
        let view = ReadingWebView(html: html, baseURL: URL(string: "https://example.com/post"), allowedImages: [listed],
                                  router: LinkRouter(known: []), fetcher: fetcher,
                                  onRoute: { _ in }, onAction: { _ in }, onLoadFinished: { finished.continuation.yield() })
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        let coordinator = view.makeCoordinator()
        coordinator.attach(to: host, parent: view)
        var didFinish = false
        for await _ in finished.stream { didFinish = true; break }
        #expect(didFinish)
        for _ in 0..<50 where fetcher.requested.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(500))
        #expect(fetcher.requested == [listed])
        #expect(hits.value == 0)
    }

    /// An allow-listed image on the phone's own network is never fetched.
    @Test func imageHandlerRefusesLocalHosts() async throws {
        let fetcher = RecordingFetcher(); fetcher.body = try makePNG(width: 4, height: 4)
        let local = [URL(string: "http://192.168.1.1/a.png")!, URL(string: "https://localhost/a.png")!,
                     URL(string: "https://printer.local/a.png")!, URL(string: "http://[::1]/a.png")!]
        let handler = ImageSchemeHandler(allowedImages: Set(local), fetcher: fetcher)
        for u in local {
            let enc = try #require(u.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
            let url = try #require(URL(string: "socialreader-img:\(enc)"))
            #expect(handler.allowedURL(for: url) == u)
            #expect(await handler.image(for: url) == nil)
        }
        #expect(fetcher.requested.isEmpty)
    }

    /// Loads `html` in a real display web view and waits for the first finish.
    private func loaded(_ html: String, zoom: Double = 1) async -> (ReadingWebView.Coordinator, AsyncStream<Void>.Iterator) {
        let finished = AsyncStream<Void>.makeStream()
        let view = ReadingWebView(html: html, baseURL: URL(string: "https://example.com/post"), allowedImages: [],
                                  router: LinkRouter(known: []), fetcher: RecordingFetcher(),
                                  onRoute: { _ in }, onAction: { _ in },
                                  onLoadFinished: { finished.continuation.yield() }, zoom: zoom)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        let host = UIView(frame: window.bounds)
        window.addSubview(host)
        window.isHidden = false
        let coordinator = view.makeCoordinator()
        coordinator.attach(to: host, parent: view)
        var it = finished.stream.makeAsyncIterator()
        _ = await it.next()
        return (coordinator, it)
    }

    private func view(_ html: String, zoom: Double, finished: @escaping () -> Void = {}) -> ReadingWebView {
        ReadingWebView(html: html, baseURL: URL(string: "https://example.com/post"), allowedImages: [],
                       router: LinkRouter(known: []), fetcher: RecordingFetcher(),
                       onRoute: { _ in }, onAction: { _ in }, onLoadFinished: finished, zoom: zoom)
    }

    /// When WebKit's content process dies, the page is loaded again rather than left blank.
    @Test(.timeLimit(.minutes(1))) func contentProcessTerminationReloads() async throws {
        var (coordinator, finishes) = await loaded("<html><body><p>hi</p></body></html>")
        let wv = try #require(coordinator.currentWebView)
        coordinator.webViewWebContentProcessDidTerminate(wv)
        _ = await finishes.next()
        let text = try await wv.evaluateJavaScript("document.body.innerText", in: nil, contentWorld: .defaultClient) as? String
        #expect(text == "hi")
    }

    /// A text-size change made while the page is still loading isn't lost when the new document replaces the old.
    @Test(.timeLimit(.minutes(1))) func zoomChangedDuringLoadIsAppliedAtFinish() async throws {
        let finished = AsyncStream<Void>.makeStream()
        let html = "<html><body><p>hi</p></body></html>"
        let first = view(html, zoom: 1, finished: { finished.continuation.yield() })
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        let coordinator = first.makeCoordinator()
        coordinator.attach(to: host, parent: first)
        // Wait until the web view exists and the load has started, then change the size before it finishes.
        for _ in 0..<200 where coordinator.currentWebView?.isLoading != true { try await Task.sleep(for: .milliseconds(5)) }
        coordinator.update(parent: view(html, zoom: 1.4, finished: { finished.continuation.yield() }))
        var it = finished.stream.makeAsyncIterator()
        _ = await it.next()
        let wv = try #require(coordinator.currentWebView)
        var zoom = ""
        for _ in 0..<40 {
            zoom = (try? await wv.evaluateJavaScript("document.documentElement.style.getPropertyValue('--zoom')",
                                                     in: nil, contentWorld: .defaultClient) as? String) ?? ""
            if zoom == "1.40" { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(zoom == "1.40")
    }

    /// A drag that starts while a restyled page is reloading wins over the pending scroll restore.
    @Test func userScrollCancelsAPendingRestore() {
        let c = ReadingWebView.Coordinator()
        let g = c.beginRestore()
        #expect(c.isCurrentRestore(g))
        c.scrollViewWillBeginDragging(UIScrollView())
        #expect(!c.isCurrentRestore(g))
        let g2 = c.beginRestore()
        #expect(c.isCurrentRestore(g2) && !c.isCurrentRestore(g))
    }

    /// The reader's place is measured from the top of the document, not from under the navigation bar.
    @Test func documentScrollIgnoresTheTopInset() {
        #expect(ReadingWebView.Coordinator.documentScrollY(contentOffsetY: -100, insetTop: 100) == 0)
        #expect(ReadingWebView.Coordinator.documentScrollY(contentOffsetY: 400, insetTop: 100) == 500)
    }

    @Test func navigationPolicy() throws {
        let action = try #require(URL(string: "socialreader-action:follow?site=https%3A%2F%2Fa%2Eexample"))
        let web = try #require(URL(string: "https://example.com/x"))
        #expect(NavigationPolicy.decide(url: action, type: .linkActivated, isMainFrame: true, expectingInitialLoad: false, currentURL: nil) == .action(action))
        #expect(NavigationPolicy.decide(url: web, type: .linkActivated, isMainFrame: true, expectingInitialLoad: false, currentURL: nil) == .route(web))
        #expect(NavigationPolicy.decide(url: web, type: .other, isMainFrame: true, expectingInitialLoad: true, currentURL: nil) == .allow)
        #expect(NavigationPolicy.decide(url: web, type: .other, isMainFrame: true, expectingInitialLoad: false, currentURL: nil) == .cancel)
        #expect(NavigationPolicy.decide(url: web, type: .other, isMainFrame: false, expectingInitialLoad: true, currentURL: nil) == .cancel)
        let page = try #require(URL(string: "https://example.com/post"))
        let frag = try #require(URL(string: "https://example.com/post#fn1"))
        #expect(NavigationPolicy.decide(url: frag, type: .linkActivated, isMainFrame: true, expectingInitialLoad: false, currentURL: page) == .allow)
        #expect(NavigationPolicy.decide(url: frag, type: .linkActivated, isMainFrame: true, expectingInitialLoad: false, currentURL: web) == .route(frag))
        #expect(NavigationPolicy.decide(url: page, type: .linkActivated, isMainFrame: true, expectingInitialLoad: false, currentURL: page) == .route(page))
        #expect(NavigationPolicy.decide(url: action, type: .formSubmitted, isMainFrame: true, expectingInitialLoad: false, currentURL: nil) == .cancel)
    }

    @Test func zoomChangeDoesNotChangeLoadKey() {
        func view(_ zoom: Double) -> ReadingWebView {
            ReadingWebView(html: "<p>x</p>", baseURL: URL(string: "https://example.com/p"), allowedImages: [],
                           router: LinkRouter(known: []), onRoute: { _ in }, onAction: { _ in }, zoom: zoom)
        }
        #expect(view(1).loadKey == view(1.4).loadKey)
    }

    @Test func withZoomAddsVariableToHtmlTagOnly() {
        let out = ReadingWebView.Coordinator.withZoom("<!doctype html><html lang=\"en\"><body><html></body></html>", 1.3)
        #expect(out.contains("<html style=\"--zoom:1.30\" lang=\"en\">"))
        #expect(out.components(separatedBy: "--zoom").count == 2)
        #expect(ReadingWebView.Coordinator.withZoom("<html>", .nan) == "<html>")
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
