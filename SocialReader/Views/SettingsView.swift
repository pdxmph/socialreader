import ReaderCore
import SwiftUI

struct SettingsView: View {
    static let privacyURL = URL(string: "https://github.com/pdxmph/socialreader/blob/main/PRIVACY.md")!
    static let specURL = URL(string: "https://socialspec.org")!

    @Environment(AppModel.self) private var app
    @State private var showTheme = false
    @State private var exportURL: URL?
    @State private var importText = ""
    @State private var importResult: String?
    @State private var importing = false

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return b.map { "\(v) (\($0))" } ?? v
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Reading") {
                    Button { showTheme = true } label: {
                        HStack {
                            Text("Theme and text size")
                            Spacer()
                            Text(app.themes.current.name).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(.primary)
                }

                Section {
                    LabeledContent("You follow", value: Self.peopleCount(app.follows.people.count))
                    if let exportURL {
                        ShareLink(item: exportURL, preview: SharePreview(FollowSpecExport.filename)) {
                            Label("Export", systemImage: "square.and.arrow.up")
                        }
                    }
                } header: {
                    Text("Your following list")
                } footer: {
                    Text(FollowSpecExport.caption)
                }

                Section {
                    TextField("https://example.com/.well-known/following.opml", text: $importText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { Task { await runImport() } }
                    Button { Task { await runImport() } } label: {
                        if importing { ProgressView() } else { Text("Import") }
                    }
                    .disabled(importing || importText.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let importResult { Text(importResult).font(.footnote) }
                } header: {
                    Text("Import a following list")
                } footer: {
                    Text("Sites you don't follow yet are added. Everyone you already follow stays as they are.")
                }

                Section("SocialSpec") {
                    NavigationLink("Publish your own") { PublishYourOwnView() }
                    NavigationLink("Check my site") { CheckMySiteView() }
                }

                Section("About") {
                    LabeledContent("Version", value: version)
                    Link("socialspec.org", destination: Self.specURL)
                    Link("Privacy policy", destination: Self.privacyURL)
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showTheme) { ThemeSheet().presentationDetents([.medium, .large]) }
            .task(id: app.follows.people.map(\.id)) { writeExport() }
        }
    }

    static func peopleCount(_ n: Int) -> String { n == 1 ? "1 person" : "\(n) people" }

    private func writeExport() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
        exportURL = try? FollowSpecExport.writeFile(app.follows.people, title: "Following", in: dir)
    }

    private func runImport() async {
        guard !importing else { return }
        importing = true
        importResult = nil
        defer { importing = false }
        importResult = await app.importFollowing(fromText: importText)
        if importResult?.hasPrefix("Added") == true { importText = "" }
    }
}
