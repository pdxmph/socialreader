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

        func attach(to host: UIView, parent: ReadingWebView) {
            self.host = host
            self.parent = parent
            build()
        }

        func update(parent: ReadingWebView) {
            self.parent = parent
            if webView != nil { loadIfNeeded() }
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
            let key = "\(parent.baseURL?.absoluteString ?? "")\u{0}\(parent.html)"
            guard key != loadedKey else { return }
            loadedKey = key
            // The allow-list is fixed per web view: a new page gets a new handler.
            if let handler, !handler.matches(parent.allowedImages) {
                rebuild()
                return
            }
            expectingInitialLoad = true
            webView.loadHTMLString(parent.html, baseURL: parent.baseURL)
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
