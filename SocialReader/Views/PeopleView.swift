import ReaderCore
import SwiftUI

struct PeopleView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [PersonKey] = []

    var body: some View {
        NavigationStack(path: $path) {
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
                            .themedRow()
                        }
                    } header: {
                        if let title = section.title { Text(title) }
                    }
                }
            }
            .themedScreen()
            .navigationTitle("People")
            .navigationDestination(for: PersonKey.self) { PersonView(key: $0) }
            .refreshable { await model.refreshAll(force: true) }
        }
        // Starting from one SocialSpec person: their page is the first thing you see.
        .onChange(of: model.pendingPersonToShow, initial: true) { _, key in
            guard let key else { return }
            model.pendingPersonToShow = nil
            path = [key]
        }
    }
}
