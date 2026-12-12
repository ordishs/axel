import Foundation
import SQLite3

struct SQLiteReader: Sendable {
    let path: String
    let source: Source

    static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func failure(_ detail: String) -> DataError {
        if access(path, R_OK) != 0 {
            let code = errno

            if code == EPERM || code == EACCES {
                return .permissionMissing(.fullDiskAccess)
            }

            if code == ENOENT || code == ENOTDIR {
                return .unavailable(source, reason: "its database is not on this Mac")
            }
        }

        return .unavailable(source, reason: detail)
    }

    func open() throws -> OpaquePointer {
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil)

        guard result == SQLITE_OK, let handle else {
            let detail = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite code \(result)"

            if let handle { sqlite3_close(handle) }

            throw failure(detail)
        }

        sqlite3_busy_timeout(handle, 3000)

        return handle
    }

    func run(_ sql: String, bind: (OpaquePointer) -> Void = { _ in }, row: (OpaquePointer) -> Void) throws {
        let db = try open()

        defer { sqlite3_close(db) }

        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(db, sql, -1, &statement, nil)

        guard prepared == SQLITE_OK, let statement else {
            throw failure(String(cString: sqlite3_errmsg(db)))
        }

        defer { sqlite3_finalize(statement) }

        bind(statement)

        while true {
            let step = sqlite3_step(statement)

            if step == SQLITE_ROW {
                row(statement)
            } else if step == SQLITE_DONE {
                break
            } else {
                throw failure(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    static func text(_ statement: OpaquePointer, _ column: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, column) else { return nil }

        return String(cString: pointer)
    }

    static func bind(_ statement: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(statement, index, value, -1, transient)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    static func escapeLike(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
    }
}
