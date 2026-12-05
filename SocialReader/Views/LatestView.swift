import ReaderCore
import SwiftUI

/// Everyone you follow, newest posts first. Tap a post to read it; pull to refresh.
struct LatestView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            // The timeline ticks each minute so "5 minutes ago" keeps up.
            TimelineView(.everyMinute) { _ in
                list(model.latestListing)
            }
            .navigationTitle("Latest")
            .navigationDestination(for: ReadingDestination.self) { ReadingView(destination: $0) }
        }
    }

    private func list(_ listing: LatestListing) -> some View {
        List {
            ForEach(listing.rows) { row in
                if let url = row.url {
                    NavigationLink(value: ReadingDestination(url: url, key: row.person, feedItemID: row.feedItemID)) {
                        LatestRowView(row: row)
                    }
                    .themedRow()
                } else {
                    LatestRowView(row: row).themedRow()
                }
            }
            if let line = listing.unreachableLine {
                Section {
                    Label(line, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .themedRow()
            }
        }
        .themedScreen()
        .overlay {
            if listing.rows.isEmpty && !model.isRefreshing {
                ContentUnavailableView("Nothing new yet. Pull to refresh.", systemImage: "clock")
            }
        }
        .refreshable { await model.refreshAll(force: true) }
    }
}

private struct LatestRowView: View {
    let row: LatestRow

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.personName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let date = row.date {
                    Text(date, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(row.headline)
                .themedHeading()
                .font(row.headlineIsBody ? .body : .headline)
                .lineLimit(row.headlineIsBody ? 3 : 2)
            if let excerpt = row.excerpt {
                Text(excerpt)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
