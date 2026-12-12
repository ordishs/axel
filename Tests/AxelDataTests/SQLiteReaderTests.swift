@testable import AxelData
import AxelTestSupport
import XCTest

final class SQLiteReaderTests: XCTestCase {
    func testReadsRowsFromFixture() throws {
        let path = try SQLiteFixture.make(["CREATE TABLE t (a TEXT)", "INSERT INTO t VALUES ('x'), ('y')"])
        var rows: [String] = []

        try SQLiteReader(path: path, source: .mail).run("SELECT a FROM t ORDER BY a", bind: { _ in }) { rows.append(SQLiteReader.text($0, 0) ?? "") }

        XCTAssertEqual(rows, ["x", "y"])
    }

    func testMissingFileIsUnavailableWithReason() {
        XCTAssertThrowsError(try SQLiteReader(path: "/nonexistent/db", source: .notes).run("SELECT 1", bind: { _ in }, row: { _ in })) {
            guard case DataError.unavailable(.notes, let reason) = $0 else { return XCTFail("\($0)") }

            XCTAssertFalse(reason.isEmpty)
        }
    }

    func testBadSQLIsUnavailableNotCrash() throws {
        let path = try SQLiteFixture.make(["CREATE TABLE t (a TEXT)"])

        XCTAssertThrowsError(try SQLiteReader(path: path, source: .mail).run("SELECT missing FROM t", bind: { _ in }, row: { _ in })) {
            guard case DataError.unavailable(.mail, let reason) = $0 else { return XCTFail("\($0)") }

            XCTAssertTrue(reason.contains("missing"), reason)
        }
    }

    func testUnreadableFileIsPermissionMissing() throws {
        let path = try SQLiteFixture.make(["CREATE TABLE t (a TEXT)"])

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)

        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path) }

        XCTAssertThrowsError(try SQLiteReader(path: path, source: .mail).run("SELECT a FROM t", bind: { _ in }, row: { _ in })) {
            XCTAssertEqual($0 as? DataError, .permissionMissing(.fullDiskAccess))
        }
    }

    func testEscapeLike() {
        XCTAssertEqual(SQLiteReader.escapeLike("50%_a\\b"), "50\\%\\_a\\\\b")
    }
}
