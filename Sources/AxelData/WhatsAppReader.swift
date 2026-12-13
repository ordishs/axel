import Foundation
import SQLite3

public struct WhatsAppReader: Sendable {
    public let path: String

    public init(path: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite").path) {
        self.path = path
    }

    private var reader: SQLiteReader { SQLiteReader(path: path, source: .whatsapp) }

    static func typeName(_ code: Int) -> String {
        switch code {
        case 0: return "text"
        case 1: return "image"
        case 2: return "video"
        case 3: return "audio"
        case 4: return "contact"
        case 5: return "location"
        case 7: return "link"
        case 8: return "document"
        case 11: return "gif"
        case 15: return "sticker"
        default: return "other"
        }
    }

    static func filled(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }

        return text
    }

    public func recent(sinceHours: Int, limit: Int, now: Date = Date()) throws -> [ChatMessage] {
        try list(since: now.addingTimeInterval(-Double(sinceHours) * 3600), limit: limit, query: nil)
    }

    public func search(query: String, sinceDays: Int, limit: Int, now: Date = Date()) throws -> [ChatMessage] {
        try list(since: now.addingTimeInterval(-Double(sinceDays) * 86400), limit: limit, query: query)
    }

    func list(since date: Date, limit: Int, query: String?) throws -> [ChatMessage] {
        var out: [ChatMessage] = []
        let since = date.timeIntervalSinceReferenceDate
        let pattern = query.map { "%" + SQLiteReader.escapeLike($0) + "%" }
        let match = pattern == nil ? "" : "AND (m.ZTEXT LIKE ?3 ESCAPE '\\' OR s.ZPARTNERNAME LIKE ?3 ESCAPE '\\' OR m.ZPUSHNAME LIKE ?3 ESCAPE '\\' OR g.ZCONTACTNAME LIKE ?3 ESCAPE '\\')"

        let sql = """
        SELECT m.ZMESSAGEDATE, m.ZISFROMME, m.ZFROMJID, m.ZPUSHNAME, m.ZTEXT, m.ZMESSAGETYPE,
               s.ZCONTACTJID, s.ZPARTNERNAME, g.ZMEMBERJID, g.ZCONTACTNAME
        FROM ZWAMESSAGE m
        JOIN ZWACHATSESSION s ON s.Z_PK = m.ZCHATSESSION
        LEFT JOIN ZWAGROUPMEMBER g ON g.Z_PK = m.ZGROUPMEMBER
        WHERE s.ZSESSIONTYPE IN (0, 1)
          AND m.ZMESSAGETYPE != 6
          AND m.ZMESSAGEDATE >= ?1
          \(match)
        ORDER BY m.ZMESSAGEDATE DESC
        LIMIT ?2
        """

        let bind: (OpaquePointer) -> Void = { statement in
            sqlite3_bind_double(statement, 1, since)
            sqlite3_bind_int(statement, 2, Int32(limit))

            if let pattern {
                SQLiteReader.bind(statement, 3, pattern)
            }
        }

        try reader.run(sql, bind: bind, row: { statement in
            let fromMe = sqlite3_column_int(statement, 1) != 0
            let senderName = Self.filled(SQLiteReader.text(statement, 9)) ?? Self.filled(SQLiteReader.text(statement, 3))
            let senderID = Self.filled(SQLiteReader.text(statement, 8)) ?? Self.filled(SQLiteReader.text(statement, 2)) ?? "unknown"
            let chatID = SQLiteReader.text(statement, 6) ?? ""
            let type = Self.typeName(Int(sqlite3_column_int(statement, 5)))
            let text = TextSafety.stripHidden(SQLiteReader.text(statement, 4) ?? "")

            out.append(ChatMessage(
                date: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 0)),
                chat: Self.filled(SQLiteReader.text(statement, 7)) ?? chatID,
                sender: fromMe ? "me" : (senderName ?? senderID),
                fromMe: fromMe,
                text: text,
                kind: type == "text" ? nil : type
            ))
        })

        return out
    }
}
