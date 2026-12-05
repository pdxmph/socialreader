import ReaderCore
import SwiftUI

/// Where a tap on a post goes: the article at `url`, read for the person `key` (nil when it isn't one you know).
struct ReadingDestination: Hashable {
    let url: URL
    let key: PersonKey?
}

/// Placeholder until Task 13 builds the reading page.
struct ReadingView: View {
    let destination: ReadingDestination

    var body: some View {
        ContentUnavailableView(destination.url.host(percentEncoded: false) ?? "Article", systemImage: "doc.text",
                               description: Text(destination.url.absoluteString))
            .navigationBarTitleDisplayMode(.inline)
    }
}
