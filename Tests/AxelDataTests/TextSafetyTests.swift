import AxelData
import XCTest

final class TextSafetyTests: XCTestCase {
    func testStripHiddenRemovesZeroWidthAndBidiControls() {
        XCTAssertEqual(TextSafety.stripHidden("a\u{200B}b\u{202E}c\u{2066}d\u{FEFF}e\u{07}f"), "abcdef")
    }

    func testStripHiddenKeepsNormalTextEmojiAndJoiners() {
        XCTAssertEqual(TextSafety.stripHidden("héllo 👋🏽 שלום"), "héllo 👋🏽 שלום")
        XCTAssertEqual(TextSafety.stripHidden("👨‍👩‍👧"), "👨‍👩‍👧")
        XCTAssertEqual(TextSafety.stripHidden("line\none\ttab"), "line\none\ttab")
    }

    func testDisplayNames() {
        XCTAssertEqual(Source.allCases.map(\.displayName), ["Mail", "Messages", "WhatsApp", "Calendar", "Reminders", "Notes", "Contacts"])
        XCTAssertEqual(Permission.allCases.map(\.displayName), ["Full Disk Access", "Calendars", "Reminders", "Contacts"])
    }
}
