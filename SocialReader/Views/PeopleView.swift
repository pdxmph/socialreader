import ReaderCore
import SwiftUI

struct PeopleView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                if let error = model.follows.lastSaveError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .listRowBackground(Color.red.opacity(0.08))
                }
                ForEach(AppModel.sections(model.follows.people), id: \.title) { section in
                    Section {
                        ForEach(section.people) { person in
                            NavigationLink(value: person.id) {
                                PersonRow(person: person)
                            }
                        }
                    } header: {
                        if let title = section.title { Text(title) }
                    }
                }
            }
            .navigationTitle("People")
            .navigationDestination(for: PersonKey.self) { PersonView(key: $0) }
            .refreshable { await model.refreshAll(force: true) }
            .task { await model.refreshAll(force: false) }
        }
    }
}
