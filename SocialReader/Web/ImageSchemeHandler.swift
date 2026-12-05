import CoreGraphics
import Foundation
import ImageIO
import ReaderCore
import SocialSpecCore
import UniformTypeIdentifiers
import WebKit

/// Serves `socialreader-img:<percent-encoded absolute URL>` for the display web view, and only for
/// URLs on the page's allow-list. Everything goes through the capped fetcher and is re-encoded at <= 1600 px.
final class ImageSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "socialreader-img"
    static let maxPixels = 1600
    static let maxSourcePixels = 50_000_000

    private let allowed: [String: URL]
    private let fetcher: any Fetching
    private var live: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(allowedImages: Set<URL>, fetcher: any Fetching) {
        self.allowed = Dictionary(allowedImages.map { ($0.absoluteString, $0) }, uniquingKeysWith: { a, _ in a })
        self.fetcher = fetcher
    }

    func matches(_ images: Set<URL>) -> Bool { Set(images.map(\.absoluteString)) == Set(allowed.keys) }

    /// Decodes the path exactly once and matches it against the allow-list by absoluteString.
    func allowedURL(for url: URL) -> URL? {
        let prefix = Self.scheme + ":"
        let s = url.absoluteString
        guard s.lowercased().hasPrefix(prefix) else { return nil }
        guard let decoded = String(s.dropFirst(prefix.count)).removingPercentEncoding else { return nil }
        return allowed[decoded]
    }

    func image(for url: URL) async -> (data: Data, mime: String)? {
        // Listed or not, nothing on the phone's own network is fetched.
        guard let target = allowedURL(for: url), let host = target.host(percentEncoded: false),
              !PersonKey.isLocalHost(host) else { return nil }
        let result = await fetcher.get(target, headers: ["Accept": "image/*"])
        guard (200..<300).contains(result.status), let body = result.body, body.count <= 2_000_000 else { return nil }
        return await Task.detached { Self.reencode(body) }.value
    }

    nonisolated static func reencode(_ data: Data) -> (data: Data, mime: String)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w * h <= maxSourcePixels else { return nil }
        guard let cg = ImageDecoding.thumbnail(data, maxPixels: maxPixels) else { return nil }
        let hasAlpha: Bool
        switch cg.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: hasAlpha = false
        default: hasAlpha = true
        }
        let type = hasAlpha ? UTType.png : UTType.jpeg
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, hasAlpha ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (out as Data, hasAlpha ? "image/png" : "image/jpeg")
    }

    // MARK: WKURLSchemeHandler

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        let url = task.request.url
        live[id] = Task { @MainActor in
            let out: (data: Data, mime: String)? = if let url { await self.image(for: url) } else { nil }
            guard !Task.isCancelled, self.live.removeValue(forKey: id) != nil else { return }   // stopped while fetching
            guard let requestURL = url, let out else {
                task.didFailWithError(URLError(.resourceUnavailable))
                return
            }
            let response = URLResponse(url: requestURL, mimeType: out.mime, expectedContentLength: out.data.count, textEncodingName: nil)
            task.didReceive(response)
            task.didReceive(out.data)
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        live.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
}
