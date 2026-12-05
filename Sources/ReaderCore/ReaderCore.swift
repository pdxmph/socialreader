import Foundation
import SocialSpecCore

public enum ReaderCore {
    public static func userAgent(version: String) -> String {
        "SocialReader/\(version) (+https://socialspec.org)"
    }

    public static func makeFetcher() -> URLSessionFetcher {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return URLSessionFetcher(userAgent: userAgent(version: version))
    }
}
