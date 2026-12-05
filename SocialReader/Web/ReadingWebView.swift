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
    final class Coordinator: NSObject, WKNavigationDelegate {
        private var parent: ReadingWebView?
        private weak var host: UIView?
        private var webView: WKWebView?
        private var building = false
        private var loadedKey: String?
        private var expectingInitialLoad = false
        private var loadedBase: URL?
        private var appliedZoom: Double?
        private var restoreOffset: CGPoint?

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
            // A restyle of the same page (a theme change) keeps the reader's place.
            restoreOffset = (loadedKey != nil && loadedBase == parent.baseURL) ? webView.scrollView.contentOffset : nil
            loadedKey = key
            loadedBase = parent.baseURL
            // The allow-list is fixed per web view: a new page gets a new handler.
            if let handler, !handler.matches(parent.allowedImages) {
                rebuild()
                return
            }
            expectingInitialLoad = true
            appliedZoom = nil   // a new document starts at the stylesheet's size
            webView.loadHTMLString(parent.html, baseURL: parent.baseURL)
        }

        /// Text size is the root font size, set from the app (page JavaScript stays off; `evaluateJavaScript` is ours).
        /// It reflows in place, so the page isn't reloaded and the scroll position stays. `pageZoom` was tried first:
        /// it doesn't shrink the layout width, so text ran off the right edge.
        private func applyZoom(_ wv: WKWebView) {
            let z = min(max(parent?.zoom ?? 1, 0.8), 1.6)
            guard z != appliedZoom else { return }
            appliedZoom = z
            let pct = String(format: "%.0f", z * 100)
            wv.evaluateJavaScript("document.documentElement.style.setProperty('font-size','\(pct)%','important')", completionHandler: nil)
        }

        private func rebuild() {
            webView?.removeFromSuperview()
            webView = nil
            handler = nil
            building = false
            loadedKey = nil
            build()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            appliedZoom = nil
            applyZoom(webView)
            if let offset = restoreOffset {
                restoreOffset = nil
                webView.scrollView.setContentOffset(offset, animated: false)
            }
            parent?.onLoadFinished?()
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
