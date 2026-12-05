import Foundation
import ReaderCore
import SocialSpecCore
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
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.userContentController.add(try await ContentRules.blockEverythingList())
        return config
    }

    private static func script(_ name: String) -> String? {
        guard let u = Bundle.main.url(forResource: name, withExtension: "js") else { return nil }
        return try? String(contentsOf: u, encoding: .utf8)
    }

    @MainActor
    private static func run(html: String, url: URL) async -> ExtractedArticle? {
        guard let readability = script("Readability"), let readerable = script("Readability-readerable"),
              let config = try? await makeConfiguration() else { return nil }
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 1200), configuration: config)
        let loader = LoadWaiter()
        wv.navigationDelegate = loader
        defer { wv.navigationDelegate = nil; wv.stopLoading() }

        guard await loader.load(wv, html: html, baseURL: url) else { return nil }
        do {
            _ = try await wv.evaluateJavaScript(readability)
            _ = try await wv.evaluateJavaScript(readerable)
            let js = """
            (function(){
              if (!isProbablyReaderable(document)) return null;
              var a = new Readability(document.cloneNode(true)).parse();
              if (!a) return null;
              return JSON.stringify({title: a.title, byline: a.byline, content: a.content, textContent: a.textContent});
            })()
            """
            guard let json = try await wv.evaluateJavaScript(js) as? String else { return nil }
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

    func load(_ wv: WKWebView, html: String, baseURL: URL) async -> Bool {
        await withCheckedContinuation { c in
            continuation = c
            wv.loadHTMLString(html, baseURL: baseURL)
        }
    }
    private func finish(_ ok: Bool) { continuation?.resume(returning: ok); continuation = nil }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(false) }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
    }
}
