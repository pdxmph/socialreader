import Foundation
import Testing
import SocialSpecCore
@testable import ReaderCore

@Suite struct ThemeValidatorTests {
    @Test func rejectsImport() {
        for css in ["@import url(data:text/css,a);", "@IMPORT 'x.css';", "@im/**/port 'x';", "@\\69mport 'x';"] {
            #expect(throws: ThemeError.importNotAllowed) { try ThemeValidator.validate(css).get() }
        }
    }

    @Test func rejectsRemoteURL() {
        for css in ["a{background:url(http://x/y.png)}", "a{background:URL( 'https://x/y' )}",
                    "a{background:\\75rl(//x/y)}", "a{background:url(y.png)}",
                    "@font-face{src:url(\"f.woff2\")}", "a{background:image-set('https://x/y.png' 1x)}"] {
            #expect(throws: ThemeError.remoteURLNotAllowed) { try ThemeValidator.validate(css).get() }
        }
    }

    @Test func commentMarkersInsideStringsDoNotHideRules() {
        #expect(throws: ThemeError.remoteURLNotAllowed) {
            try ThemeValidator.validate("a{content:\"/*\"; background:url(http://x/y.png)} b{content:\"*/\"}").get()
        }
        #expect(throws: ThemeError.importNotAllowed) {
            try ThemeValidator.validate("a{content:\"/*\"} @import 'x.css'; b{content:\"*/\"}").get()
        }
        #expect(throws: ThemeError.importNotAllowed) {
            try ThemeValidator.validate("a{content:'\\'/*'} @import 'x.css'; b{content:'*/'}").get()
        }
    }

    @Test func unterminatedStringDoesNotHideRules() {
        #expect(throws: ThemeError.remoteURLNotAllowed) {
            try ThemeValidator.validate("a{content:\"x; background:url(http://x/y.png)}").get()
        }
        #expect(throws: ThemeError.importNotAllowed) {
            try ThemeValidator.validate("a{content:\"x\n} @import 'x';").get()
        }
    }

    @Test func newlinesAreNormalisedBeforeLexing() {
        let remote = "; background:url(http://x/y.png)} b{content:\"*/\"}"
        for nl in ["\r\n", "\r", "\u{0C}", "\n"] {
            #expect(throws: ThemeError.remoteURLNotAllowed) {
                try ThemeValidator.validate("a{content:\"x\\\(nl)/*\"" + remote).get()
            }
            #expect(throws: ThemeError.remoteURLNotAllowed) {
                try ThemeValidator.validate("a{content:\"x\\22\(nl)/*\"" + remote).get()
            }
            #expect(throws: ThemeError.importNotAllowed) {
                try ThemeValidator.validate("a{content:\"\\\(nl)/*\"} @import 'x.css'; b{content:\"*/\"}").get()
            }
        }
    }

    @Test func realCommentsStillStripped() throws {
        let css = "/* url(http://x) @import */ a{color:red}"
        #expect(try ThemeValidator.validate(css).get() == css)
    }

    @Test func allowsDataURL() throws {
        let css = "a{background:url(data:image/png;base64,AAAA)} b{background:url( \"data:image/svg+xml,%3Csvg%3E\" )}"
        #expect(try ThemeValidator.validate(css).get() == css)
    }

    @Test func rejectsOver100KB() {
        let big = String(repeating: "a{color:red}", count: 9_000)
        #expect(big.utf8.count > 100 * 1024)
        #expect(throws: ThemeError.tooLarge) { try ThemeValidator.validate(big).get() }
        let ok = String(repeating: "a{color:red}", count: 8_000)
        #expect(ok.utf8.count <= 100 * 1024)
        #expect((try? ThemeValidator.validate(ok).get()) != nil)
    }

    @Test func rejectsStyleBreakout() {
        #expect(throws: ThemeError.invalidMarkup) { try ThemeValidator.validate("a{}</style><b>").get() }
    }

    @Test func bundledThemesAllValidate() throws {
        let bundled = Theme.bundled
        #expect(bundled.map(\.id) == ["paper", "quiet", "mono", "book"])
        for t in bundled {
            #expect(t.bundled)
            #expect(t.css.contains("prefers-color-scheme: dark"))
            #expect(throws: Never.self) { try ThemeValidator.validate(t.css).get() }
        }
        try ThemeValidator.validate(Theme.baseCSS).get()
    }
}

@MainActor @Suite struct ThemeStoreTests {
    func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("themes-\(UUID().uuidString)")
    }

    @Test func defaultsToQuiet() {
        let s = ThemeStore(directory: tempDir())
        #expect(s.current.id == "quiet")
        #expect(s.fontScale == 1.0)
        #expect(s.themes.count == 4)
    }

    @Test func fontScaleIsClamped() {
        let s = ThemeStore(directory: tempDir())
        s.fontScale = 5; #expect(s.fontScale == 1.6)
        s.fontScale = 0.1; #expect(s.fontScale == 0.8)
    }

    @Test func addPersistsAndSurvivesReload() async throws {
        let dir = tempDir()
        let s = ThemeStore(directory: dir)
        let fetcher = StubFetcher(["https://example.com/themes/sepia.css": StubResponse(body: ":root{--bg:#fff}", contentType: "text/css")])
        let t = try await s.add(from: URL(string: "https://example.com/themes/sepia.css")!, using: fetcher)
        #expect(!t.bundled)
        #expect(t.source?.absoluteString == "https://example.com/themes/sepia.css")
        #expect(t.name == "Sepia")
        s.current = t
        s.fontScale = 1.25
        s.commitFontScale()

        let again = ThemeStore(directory: dir)
        #expect(again.themes.count == 5)
        #expect(again.current.id == t.id)
        #expect(again.fontScale == 1.25)
        // Adding the same URL again replaces rather than duplicates.
        _ = try await again.add(from: URL(string: "https://example.com/themes/sepia.css")!, using: fetcher)
        #expect(again.themes.count == 5)
    }

    @Test func addRejectsBadCSSAndFailures() async {
        let s = ThemeStore(directory: tempDir())
        let fetcher = StubFetcher(["https://example.com/bad.css": StubResponse(body: "@import 'x';", contentType: "text/css")])
        await #expect(throws: ThemeError.importNotAllowed) {
            try await s.add(from: URL(string: "https://example.com/bad.css")!, using: fetcher)
        }
        await #expect(throws: ThemeError.fetchFailed) {
            try await s.add(from: URL(string: "https://example.com/missing.css")!, using: fetcher)
        }
        await #expect(throws: ThemeError.fetchFailed) {
            try await s.add(from: URL(string: "file:///etc/passwd")!, using: fetcher)
        }
        #expect(s.themes.count == 4)
    }

    @Test func removeCustomOnlyAndFallsBackToQuiet() async throws {
        let s = ThemeStore(directory: tempDir())
        let fetcher = StubFetcher(["https://example.com/a.css": StubResponse(body: "a{}")])
        let t = try await s.add(from: URL(string: "https://example.com/a.css")!, using: fetcher)
        s.current = t
        s.remove("paper")
        #expect(s.themes.count == 5)
        s.remove(t.id)
        #expect(s.themes.count == 4)
        #expect(s.current.id == "quiet")
    }

    @Test func corruptFileFallsBackToDefaults() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: dir.appendingPathComponent("themes.json"))
        let s = ThemeStore(directory: dir)
        #expect(s.current.id == "quiet")
        #expect(s.fontScale == 1.0)
        #expect(s.themes.count == 4)
    }

    @Test func storedCustomThemeThatNoLongerValidatesIsDropped() throws {
        let dir = tempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = #"{"currentID":"evil","fontScale":1,"custom":[{"id":"evil","name":"Evil","css":"@import 'x';","bundled":false}]}"#
        try Data(json.utf8).write(to: dir.appendingPathComponent("themes.json"))
        let s = ThemeStore(directory: dir)
        #expect(s.themes.count == 4)
        #expect(s.current.id == "quiet")
    }
}
