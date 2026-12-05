import SwiftUI

/// What the three SocialSpec files are, where they go and what this app does with each.
struct PublishYourOwnView: View {
    @Environment(\.openURL) private var openURL

    private struct SpecFile: Identifiable {
        let name: String, tagline: String, detail: String
        var id: String { name }
        var address: String { "https://yoursite/.well-known/\(name)" }
    }

    private let files = [
        SpecFile(name: "about.md", tagline: "Who you are",
                 detail: "Plain Markdown. You can start it with front matter that has a title and a summary. SocialReader shows it at the top of your page. Your name comes from its title, or from your contact card if there's no title."),
        SpecFile(name: "following.opml", tagline: "The sites you read",
                 detail: "Export yours from Settings. SocialReader shows it on your page, and every site in it opens as its own page."),
        SpecFile(name: "contact.vcf", tagline: "How to reach you",
                 detail: "An ordinary contact card. SocialReader lists the details and offers Add to Contacts."),
    ]

    var body: some View {
        List {
            Section {
                Text("SocialSpec is three small files on your own website. Put them under /.well-known/ and apps like this one can show who you are, who you read and how to reach you. You don't need all three; each one you add shows up by itself.")
            }
            ForEach(files) { file in
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(file.name).font(.headline.monospaced())
                        Text(file.tagline).font(.subheadline.weight(.semibold))
                        Text(file.detail).font(.subheadline).foregroundStyle(.secondary)
                        Text(file.address).font(.caption.monospaced()).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
            }
            Section {
                NavigationLink("See how your site looks") { CheckMySiteView() }
                Button("Read the spec at socialspec.org") {
                    if let u = URL(string: "https://socialspec.org") { openURL(u) }
                }
            }
        }
        .navigationTitle("Publish your own")
        .navigationBarTitleDisplayMode(.inline)
    }
}
