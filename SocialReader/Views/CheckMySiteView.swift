import ReaderCore
import SocialSpecCore
import SwiftUI

/// Enter a site and see its person page as other people will, with one line on whether its posts come as Markdown.
struct CheckMySiteView: View {
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @State private var checked: Checked?
    @State private var working = false
    @State private var problem: String?

    struct Checked: Equatable {
        let key: PersonKey
        var markdown: MarkdownCheck.Outcome?
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("yoursite.example", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { Task { await check() } }
                    Button("Check") { Task { await check() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(working || text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(.red)
                } else if working {
                    HStack(spacing: 8) { ProgressView(); Text("Looking at your site…").font(.footnote) }
                } else if let checked {
                    Text(checked.markdown?.message ?? "Checking your posts…").font(.footnote.weight(.medium))
                        .accessibilityIdentifier("markdown-line")
                } else {
                    Text("Type your site's address to see your page the way other people will.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding()
            Divider()
            if let checked {
                PersonView(key: checked.key).id(checked.key)
            } else {
                Spacer()
            }
        }
        .navigationTitle("Check my site")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func check() async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !working else { return }
        guard !t.contains(" "), let site = URL(string: t.contains("://") ? t : "https://" + t),
              let key = PersonKey(site: site), site.host(percentEncoded: false)?.contains(".") == true else {
            problem = "That doesn't look like a website address. Try something like example.com."
            return
        }
        problem = nil
        working = true
        checked = nil
        defer { working = false }
        // Show the page straight away; the Markdown line fills in once the feed has been looked at.
        checked = Checked(key: key, markdown: nil)
        let loader = app.loader, fetcher = app.fetcher
        let outcome = await Deadline.run(.seconds(25)) { () -> MarkdownCheck.Outcome in
            let profile = await loader.load(key, site: site, knownFeed: nil)
            guard let feed = profile.feed else { return .noPosts }
            return await MarkdownCheck.run(feed: feed, fetcher: fetcher)
        }
        checked?.markdown = outcome ?? .noPosts
    }
}
