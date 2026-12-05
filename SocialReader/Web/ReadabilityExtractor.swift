import Foundation
import ReaderCore
import SocialSpecCore
import SwiftSoup
import WebKit

/// Mozilla Readability.js run in a hidden, non-persistent web view with every load blocked.
/// Only the extracted text crosses back; the web view is released afterwards.
final class ReadabilityExtractor: ArticleExtracting {
    static let timeout: Duration = .seconds(10)
    static let minTextLength = 400

    nonisolated init() {}

    nonisolated func extract(html: String, url: URL) async -> ExtractedArticle? {
        await Deadline.run(Self.timeout) { await Self.run(html: html, url: url) }.flatMap { $0 }
    }

    static func makeConfiguration() async throws -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // Page scripts never run. Our own scripts run through evaluateJavaScript, which this setting doesn't affect.
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.userContentController.add(try await ContentRules.blockEverythingList())
        return config
    }

    private static func script(_ name: String) -> String? {
        guard let u = Bundle.main.url(forResource: name, withExtension: "js") else { return nil }
        return try? String(contentsOf: u, encoding: .utf8)
    }

    /// Drops scripts (except JSON-LD data blocks), `<link>`, and `<meta http-equiv>` / `<meta charset>` before the
    /// page is loaded. `meta[name]` and `meta[property]` stay so Readability can read bylines and titles; with page
    /// JavaScript off they are inert. Nil when the HTML can't be parsed.
    nonisolated static func stripped(_ html: String) -> String? {
        guard let doc = try? SwiftSoup.parse(html) else { return nil }
        guard (try? doc.select(#"script:not([type="application/ld+json"]), link, meta[http-equiv], meta[charset]"#).remove()) != nil else { return nil }
        return try? doc.outerHtml()
    }

    static let maxElemsToParse = 20_000
    private static let world = WKContentWorld.world(name: "readability")

    @MainActor
    private static func run(html: String, url: URL) async -> ExtractedArticle? {
        guard let clean = stripped(html), let readability = script("Readability"), let readerable = script("Readability-readerable"),
              let config = try? await makeConfiguration() else { return nil }
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 1200), configuration: config)
        let loader = LoadWaiter()
        wv.navigationDelegate = loader
        defer { wv.navigationDelegate = nil; wv.stopLoading() }

        let loaded = await withTaskCancellationHandler {
            await loader.load(wv, html: clean, baseURL: url)
        } onCancel: {
            Task { @MainActor in loader.cancel(wv) }
        }
        guard loaded, !Task.isCancelled else { return nil }
        do {
            _ = try await wv.evaluateJavaScript(readability, in: nil, contentWorld: world)
            _ = try await wv.evaluateJavaScript(readerable, in: nil, contentWorld: world)
            guard !Task.isCancelled else { return nil }
            let js = """
            (function(){
              if (!isProbablyReaderable(document)) return null;
              var a = new Readability(document.cloneNode(true), {maxElemsToParse: \(maxElemsToParse)}).parse();
              if (!a) return null;
              return JSON.stringify({title: a.title, byline: a.byline, content: a.content, textContent: a.textContent});
            })()
            """
            guard let json = try await wv.evaluateJavaScript(js, in: nil, contentWorld: world) as? String else { return nil }
            return parse(json)
        } catch {
            return nil
        }
    }

    nonisolated static func parse(_ json: String) -> ExtractedArticle? {
        struct Out: Decodable { var title: String?; var byline: String?; var content: String?; var textContent: String? }
        guard let out = try? JSONDecoder().decode(Out.self, from: Data(json.utf8)),
              let content = out.content, !content.isEmpty,
              (out.textContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count >= minTextLength else { return nil }
        func clean(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t?.isEmpty ?? true) ? nil : t
        }
        return ExtractedArticle(title: clean(out.title), byline: clean(out.byline), html: content)
    }
}

@MainActor
private final class LoadWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Bool, Never>?
    private var firstNavigationSeen = false
    private var cancelled = false

    func load(_ wv: WKWebView, html: String, baseURL: URL) async -> Bool {
        await withCheckedContinuation { c in
            if cancelled { c.resume(returning: false); return }
            continuation = c
            wv.loadHTMLString(html, baseURL: baseURL)
        }
    }
    func cancel(_ wv: WKWebView) { cancelled = true; wv.stopLoading(); finish(false) }
    private func finish(_ ok: Bool) { continuation?.resume(returning: ok); continuation = nil }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false) }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // Only the load we started; anything after it (redirects, frames, links) is refused.
        guard !firstNavigationSeen else { decisionHandler(.cancel); return }
        firstNavigationSeen = true
        decisionHandler(.allow)
    }
}
