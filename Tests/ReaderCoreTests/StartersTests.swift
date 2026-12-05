import Testing
import Foundation
@testable import ReaderCore

@Suite struct StartersTests {
    private func write(_ s: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("starters-\(UUID().uuidString).json")
        try s.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func startersDecode() throws {
        let url = try write("""
        [{"name":"Dave","site":"https://www.dave.example/","feed":"https://dave.example/feed.xml"},
         {"name":"Ann","site":"https://ann.example"}]
        """)
        let people = Starters.load(from: url)
        #expect(people.count == 2)
        #expect(people[0].name == "Dave")
        #expect(people[0].id.raw == "dave.example")
        #expect(people[0].feed == URL(string: "https://dave.example/feed.xml"))
        #expect(people[0].files == [.about, .following, .contact])
        #expect(people[0].probedAt == nil)
        #expect(people[1].feed == nil)
    }

    @Test func corruptOrMissingFileGivesEmpty() throws {
        #expect(Starters.load(from: try write("not json")).isEmpty)
        #expect(Starters.load(from: URL(fileURLWithPath: "/nonexistent/starters.json")).isEmpty)
    }
}
