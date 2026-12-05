import ReaderCore
import SwiftUI

struct PersonRow: View {
    let person: Person

    private var isNew: Bool {
        guard let newest = person.newestPost else { return false }
        guard let visited = person.lastVisited else { return true }
        return newest > visited
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(isNew ? Color.accentColor : .clear)
                .frame(width: 9, height: 9)
                .padding(.top, 6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(person.name).font(.headline)
                    Spacer(minLength: 8)
                    if let date = person.newestPost {
                        Text(date, format: .dateTime.month(.abbreviated).day())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let summary = person.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isNew ? "New posts" : "")
    }
}
