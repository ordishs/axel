import AxelData
import AxelTestSupport
import XCTest

final class NotesReaderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    func testSearchFindsWordInTitleAndBody() throws {
        let reader = NotesReader(path: try NotesFixture.make(now: now))
        let hits = try reader.search(query: "shopping", limit: 20)

        XCTAssertEqual(hits.map(\.id), ["N1", "N2"])
        XCTAssertEqual(hits[0].title, "Shopping list")
        XCTAssertEqual(hits[0].folder, "Notes")
        XCTAssertEqual(hits[1].folder, "Work")
    }

    func testAllWordsMustMatchWithoutCaseOrAccents() throws {
        let reader = NotesReader(path: try NotesFixture.make(now: now))

        XCTAssertEqual(try reader.search(query: "CAFE milk", limit: 20).map(\.id), ["N1"])
        XCTAssertEqual(try reader.search(query: "cafe march", limit: 20).map(\.id), [])
    }

    func testEmptyQueryReturnsNewest() throws {
        let reader = NotesReader(path: try NotesFixture.make(now: now))
        let hits = try reader.search(query: "", limit: 2)

        XCTAssertEqual(hits.map(\.id), ["N1", "N2"])
        XCTAssertEqual(hits[0].modified.timeIntervalSince1970, now.timeIntervalSince1970 - 100, accuracy: 0.001)
    }

    func testLockedAndDeletedNotesAreNeverReturned() throws {
        let reader = NotesReader(path: try NotesFixture.make(now: now))
        let ids = try reader.search(query: "", limit: 100).map(\.id)

        XCTAssertEqual(Set(ids), ["N1", "N2", "N6"])
        XCTAssertEqual(try reader.search(query: "secret", limit: 100).map(\.id), ["N6"])
    }

    func testExcerptIsAroundTheTerm() throws {
        let reader = NotesReader(path: try NotesFixture.make(now: now))
        let hit = try XCTUnwrap(try reader.search(query: "passphrase", limit: 20).first)

        XCTAssertTrue(hit.excerpt.contains("the secret passphrase is in the middle"), hit.excerpt)
        XCTAssertTrue(hit.excerpt.hasPrefix("…"))
        XCTAssertLessThan(hit.excerpt.count, 200)
    }

    func testMissingDatabaseIsUnavailable() {
        XCTAssertThrowsError(try NotesReader(path: "/nonexistent/NoteStore.sqlite").search(query: "", limit: 5)) {
            guard case DataError.unavailable(.notes, _) = $0 else { return XCTFail("\($0)") }
        }
    }
}
