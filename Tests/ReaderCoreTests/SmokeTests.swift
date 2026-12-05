import Testing
import SocialSpecCore
@testable import ReaderCore

@Test func readerCoreLinksCore() {
    #expect(ReaderCore.userAgent(version: "1.2") == "SocialReader/1.2 (+https://socialspec.org)")
    let fetcher: URLSessionFetcher = ReaderCore.makeFetcher()
    _ = fetcher
}
