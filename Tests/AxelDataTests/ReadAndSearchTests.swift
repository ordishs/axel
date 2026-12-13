import AxelData
import AxelTestSupport
import XCTest

final class ReadAndSearchTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private let plainMail = "From: Acme Billing <billing@acme.com>\r\nSubject: Invoice 42\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nDear customer,\r\nPlease pay invoice 42 by Friday.\r\nThe amount is 1,200 EUR.\r\n"

    private func mailReader(files: [String: Data]) throws -> MailReader {
        let fixture = try MailFixture(now: now)

        return MailReader(indexPath: fixture.indexPath, accountsPath: fixture.accountsPath, rootPath: try MailFixture.makeRoot(files: files))
    }

    func testMailMessageReturnsTheFullTextAndTheRecipients() throws {
        let reader = try mailReader(files: ["1/Messages/1000.emlx": MailFixture.emlx(plainMail)])
        let message = try XCTUnwrap(try reader.message(id: 1000, maxChars: 20000))

        XCTAssertEqual(message.item.subject, "Invoice 42")
        XCTAssertEqual(message.item.from, "Acme Billing <billing@acme.com>")
        XCTAssertEqual(message.item.account, "Work")
        XCTAssertEqual(message.item.mailbox, "INBOX")
        XCTAssertEqual(message.to, ["bob@example.com", "Ann Lee <ann@x.org>"])
        XCTAssertEqual(message.cc, ["Acme Billing <billing@acme.com>"])
        XCTAssertTrue(message.bodyAvailable)
        XCTAssertFalse(message.truncated)
        XCTAssertTrue(message.body.contains("The amount is 1,200 EUR."))
        XCTAssertFalse(message.body.contains("plist"))
    }

    func testMailMessageCutsTheTextToTheLimit() throws {
        let reader = try mailReader(files: ["1/Messages/1000.emlx": MailFixture.emlx(plainMail)])
        let message = try XCTUnwrap(try reader.message(id: 1000, maxChars: 13))

        XCTAssertEqual(message.body, "Dear customer")
        XCTAssertTrue(message.truncated)
    }

    func testMailMessageReadsAPartialDownload() throws {
        let reader = try mailReader(files: ["1/Messages/1000.partial.emlx": MailFixture.emlx(plainMail)])

        XCTAssertTrue(try XCTUnwrap(try reader.message(id: 1000, maxChars: 20000)).bodyAvailable)
    }

    func testMailMessageWithoutAFileHasNoTextButKeepsThePreview() throws {
        let reader = try mailReader(files: [:])
        let message = try XCTUnwrap(try reader.message(id: 1000, maxChars: 20000))

        XCTAssertFalse(message.bodyAvailable)
        XCTAssertEqual(message.body, "")
        XCTAssertEqual(message.item.preview, "Please pay invoice 42 by Friday")
    }

    func testMailMessageHidesUnknownDeletedJunkAndTrashMail() throws {
        let reader = try mailReader(files: [:])

        XCTAssertNil(try reader.message(id: 9999, maxChars: 20000))
        XCTAssertNil(try reader.message(id: 1006, maxChars: 20000))
        XCTAssertNil(try reader.message(id: 1005, maxChars: 20000))
        XCTAssertNil(try reader.message(id: 1007, maxChars: 20000))
    }

    func testMailMessageRemovesHiddenCharactersFromTheText() throws {
        let hidden = "Subject: x\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nZero\u{200B}Width\u{202E}Mark\r\n"
        let reader = try mailReader(files: ["1/Messages/1000.emlx": MailFixture.emlx(hidden)])

        XCTAssertEqual(try XCTUnwrap(try reader.message(id: 1000, maxChars: 20000)).body.trimmingCharacters(in: .whitespacesAndNewlines), "ZeroWidthMark")
    }

    func testMessagesSearchFindsTextInPlainAndBlobMessages() throws {
        let reader = MessagesReader(path: try MessagesFixture.make(now: now))

        XCTAssertEqual(try reader.search(query: "DECODED", sinceDays: 2, limit: 10, now: now).map(\.text), ["decoded from blob"])
        XCTAssertEqual(try reader.search(query: "plain text", sinceDays: 2, limit: 10, now: now).map(\.text), ["plain text old"])
    }

    func testMessagesSearchMatchesTheChatNameAndKeepsTheWindowAndTheLimit() throws {
        let reader = MessagesReader(path: try MessagesFixture.make(now: now))

        XCTAssertEqual(try reader.search(query: "family", sinceDays: 2, limit: 10, now: now).map(\.text), ["", "decoded from blob"])
        XCTAssertEqual(try reader.search(query: "family", sinceDays: 2, limit: 1, now: now).count, 1)
        XCTAssertEqual(try reader.search(query: "too old", sinceDays: 2, limit: 10, now: now).count, 0)
        XCTAssertEqual(try reader.search(query: "too old", sinceDays: 3, limit: 10, now: now).map(\.text), ["too old"])
    }

    func testMessagesSearchMatchesAContactName() throws {
        let reader = MessagesReader(path: try MessagesFixture.make(now: now))
        let found = try reader.search(query: "nora", sinceDays: 2, limit: 10, now: now, names: { $0 == "friend@example.com" ? "Nora Example" : nil })

        XCTAssertEqual(found.map(\.sender), ["Nora Example", "Nora Example"])
    }

    func testWhatsAppSearchMatchesTextAndChatNameWithoutCase() throws {
        let reader = WhatsAppReader(path: try WhatsAppFixture.make(now: now))

        XCTAssertEqual(try reader.search(query: "PUSH NAME", sinceDays: 2, limit: 10, now: now).map(\.text), ["group from push name"])
        XCTAssertEqual(try reader.search(query: "climbing", sinceDays: 2, limit: 10, now: now).map(\.text), ["group from push name", "group from named member"])
        XCTAssertEqual(try reader.search(query: "climbing", sinceDays: 2, limit: 1, now: now).count, 1)
    }

    func testWhatsAppSearchKeepsTheWindowAndSkipsSystemAndStatusMessages() throws {
        let reader = WhatsAppReader(path: try WhatsAppFixture.make(now: now))

        XCTAssertEqual(try reader.search(query: "too old", sinceDays: 2, limit: 10, now: now).count, 0)
        XCTAssertEqual(try reader.search(query: "too old", sinceDays: 3, limit: 10, now: now).count, 1)
        XCTAssertEqual(try reader.search(query: "system event", sinceDays: 2, limit: 10, now: now).count, 0)
        XCTAssertEqual(try reader.search(query: "status post", sinceDays: 2, limit: 10, now: now).count, 0)
    }

    func testWhatsAppSearchTreatsPercentAsText() throws {
        let reader = WhatsAppReader(path: try WhatsAppFixture.make(now: now))

        XCTAssertEqual(try reader.search(query: "%", sinceDays: 2, limit: 10, now: now).count, 0)
    }

    func testNoteReadReturnsTheFullText() throws {
        let reader = NotesReader(path: try NotesFixture.make(now: now))
        let note = try XCTUnwrap(try reader.read(id: "N6", maxChars: 20000))

        XCTAssertEqual(note.title, "Long note")
        XCTAssertEqual(note.folder, "Work")
        XCTAssertTrue(note.text.contains("the secret passphrase is in the middle."))
        XCTAssertTrue(note.text.hasSuffix("more filler text. "))
        XCTAssertFalse(note.truncated)
    }

    func testNoteReadCutsTheTextToTheLimit() throws {
        let reader = NotesReader(path: try NotesFixture.make(now: now))
        let note = try XCTUnwrap(try reader.read(id: "N1", maxChars: 13))

        XCTAssertEqual(note.text, "Shopping list")
        XCTAssertTrue(note.truncated)
    }

    func testNoteReadHidesLockedDeletedAndUnknownNotes() throws {
        let reader = NotesReader(path: try NotesFixture.make(now: now))

        XCTAssertNil(try reader.read(id: "N3", maxChars: 20000))
        XCTAssertNil(try reader.read(id: "N4", maxChars: 20000))
        XCTAssertNil(try reader.read(id: "N5", maxChars: 20000))
        XCTAssertNil(try reader.read(id: "nope", maxChars: 20000))
    }
}
