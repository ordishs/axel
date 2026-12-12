import AxelData
import AxelTestSupport
import XCTest

final class MailReaderTests: XCTestCase {
    private func reader(_ fixture: MailFixture) -> MailReader {
        MailReader(indexPath: fixture.indexPath, accountsPath: fixture.accountsPath)
    }

    func testSinceDaysAndOrderNewestFirst() throws {
        let fixture = try MailFixture()
        let items = try reader(fixture).list(MailQuery(sinceDays: 2, limit: 60), now: fixture.now)

        XCTAssertEqual(items.map(\.id), [1000, 1001])
        XCTAssertEqual(items[0].date, fixture.now.addingTimeInterval(-3600))
    }

    func testLimit() throws {
        let fixture = try MailFixture()
        let items = try reader(fixture).list(MailQuery(sinceDays: 30, limit: 3), now: fixture.now)

        XCTAssertEqual(items.map(\.id), [1000, 1001, 1002])
    }

    func testUnreadOnly() throws {
        let fixture = try MailFixture()
        let items = try reader(fixture).list(MailQuery(sinceDays: 30, limit: 60, unreadOnly: true), now: fixture.now)

        XCTAssertEqual(items.map(\.id), [1000, 1003])
        XCTAssertTrue(items.allSatisfy { !$0.read })
    }

    func testJunkTrashAndDeletedAreNeverListed() throws {
        let fixture = try MailFixture()
        let ids = try reader(fixture).list(MailQuery(sinceDays: 30, limit: 200), now: fixture.now).map(\.id)

        XCTAssertEqual(ids, [1000, 1001, 1002, 1003])
    }

    func testSearchMatchesSubjectSenderAndPreview() throws {
        let fixture = try MailFixture()
        let mail = reader(fixture)

        XCTAssertEqual(try mail.list(MailQuery(sinceDays: 30, limit: 60, search: "invoice"), now: fixture.now).map(\.id), [1000])
        XCTAssertEqual(try mail.list(MailQuery(sinceDays: 30, limit: 60, search: "ann lee"), now: fixture.now).map(\.id), [1002])
        XCTAssertEqual(try mail.list(MailQuery(sinceDays: 30, limit: 60, search: "QUARTERLY"), now: fixture.now).map(\.id), [1003])
        XCTAssertEqual(try mail.list(MailQuery(sinceDays: 30, limit: 60, search: "100%"), now: fixture.now).map(\.id), [])
    }

    func testPreviewIsNotCutAndHasNoHiddenCharacters() throws {
        let fixture = try MailFixture()
        let items = try reader(fixture).list(MailQuery(sinceDays: 30, limit: 60), now: fixture.now)

        XCTAssertEqual(items[1].preview.count, 900)
        XCTAssertEqual(items[1].subject, "Re: Lunch")
        XCTAssertEqual(items[2].subject, "ZeroWidthMark")
        XCTAssertEqual(items[2].preview, "")
    }

    func testSenderUsesNameThenAddress() throws {
        let fixture = try MailFixture()
        let items = try reader(fixture).list(MailQuery(sinceDays: 30, limit: 60), now: fixture.now)

        XCTAssertEqual(items[0].from, "Acme Billing <billing@acme.com>")
        XCTAssertEqual(items[1].from, "bob@example.com")
    }

    func testAccountAndMailboxLabels() throws {
        let fixture = try MailFixture()
        let items = try reader(fixture).list(MailQuery(sinceDays: 30, limit: 60), now: fixture.now)

        XCTAssertEqual(items[0].account, "Work")
        XCTAssertEqual(items[0].mailbox, "INBOX")
        XCTAssertEqual(items[2].mailbox, "Archive")
        XCTAssertEqual(items[3].account, "account-bbbbbbbb")
        XCTAssertTrue(items[0].flagged)
    }

    func testMissingIndexIsUnavailable() {
        let mail = MailReader(indexPath: "/nonexistent/Envelope Index", accountsPath: nil)

        XCTAssertThrowsError(try mail.list(MailQuery(sinceDays: 2, limit: 60))) {
            guard case DataError.unavailable(.mail, _) = $0 else { return XCTFail("\($0)") }
        }
    }

    func testUnknownSchemaIsUnavailable() throws {
        let path = try SQLiteFixture.make(["CREATE TABLE other (a TEXT)"])
        let mail = MailReader(indexPath: path, accountsPath: nil)

        XCTAssertThrowsError(try mail.list(MailQuery(sinceDays: 2, limit: 60))) {
            guard case DataError.unavailable(.mail, let reason) = $0 else { return XCTFail("\($0)") }

            XCTAssertTrue(reason.contains("mailboxes"), reason)
        }
    }
}
