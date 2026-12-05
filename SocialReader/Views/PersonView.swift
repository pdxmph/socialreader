import ReaderCore
import SwiftUI

/// Placeholder until Task 12 builds the person page.
struct PersonView: View {
    let key: PersonKey
    @Environment(AppModel.self) private var model

    var body: some View {
        let person = model.follows.people.first { $0.id == key }
        ContentUnavailableView(person?.name ?? key.raw, systemImage: "person",
                               description: Text(person?.site.absoluteString ?? ""))
            .navigationTitle(person?.name ?? key.raw)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { model.follows.markVisited(key, at: .now) }
    }
}
