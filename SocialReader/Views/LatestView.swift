import SwiftUI

/// Placeholder until Task 14 builds Latest.
struct LatestView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Latest", systemImage: "clock", description: Text("Coming soon."))
                .navigationTitle("Latest")
        }
    }
}
