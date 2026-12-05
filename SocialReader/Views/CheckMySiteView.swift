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

    struct Checked {
        let token = UUID()
        let key: PersonKey
        let profile: PersonProfile
        var line: String?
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
                    Text(checked.line ?? "Checking your posts…").font(.footnote.weight(.medium))
                        .accessibilityIdentifier("markdown-line")
                } else {
                    Text("Type your site's address to see your page the way other people will.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding()
            Divider()
            if let checked {
                PersonView(key: checked.key, initialProfile: checked.profile).id(checked.token)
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
        let loader = app.loader, fetcher = app.fetcher
        let host = site.host(percentEncoded: false) ?? key.raw
        guard let profile = await Deadline.run(Self.deadline, { await loader.load(key, site: site, knownFeed: nil) }) else {
            problem = Self.tooSlow
            return
        }
        guard !profile.unreachable else {
            problem = "Couldn't reach \(host). Check the address and your connection."
            return
        }
        // A fresh token every time, so a re-check loads a fresh page.
        let page = Checked(key: key, profile: profile, line: nil)
        checked = page
        let token = page.token
        let outcome: String
        if let feed = profile.feed {
            let r = await Deadline.run(Self.deadline) { await MarkdownCheck.run(feed: feed, fetcher: fetcher) }
            outcome = r?.message ?? Self.tooSlow
        } else {
            outcome = MarkdownCheck.Outcome.noPosts.message
        }
        if checked?.token == token { checked?.line = outcome }
    }

    static let deadline: Duration = .seconds(25)
    static let tooSlow = "That took too long. Try again."
}
