import Foundation
import SQLite3

enum AttributedBodyDecoder {
    static func text(from blob: Data) -> String? {
        let bytes = [UInt8](blob)
        let marker = Array("NSString".utf8)

        guard bytes.count > marker.count + 6 else { return nil }

        var found: Int?

        for start in 0...(bytes.count - marker.count) where bytes[start] == marker[0] {
            if Array(bytes[start..<(start + marker.count)]) == marker {
                found = start

                break
            }
        }

        guard let found else { return nil }

        var position = found + marker.count + 5

        guard position < bytes.count else { return nil }

        var length = Int(bytes[position])

        if length == 0x81 {
            guard position + 2 < bytes.count else { return nil }

            length = Int(bytes[position + 1]) | (Int(bytes[position + 2]) << 8)
            position += 3
        } else if length == 0x82 {
            guard position + 4 < bytes.count else { return nil }

            length = Int(bytes[position + 1]) | (Int(bytes[position + 2]) << 8) | (Int(bytes[position + 3]) << 16) | (Int(bytes[position + 4]) << 24)
            position += 5
        } else {
            position += 1
        }

        guard length > 0, position + length <= bytes.count else { return nil }

        return String(decoding: bytes[position..<(position + length)], as: UTF8.self)
    }
}

public struct MessagesReader: Sendable {
    public let path: String

    public init(path: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path) {
        self.path = path
    }

    private var reader: SQLiteReader { SQLiteReader(path: path, source: .messages) }

    static func appleDate(_ raw: Int64) -> Date {
        let seconds = raw > 1_000_000_000_000 ? Double(raw) / 1_000_000_000 : Double(raw)

        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    static func appleRaw(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSinceReferenceDate * 1_000_000_000)
    }

    static func matches(_ text: String, _ query: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    func scan(since: Date, limit: Int, sqlLimit: Int?, names: (@Sendable (String) -> String?)?, keep: (ChatMessage) -> Bool) throws -> [ChatMessage] {
        var out: [ChatMessage] = []
        let raw = Self.appleRaw(since)

        let sql = """
        SELECT m.date, m.is_from_me, h.id, m.text, m.attributedBody, c.chat_identifier, c.display_name, m.cache_has_attachments
        FROM message m
        JOIN chat_message_join j ON j.message_id = m.ROWID
        JOIN chat c ON c.ROWID = j.chat_id
        LEFT JOIN handle h ON h.ROWID = m.handle_id
        WHERE m.date >= ?1
        ORDER BY m.date DESC
        LIMIT ?2
        """

        let bind: (OpaquePointer) -> Void = { statement in
            sqlite3_bind_int64(statement, 1, raw)
            sqlite3_bind_int(statement, 2, Int32(sqlLimit ?? -1))
        }

        try reader.run(sql, bind: bind, row: { statement in
            guard out.count < limit else { return }

            var text = SQLiteReader.text(statement, 3) ?? ""

            if text.isEmpty, let bytes = sqlite3_column_blob(statement, 4) {
                let blob = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 4)))

                text = AttributedBodyDecoder.text(from: blob) ?? ""
            }

            text = TextSafety.stripHidden(text.replacingOccurrences(of: "\u{FFFC}", with: ""))

            let fromMe = sqlite3_column_int(statement, 1) != 0
            let handle = SQLiteReader.text(statement, 2) ?? "unknown"
            let identifier = SQLiteReader.text(statement, 5) ?? ""
            let displayName = SQLiteReader.text(statement, 6) ?? ""
            let hasAttachment = sqlite3_column_int(statement, 7) != 0

            let message = ChatMessage(
                date: Self.appleDate(sqlite3_column_int64(statement, 0)),
                chat: displayName.isEmpty ? (names?(identifier) ?? identifier) : displayName,
                sender: fromMe ? "me" : (names?(handle) ?? handle),
                fromMe: fromMe,
                text: text,
                kind: text.isEmpty && hasAttachment ? "attachment" : nil
            )

            if keep(message) {
                out.append(message)
            }
        })

        return out
    }

    public func recent(sinceHours: Int, limit: Int, now: Date = Date(), names: (@Sendable (String) -> String?)? = nil) throws -> [ChatMessage] {
        try scan(since: now.addingTimeInterval(-Double(sinceHours) * 3600), limit: limit, sqlLimit: limit, names: names, keep: { _ in true })
    }

    public func search(query: String, sinceDays: Int, limit: Int, now: Date = Date(), names: (@Sendable (String) -> String?)? = nil) throws -> [ChatMessage] {
        try scan(since: now.addingTimeInterval(-Double(sinceDays) * 86400), limit: limit, sqlLimit: nil, names: names, keep: { message in
            Self.matches(message.text, query) || Self.matches(message.chat, query) || Self.matches(message.sender, query)
        })
    }
}
