import Foundation
import SQLite3

public struct MailReader: Sendable {
    public let indexPath: String
    public let accountsPath: String?
    public let rootPath: String

    public init(
        indexPath: String = NSHomeDirectory() + "/Library/Mail/V10/MailData/Envelope Index",
        accountsPath: String? = NSHomeDirectory() + "/Library/Accounts/Accounts4.sqlite",
        rootPath: String = NSHomeDirectory() + "/Library/Mail/V10"
    ) {
        self.indexPath = indexPath
        self.accountsPath = accountsPath
        self.rootPath = rootPath
    }

    struct Mailbox {
        let id: Int
        let url: String
        let host: String
        let path: String

        var leaf: String {
            path.split(separator: "/").last.map { String($0).lowercased() } ?? ""
        }

        var isJunkOrTrash: Bool {
            ["trash", "deleted items", "deleted messages", "junk", "junk email", "spam", "bin"].contains(leaf)
        }
    }

    private var reader: SQLiteReader { SQLiteReader(path: indexPath, source: .mail) }

    func accountNames() -> [String: String] {
        guard let accountsPath else { return [:] }

        var names: [String: String] = [:]
        let accounts = SQLiteReader(path: accountsPath, source: .mail)

        try? accounts.run("SELECT ZIDENTIFIER, ZACCOUNTDESCRIPTION, ZUSERNAME FROM ZACCOUNT WHERE ZIDENTIFIER IS NOT NULL", row: { statement in
            guard let identifier = SQLiteReader.text(statement, 0) else { return }

            let description = SQLiteReader.text(statement, 1) ?? ""
            let username = SQLiteReader.text(statement, 2) ?? ""

            names[identifier.uppercased()] = description.isEmpty ? username : description
        })

        return names
    }

    static func split(url: String) -> (host: String, path: String) {
        guard let components = URLComponents(string: url) else { return ("", url) }

        let host = components.host ?? ""
        let path = (components.percentEncodedPath.removingPercentEncoding ?? components.path).trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        return (host, path)
    }

    static func label(host: String, names: [String: String]) -> String {
        if let name = names[host.uppercased()], !name.isEmpty {
            return name
        }

        return "account-\(host.prefix(8).lowercased())"
    }

    static func sender(address: String?, comment: String?) -> String {
        let address = address ?? "unknown"

        guard let comment, !comment.isEmpty, comment != address else { return address }

        return "\(comment) <\(address)>"
    }

    func mailboxes() throws -> [Mailbox] {
        var out: [Mailbox] = []

        try reader.run("SELECT ROWID, url FROM mailboxes ORDER BY url", row: { statement in
            let url = SQLiteReader.text(statement, 1) ?? ""
            let parts = Self.split(url: url)

            out.append(Mailbox(id: Int(sqlite3_column_int64(statement, 0)), url: url, host: parts.host, path: parts.path))
        })

        return out
    }

    public func list(_ query: MailQuery, now: Date = Date()) throws -> [MailItem] {
        let boxes = try mailboxes()
        let byID = Dictionary(boxes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let scope = boxes.filter { !$0.isJunkOrTrash }.map(\.id)

        guard !scope.isEmpty else { return [] }

        var conditions = ["m.deleted = 0", "m.mailbox IN (\(scope.map { _ in "?" }.joined(separator: ",")))", "m.date_received >= ?"]
        var binders: [(OpaquePointer, Int32) -> Void] = scope.map { id in { sqlite3_bind_int64($0, $1, Int64(id)) } }
        let since = Int64(now.addingTimeInterval(-Double(query.sinceDays) * 86400).timeIntervalSince1970)

        binders.append { sqlite3_bind_int64($0, $1, since) }

        if query.unreadOnly {
            conditions.append("m.read = 0")
        }

        if let search = query.search, !search.isEmpty {
            let pattern = "%" + SQLiteReader.escapeLike(search) + "%"

            conditions.append("((COALESCE(m.subject_prefix, '') || s.subject) LIKE ? ESCAPE '\\' OR a.address LIKE ? ESCAPE '\\' OR a.comment LIKE ? ESCAPE '\\' OR sm.summary LIKE ? ESCAPE '\\')")

            for _ in 0..<4 {
                binders.append { SQLiteReader.bind($0, $1, pattern) }
            }
        }

        let limit = Int32(query.limit)

        binders.append { sqlite3_bind_int($0, $1, limit) }

        let sql = """
        SELECT m.ROWID, m.date_received, m.read, m.flagged, m.subject_prefix, s.subject, a.address, a.comment, m.mailbox, sm.summary
        FROM messages m
        JOIN subjects s ON s.ROWID = m.subject
        LEFT JOIN addresses a ON a.ROWID = m.sender
        LEFT JOIN summaries sm ON sm.ROWID = m.summary
        WHERE \(conditions.joined(separator: " AND "))
        ORDER BY m.date_received DESC
        LIMIT ?
        """

        let names = accountNames()
        var out: [MailItem] = []

        try reader.run(sql, bind: { statement in
            for (index, binder) in binders.enumerated() {
                binder(statement, Int32(index + 1))
            }
        }, row: { statement in
            let box = byID[Int(sqlite3_column_int64(statement, 8))]
            let subject = (SQLiteReader.text(statement, 4) ?? "") + (SQLiteReader.text(statement, 5) ?? "")

            out.append(MailItem(
                id: Int(sqlite3_column_int64(statement, 0)),
                date: Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 1))),
                read: sqlite3_column_int(statement, 2) != 0,
                flagged: sqlite3_column_int(statement, 3) != 0,
                from: TextSafety.stripHidden(Self.sender(address: SQLiteReader.text(statement, 6), comment: SQLiteReader.text(statement, 7))),
                subject: TextSafety.stripHidden(subject),
                preview: TextSafety.stripHidden(SQLiteReader.text(statement, 9) ?? ""),
                mailbox: box?.path ?? "",
                account: Self.label(host: box?.host ?? "", names: names)
            ))
        })

        return out
    }

    public func message(id: Int, maxChars: Int) throws -> MailMessage? {
        let boxes = try mailboxes()
        let byID = Dictionary(boxes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let names = accountNames()
        var found: (item: MailItem, box: Mailbox?)?

        let sql = """
        SELECT m.date_received, m.read, m.flagged, m.subject_prefix, s.subject, a.address, a.comment, m.mailbox, sm.summary
        FROM messages m
        JOIN subjects s ON s.ROWID = m.subject
        LEFT JOIN addresses a ON a.ROWID = m.sender
        LEFT JOIN summaries sm ON sm.ROWID = m.summary
        WHERE m.ROWID = ?1 AND m.deleted = 0
        """

        try reader.run(sql, bind: { sqlite3_bind_int64($0, 1, Int64(id)) }, row: { statement in
            let box = byID[Int(sqlite3_column_int64(statement, 7))]
            let subject = (SQLiteReader.text(statement, 3) ?? "") + (SQLiteReader.text(statement, 4) ?? "")

            found = (MailItem(
                id: id,
                date: Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 0))),
                read: sqlite3_column_int(statement, 1) != 0,
                flagged: sqlite3_column_int(statement, 2) != 0,
                from: TextSafety.stripHidden(Self.sender(address: SQLiteReader.text(statement, 5), comment: SQLiteReader.text(statement, 6))),
                subject: TextSafety.stripHidden(subject),
                preview: TextSafety.stripHidden(SQLiteReader.text(statement, 8) ?? ""),
                mailbox: box?.path ?? "",
                account: Self.label(host: box?.host ?? "", names: names)
            ), box)
        })

        guard let found, let box = found.box, !box.isJunkOrTrash else { return nil }

        var message = MailMessage(item: found.item, body: "", bodyAvailable: false)

        try? reader.run("""
        SELECT r.type, a.address, a.comment FROM recipients r JOIN addresses a ON a.ROWID = r.address
        WHERE r.message = ?1 ORDER BY r.type, r.position
        """, bind: { sqlite3_bind_int64($0, 1, Int64(id)) }, row: { statement in
            let entry = TextSafety.stripHidden(Self.sender(address: SQLiteReader.text(statement, 1), comment: SQLiteReader.text(statement, 2)))

            if sqlite3_column_int(statement, 0) == 1 {
                message.cc.append(entry)
            } else {
                message.to.append(entry)
            }
        })

        guard let file = EmlxLocator.find(root: rootPath, mailboxURL: box.url, id: id), let raw = try? Data(contentsOf: file) else {
            return message
        }

        let content = MIME.parse(EmlxLocator.rfc822(from: raw))
        let body = TextSafety.stripHidden(content.text ?? "")

        message.bodyAvailable = !body.isEmpty
        message.truncated = body.count > maxChars
        message.body = String(body.prefix(maxChars))
        message.attachments = content.attachments.map { TextSafety.stripHidden($0) }

        return message
    }
}
