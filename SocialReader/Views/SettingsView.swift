import ReaderCore
import SwiftUI

struct SettingsView: View {
    static let privacyURL = URL(string: "https://github.com/pdxmph/socialreader/blob/main/PRIVACY.md")!
    static let specURL = URL(string: "https://socialspec.org")!

    @Environment(AppModel.self) private var app
    @State private var showTheme = false
    @State private var exportItem: ExportItem?
    @State private var exportError: String?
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
                .themedRow(grouped: true)

                Section {
                    LabeledContent("You follow", value: Self.peopleCount(app.follows.people.count))
                    Button { prepareExport() } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    if let exportError { Text(exportError).font(.footnote).foregroundStyle(.red) }
                } header: {
                    Text("Your following list")
                } footer: {
                    Text(FollowSpecExport.caption)
                }
                .themedRow(grouped: true)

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
                .themedRow(grouped: true)

                Section("SocialSpec") {
                    NavigationLink("Publish your own") { PublishYourOwnView() }
                    NavigationLink("Check my site") { CheckMySiteView() }
                }
                .themedRow(grouped: true)

                Section("About") {
                    LabeledContent("Version", value: version)
                    Link("socialspec.org", destination: Self.specURL)
                    Link("Privacy policy", destination: Self.privacyURL)
                }
                .themedRow(grouped: true)
            }
            .themedScreen()
            .navigationTitle("Settings")
            .sheet(isPresented: $showTheme) { ThemeSheet().presentationDetents([.medium, .large]) }
            .sheet(item: $exportItem, onDismiss: { removeExport() }) { item in
                ActivityView(items: [item.url]).presentationDetents([.medium, .large])
            }
        }
    }

    static func peopleCount(_ n: Int) -> String { n == 1 ? "1 person" : "\(n) people" }

    private static var exportDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
    }

    /// Writes following.opml now, then opens the share sheet. The file is removed when the sheet closes.
    private func prepareExport() {
        do {
            let url = try FollowSpecExport.writeFile(app.follows.people, title: "Following", in: Self.exportDirectory)
            exportError = nil
            exportItem = ExportItem(url: url)
        } catch {
            exportError = "Couldn't prepare the file: \(error.localizedDescription)"
        }
    }

    private func removeExport() {
        try? FileManager.default.removeItem(at: Self.exportDirectory)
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

struct ExportItem: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet for one file.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
