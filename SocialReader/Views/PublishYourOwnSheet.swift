import SwiftUI

/// "Publish your own" on its own, for the places that present it as a sheet: the starting screen and the
/// missing-file hints on a person page.
struct PublishYourOwnSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PublishYourOwnView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
