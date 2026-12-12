import AxelData
import AxelTestSupport
import XCTest

final class MessagesReaderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    func testRecentWindowAndNewestFirst() throws {
        let reader = MessagesReader(path: try MessagesFixture.make(now: now))
        let messages = try reader.recent(sinceHours: 24, limit: 80, now: now)

        XCTAssertEqual(messages.map(\.text), ["", "decoded from blob", "sent by me", "plain text old"])
        XCTAssertEqual(messages[3].date.timeIntervalSince1970, now.timeIntervalSince1970 - 3600, accuracy: 0.001)
    }

    func testLimit() throws {
        let reader = MessagesReader(path: try MessagesFixture.make(now: now))

        XCTAssertEqual(try reader.recent(sinceHours: 24, limit: 2, now: now).count, 2)
    }

    func testFromMeHasSenderMe() throws {
        let reader = MessagesReader(path: try MessagesFixture.make(now: now))
        let mine = try XCTUnwrap(try reader.recent(sinceHours: 24, limit: 80, now: now).first { $0.text == "sent by me" })

        XCTAssertTrue(mine.fromMe)
        XCTAssertEqual(mine.sender, "me")
        XCTAssertEqual(mine.chat, "+447700900001")
    }

    func testTextFromAttributedBodyWhenTextColumnIsNull() throws {
        let reader = MessagesReader(path: try MessagesFixture.make(now: now))
        let decoded = try XCTUnwrap(try reader.recent(sinceHours: 24, limit: 80, now: now).first { $0.text == "decoded from blob" })

        XCTAssertEqual(decoded.sender, "friend@example.com")
        XCTAssertEqual(decoded.chat, "Family")
        XCTAssertNil(decoded.kind)
    }

    func testAttachmentWithoutTextHasKind() throws {
        let reader = MessagesReader(path: try MessagesFixture.make(now: now))
        let first = try XCTUnwrap(try reader.recent(sinceHours: 24, limit: 80, now: now).first)

        XCTAssertEqual(first.text, "")
        XCTAssertEqual(first.kind, "attachment")
    }

    func testNamesResolverReplacesHandleInChatAndSender() throws {
        let reader = MessagesReader(path: try MessagesFixture.make(now: now))
        let messages = try reader.recent(sinceHours: 24, limit: 80, now: now, names: { $0 == "+447700900001" ? "Ann Lee" : nil })
        let old = try XCTUnwrap(messages.first { $0.text == "plain text old" })

        XCTAssertEqual(old.chat, "Ann Lee")
        XCTAssertEqual(old.sender, "Ann Lee")
        XCTAssertEqual(messages.first { $0.text == "decoded from blob" }?.sender, "friend@example.com")
    }

    func testMissingDatabaseIsUnavailable() {
        XCTAssertThrowsError(try MessagesReader(path: "/nonexistent/chat.db").recent(sinceHours: 24, limit: 80)) {
            guard case DataError.unavailable(.messages, _) = $0 else { return XCTFail("\($0)") }
        }
    }
}
