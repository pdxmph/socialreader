import SwiftUI

/// Placeholder until Task 15 builds Settings.
struct SettingsView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Settings", systemImage: "gearshape", description: Text("Coming soon."))
                .navigationTitle("Settings")
        }
    }
}
