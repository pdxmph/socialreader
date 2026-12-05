import SafariServices
import SwiftUI

/// An `SFSafariViewController`. With `entersReaderIfAvailable`, Safari opens its own Reader when the page has one.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    var entersReaderIfAvailable = false

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.entersReaderIfAvailable = entersReaderIfAvailable
        return SFSafariViewController(url: url, configuration: config)
    }

    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

/// A URL to present in a sheet or cover.
struct SafariItem: Identifiable {
    let url: URL
    var id: URL { url }
}
