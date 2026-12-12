import AxelData
import AxelTestSupport
import XCTest

final class WhatsAppReaderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    func testRecentWindowSkipsStatusSystemAndOldMessages() throws {
        let reader = WhatsAppReader(path: try WhatsAppFixture.make(now: now))
        let messages = try reader.recent(sinceHours: 24, limit: 80, now: now)

        XCTAssertEqual(messages.map(\.text), ["", "group from push name", "group from named member", "my reply", "direct hello"])
    }

    func testLimitAndGroupChatName() throws {
        let reader = WhatsAppReader(path: try WhatsAppFixture.make(now: now))
        let messages = try reader.recent(sinceHours: 24, limit: 3, now: now)

        XCTAssertEqual(messages.count, 3)
        XCTAssertEqual(messages[1].chat, "Climbing Group")
    }

    func testSendersUseMemberNameThenPushNameThenMe() throws {
        let reader = WhatsAppReader(path: try WhatsAppFixture.make(now: now))
        let messages = try reader.recent(sinceHours: 24, limit: 80, now: now)

        XCTAssertEqual(messages.first { $0.text == "group from named member" }?.sender, "Bea Member")
        XCTAssertEqual(messages.first { $0.text == "group from push name" }?.sender, "Push Only")
        XCTAssertEqual(messages.first { $0.text == "my reply" }?.sender, "me")
        XCTAssertEqual(messages.first { $0.text == "my reply" }?.fromMe, true)
        XCTAssertEqual(messages.first { $0.text == "direct hello" }?.sender, "Ann")
        XCTAssertEqual(messages.first { $0.text == "direct hello" }?.chat, "Ann Direct")
    }

    func testMediaMessageHasEmptyTextAndKind() throws {
        let reader = WhatsAppReader(path: try WhatsAppFixture.make(now: now))
        let media = try XCTUnwrap(try reader.recent(sinceHours: 24, limit: 80, now: now).first)

        XCTAssertEqual(media.text, "")
        XCTAssertEqual(media.kind, "audio")
        XCTAssertNil(try reader.recent(sinceHours: 24, limit: 80, now: now).last?.kind)
    }

    func testMissingDatabaseIsUnavailable() {
        XCTAssertThrowsError(try WhatsAppReader(path: "/nonexistent/ChatStorage.sqlite").recent(sinceHours: 24, limit: 80)) {
            guard case DataError.unavailable(.whatsapp, _) = $0 else { return XCTFail("\($0)") }
        }
    }
}
