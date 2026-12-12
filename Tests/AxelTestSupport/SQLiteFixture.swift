import Foundation
import SQLite3

public enum SQLiteFixture {
    public struct Failure: Error {
        public let message: String
    }

    public static func make(_ statements: [String]) throws -> String {
        let path = TestFolders.make().appendingPathComponent("fixture.sqlite").path
        var handle: OpaquePointer?

        guard sqlite3_open(path, &handle) == SQLITE_OK, let handle else {
            throw Failure(message: "cannot create \(path)")
        }

        defer { sqlite3_close(handle) }

        for statement in statements {
            var message: UnsafeMutablePointer<CChar>?

            guard sqlite3_exec(handle, statement, nil, nil, &message) == SQLITE_OK else {
                let text = message.map { String(cString: $0) } ?? "unknown"

                sqlite3_free(message)

                throw Failure(message: "\(text) in: \(statement)")
            }
        }

        return path
    }
}
