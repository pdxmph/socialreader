import Foundation
import Observation
import SocialSpecCore

/// The themes on offer (the four bundled, plus any added by URL), the current one and the font scale.
/// Added themes, the current id and the scale are saved as `themes.json` in `directory`, written atomically.
/// A missing or corrupt file means defaults; a stored theme that no longer validates is dropped.
@MainActor @Observable
public final class ThemeStore {
    private var custom: [Theme] = []
    private var currentID: String = Theme.defaultID
    private var scale: Double = 1.0
    /// Set when saving fails; cleared on the next success.
    public private(set) var lastSaveError: String?
    @ObservationIgnored private let fileURL: URL

    private struct Stored: Codable {
        var currentID: String?
        var fontScale: Double?
        var custom: [Theme]?
    }

    public init(directory: URL) {
        fileURL = directory.appendingPathComponent("themes.json")
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        let reserved = Set(Theme.bundled.map(\.id))
        var seen = Set<String>()
        custom = (stored.custom ?? []).compactMap { t in
            guard !reserved.contains(t.id), seen.insert(t.id).inserted,
                  case .success = ThemeValidator.validate(t.css) else { return nil }
            var t = t; t.bundled = false
            return t
        }
        if let id = stored.currentID, (Theme.bundled + custom).contains(where: { $0.id == id }) { currentID = id }
        if let s = stored.fontScale, s.isFinite { scale = Theme.clampScale(s) }
    }

    public var themes: [Theme] { Theme.bundled + custom }

    public var current: Theme {
        get { themes.first { $0.id == currentID } ?? Theme.bundled.first { $0.id == Theme.defaultID }! }
        set { if themes.contains(where: { $0.id == newValue.id }) { currentID = newValue.id; save() } }
    }

    /// 0.8 to 1.6, applied as the page's root font size. Setting it does not write to disk (a slider fires on every
    /// tick); the UI calls `commitFontScale()` when the drag ends. Other changes also save the current value.
    public var fontScale: Double {
        get { scale }
        set { scale = Theme.clampScale(newValue) }
    }

    /// Saves the font scale (and everything else) now.
    public func commitFontScale() { save() }

    /// Fetches the CSS once, validates it and keeps it. Adding the same URL again replaces the earlier copy.
    @discardableResult
    public func add(from url: URL, using fetcher: Fetching) async throws -> Theme {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { throw ThemeError.fetchFailed }
        let r = await fetcher.get(url, headers: ["Accept": "text/css, text/plain;q=0.5"])
        guard (200..<300).contains(r.status), let text = r.text else { throw ThemeError.fetchFailed }
        let css = try ThemeValidator.validate(text).get()
        let theme = Theme(id: Self.id(for: url), name: Self.name(for: url), css: css, bundled: false, source: url)
        custom.removeAll { $0.id == theme.id }
        custom.append(theme)
        save()
        return theme
    }

    /// Removes an added theme. Bundled themes stay. Removing the current theme goes back to the default.
    public func remove(_ id: String) {
        guard custom.contains(where: { $0.id == id }) else { return }
        custom.removeAll { $0.id == id }
        if currentID == id { currentID = Theme.defaultID }
        save()
    }

    // MARK: -

    /// Stable across launches (unlike `hashValue`): FNV-1a of the URL.
    static func id(for url: URL) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in url.absoluteString.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return "custom-" + String(h, radix: 16)
    }

    static func name(for url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        let words = stem.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        if words.isEmpty || words == "/" { return url.host() ?? "Custom" }
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Stored(currentID: currentID, fontScale: scale, custom: custom))
            try data.write(to: fileURL, options: .atomic)
            lastSaveError = nil
        } catch {
            lastSaveError = "Couldn't save your themes: \(error.localizedDescription)"
        }
    }
}
