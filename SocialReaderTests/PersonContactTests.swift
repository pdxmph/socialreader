import Contacts
import Foundation
import Testing
import SocialSpecCore
@testable import SocialReader

struct PersonContactTests {
    @Test func rowsMapToContactFieldsAndTheRestToTheNote() {
        let card = ContactCard(vcard: """
        BEGIN:VCARD
        VERSION:3.0
        FN:Mike Hall
        ORG:Example;Team
        TITLE:Tinkerer
        EMAIL:mike@example.com
        TEL:+1 555 0100
        URL:https://example.com
        ADR:;;1 Main St;Portland;OR;97201;USA
        NOTE:Hello
        X-SOCIALPROFILE;TYPE=mastodon:https://mastodon.example/@mike
        END:VCARD
        """)
        let c = PersonView.Model.contact(from: card)
        #expect(c.givenName == "Mike" && c.familyName == "Hall")
        #expect(c.organizationName == "Example, Team" && c.jobTitle == "Tinkerer")
        #expect(c.emailAddresses.map { $0.value as String } == ["mike@example.com"])
        #expect(c.phoneNumbers.map(\.value.stringValue) == ["+1 555 0100"])
        #expect(c.urlAddresses.map { $0.value as String } == ["https://example.com"])
        #expect(c.postalAddresses.first?.value.street.contains("1 Main St") == true)
        #expect(c.note.contains("Hello") && c.note.contains("Mastodon: mastodon.example/@mike"))
    }

    @Test func emptyCardIsEmptyContact() {
        let c = PersonView.Model.contact(from: ContactCard(vcard: "BEGIN:VCARD\nEND:VCARD"))
        #expect(c.givenName.isEmpty && c.emailAddresses.isEmpty && c.note.isEmpty)
    }
}
