import ReaderCore
import SocialSpecCore
import SwiftUI
import WebKit

/// What the display web view does with a navigation.
enum NavigationPolicy {
    enum Decision: Equatable { case allow, cancel, action(URL), route(URL) }

    static func decide(url: URL?, type: WKNavigationType, isMainFrame: Bool, expectingInitialLoad: Bool, currentURL: URL?) -> Decision {
        if type == .linkActivated, let url {
            if url.scheme?.lowercased() == "socialreader-action" { return .action(url) }
            if isMainFrame, url.fragment != nil, let current = currentURL, sameDocument(url, current) { return .allow }
            return .route(url)
        }
        // The one load we start ourselves: loadHTMLString into the main frame.
        if expectingInitialLoad, isMainFrame, type == .other { return .allow }
        return .cancel
    }
}

private func sameDocument(_ a: URL, _ b: URL) -> Bool {
    func base(_ u: URL) -> String? {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return nil }
        c.fragment = nil
        return c.string
    }
    return base(a) != nil && base(a) == base(b)
}

enum ReadingWebViewConfig {
    /// JavaScript off, every http(s) load blocked, images only through the scheme handler.
    static func make(imageHandler: ImageSchemeHandler) async throws -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.setURLSchemeHandler(imageHandler, forURLScheme: ImageSchemeHandler.scheme)
        config.userContentController.add(try await ContentRules.blockHTTPList())
        return config
    }
}

struct ReadingWebView: UIViewRepresentable {
    let html: String
    let baseURL: URL?
    let allowedImages: Set<URL>
    let router: LinkRouter
    var fetcher: any Fetching = ReaderCore.makeFetcher()
    let onRoute: (Route) -> Void
    let onAction: (URL) -> Void
    var onLoadFinished: (() -> Void)? = nil
    /// Text size as a multiple (0.8 to 1.6), applied without reloading the page, so the scroll position stays.
    var zoom: Double = 1
    /// The page's web content process died more often than a reload can fix; the page can't be shown.
    var onContentFailed: (() -> Void)? = nil

    /// What identifies the loaded document. Zoom is not part of it.
    var loadKey: String { "\(baseURL?.absoluteString ?? "")\u{0}\(html)" }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        context.coordinator.attach(to: host, parent: self)
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.update(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, UIScrollViewDelegate {
        private var parent: ReadingWebView?
        private weak var host: UIView?
        private var webView: WKWebView?
        private var building = false
        private var loadedKey: String?
        private var expectingInitialLoad = false
        private var loadedBase: URL?
        private var appliedZoom: Double?
        /// The zoom the current document's HTML was loaded with (see `withZoom`).
        private var loadedZoom: Double?
        /// Where to put the reader back once the current load finishes, and the restore it belongs to.
        private var pendingRestore: (y: CGFloat, generation: Int)?
        /// Bumped by every load and every user scroll; a restore whose generation is stale stops.
        private var restoreGeneration = 0
        private var reloadBudget = ReloadBudget()
        /// Reloads started after a crashed web content process (tests read it).
        private(set) var reloadsAttempted = 0

        /// The web view, once built (tests use it).
        var currentWebView: WKWebView? { webView }

        func attach(to host: UIView, parent: ReadingWebView) {
            self.host = host
            self.parent = parent
            build()
        }

        func update(parent: ReadingWebView) {
            self.parent = parent
            if let webView {
                applyZoom(webView)
                loadIfNeeded()
            }
        }

        /// The web view is created only after the rule list is installed, so nothing loads unprotected.
        private func build() {
            guard !building, let parent else { return }
            building = true
            let handler = ImageSchemeHandler(allowedImages: parent.allowedImages, fetcher: parent.fetcher)
            Task { @MainActor in
                guard let config = try? await ReadingWebViewConfig.make(imageHandler: handler), let host = self.host else {
                    self.building = false
                    return
                }
                let wv = WKWebView(frame: host.bounds, configuration: config)
                wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                wv.navigationDelegate = self
                wv.scrollView.delegate = self
                wv.isOpaque = false
                wv.backgroundColor = .clear
                host.addSubview(wv)
                self.webView = wv
                self.handler = handler
                self.loadIfNeeded()
            }
        }
        private var handler: ImageSchemeHandler?

        private func loadIfNeeded() {
            guard let parent, let webView else { return }
            let key = parent.loadKey
            guard key != loadedKey else { return }
            // A restyle of the same page (a theme change) keeps the reader's place, measured from the top of the
            // document (contentOffset also counts the area under the navigation bar).
            let generation = beginRestore()
            if loadedKey != nil, loadedBase == parent.baseURL {
                let sv = webView.scrollView
                pendingRestore = (Self.documentScrollY(contentOffsetY: sv.contentOffset.y, insetTop: sv.adjustedContentInset.top),
                                  generation)
            } else {
                pendingRestore = nil
            }
            loadedKey = key
            loadedBase = parent.baseURL
            // The allow-list is fixed per web view: a new page gets a new handler.
            if let handler, !handler.matches(parent.allowedImages) {
                rebuild()
                return
            }
            expectingInitialLoad = true
            appliedZoom = parent.zoom   // the new document is loaded at this size (see withZoom)
            loadedZoom = parent.zoom
            webView.loadHTMLString(Self.withZoom(parent.html, parent.zoom), baseURL: parent.baseURL)
        }

        /// The page's own `--zoom` starts at the current size, so the first paint is already right.
        /// It's added here, after the load key is taken, so it never forces a reload.
        nonisolated static func withZoom(_ html: String, _ zoom: Double) -> String {
            guard zoom.isFinite, let r = html.range(of: "<html") else { return html }
            return html.replacingCharacters(in: r, with: "<html style=\"--zoom:\(zoomValue(zoom))\"")
        }

        nonisolated static func zoomValue(_ zoom: Double) -> String { String(format: "%.2f", min(max(zoom, 0.8), 1.6)) }

        /// Text size is the root `--zoom`, set from the app (page JavaScript stays off; this script is ours, run in the
        /// app's own content world). It reflows in place, so the page isn't reloaded. `pageZoom` was tried first:
        /// it doesn't shrink the layout width, so text ran off the right edge. `then` runs after the script, once layout settles.
        private func applyZoom(_ wv: WKWebView, then: (() -> Void)? = nil) {
            guard let z = parent?.zoom, z.isFinite else { then?(); return }
            if z == appliedZoom { then?(); return }
            appliedZoom = z
            let js = "document.documentElement.style.setProperty('--zoom','\(Self.zoomValue(z))')"
            wv.evaluateJavaScript(js, in: nil, in: .defaultClient) { _ in
                DispatchQueue.main.async { then?() }
            }
        }

        private func rebuild() {
            webView?.removeFromSuperview()
            webView = nil
            handler = nil
            building = false
            loadedKey = nil
            build()
        }

        // MARK: Restoring the reader's place

        /// Starts a new restore generation: anything still trying to restore an older one stops.
        @discardableResult func beginRestore() -> Int {
            restoreGeneration += 1
            return restoreGeneration
        }

        func isCurrentRestore(_ generation: Int) -> Bool { generation == restoreGeneration }

        /// The reader took over: a pending or running restore must not pull the page back.
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            beginRestore()
        }

        /// The document's own scroll position (what `window.scrollY` reports) for a native content offset.
        nonisolated static func documentScrollY(contentOffsetY: CGFloat, insetTop: CGFloat) -> CGFloat {
            max(0, contentOffsetY + insetTop)
        }

        /// Puts the reader back where they were. WebKit drops a native `contentOffset` set before the new document has
        /// laid out, so the page is asked to scroll itself (the app's own script, once layout has the new height).
        /// Each retry first checks that no newer load or user scroll has taken over.
        private func restore(_ y: CGFloat, generation: Int, in webView: WKWebView, attempts: Int) {
            guard isCurrentRestore(generation) else { return }
            webView.evaluateJavaScript("window.scrollTo(0, \(Int(y))); window.scrollY", in: nil, in: .defaultClient) { [weak self] result in
                var landed = false
                if case .success(let v) = result, let got = (v as? NSNumber)?.doubleValue { landed = abs(got - y) <= 1 }
                guard !landed, attempts > 0 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak webView] in
                    if let self, let webView { self.restore(y, generation: generation, in: webView, attempts: attempts - 1) }
                }
            }
        }

        // MARK: WKNavigationDelegate

        /// WebKit's content process died (memory pressure, a crash): load the page again rather than leave it blank,
        /// at most twice per page. After that the page is reported as failed (`onContentFailed`) and left alone.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard let key = loadedKey ?? parent?.loadKey else { return }
            guard reloadBudget.consume(for: key) else {
                parent?.onContentFailed?()
                return
            }
            reloadsAttempted += 1
            loadedKey = nil
            loadIfNeeded()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // The document was loaded at `loadedZoom`. A change made while it loaded went to the old document, so the
            // current size is applied whenever it differs, and the reader's place comes back only after that reflow.
            let pending = pendingRestore
            pendingRestore = nil
            let finish = { [weak self, weak webView] in
                if let self, let pending, let webView {
                    self.restore(pending.y, generation: pending.generation, in: webView, attempts: 20)
                }
                self?.parent?.onLoadFinished?()
            }
            appliedZoom = loadedZoom
            if let z = parent?.zoom, z.isFinite, z != loadedZoom {
                applyZoom(webView, then: finish)
            } else if pending != nil {
                // Re-assert and wait one layout pass before restoring.
                appliedZoom = nil
                applyZoom(webView, then: finish)
            } else {
                finish()
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            let decision = NavigationPolicy.decide(url: navigationAction.request.url, type: navigationAction.navigationType,
                                                   isMainFrame: navigationAction.targetFrame?.isMainFrame ?? false,
                                                   expectingInitialLoad: expectingInitialLoad, currentURL: webView.url)
            switch decision {
            case .allow:
                expectingInitialLoad = false
                decisionHandler(.allow)
            case .cancel:
                decisionHandler(.cancel)
            case .action(let url):
                decisionHandler(.cancel)
                parent?.onAction(url)
            case .route(let url):
                decisionHandler(.cancel)
                if let parent { parent.onRoute(parent.router.route(url)) }
            }
        }
    }
}
