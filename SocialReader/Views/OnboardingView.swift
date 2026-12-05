import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var site = ""
    @State private var showPublish = false
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Who do you read?")
                        .font(.largeTitle.bold())
                        .themedHeading()
                    Text("SocialReader follows people through SocialSpec, three small files on their own sites.")
                    Button("What's SocialSpec?") { showPublish = true }
                        .font(.subheadline)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your site, or someone's whose reading you trust")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField("example.com", text: $site)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($focused)
                        .onChange(of: site) { model.startError = nil }
                        .onSubmit(start)
                }
                if let error = model.startError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("startError")
                }
                Button(action: start) {
                    HStack {
                        if model.isStarting { ProgressView() }
                        Text("Start")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.isStarting || site.trimmingCharacters(in: .whitespaces).isEmpty)

                Button("Just look around") { model.startWithStarters() }
                    .frame(maxWidth: .infinity)
                    .disabled(model.isStarting)
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .themedScreen()
        .scrollBounceBehavior(.basedOnSize)
        .sheet(isPresented: $showPublish) { PublishYourOwnSheet() }
        .scrollDismissesKeyboard(.interactively)
    }

    private func start() {
        guard !model.isStarting else { return }
        focused = false
        Task { await model.start(fromText: site) }
    }
}
