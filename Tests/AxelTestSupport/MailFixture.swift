import Foundation

public struct MailFixture {
    public let indexPath: String
    public let accountsPath: String
    public let now: Date

    public static let longSummary = String(repeating: "Lorem ipsum dolor sit amet. ", count: 40).prefix(900).description

    public static let account = "AAAAAAAA-0000-0000-0000-000000000001"

    public static func emlx(_ message: String) -> Data {
        let body = Data(message.utf8)

        return Data("\(body.count)\n".utf8) + body + Data("<?xml version=\"1.0\"?><plist><dict/></plist>".utf8)
    }

    public static func makeRoot(mailbox: String = "INBOX", files: [String: Data]) throws -> String {
        let root = TestFolders.make()
        var folder = root.appendingPathComponent(account, isDirectory: true)

        for part in mailbox.split(separator: "/") {
            folder.appendPathComponent(String(part) + ".mbox", isDirectory: true)
        }

        for (path, data) in files {
            let file = folder.appendingPathComponent("STORE-1/Data", isDirectory: true).appendingPathComponent(path)

            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }

        return root.path
    }

    public init(now: Date = Date(timeIntervalSince1970: 1_797_000_000)) throws {
        self.now = now

        let t = Int(now.timeIntervalSince1970)
        let a = "AAAAAAAA-0000-0000-0000-000000000001"
        let b = "BBBBBBBB-0000-0000-0000-000000000002"

        indexPath = try SQLiteFixture.make([
            "CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT NOT NULL)",
            "CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY, address TEXT NOT NULL, comment TEXT NOT NULL)",
            "CREATE TABLE summaries (ROWID INTEGER PRIMARY KEY, summary TEXT NOT NULL)",
            "CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT NOT NULL, total_count INTEGER NOT NULL DEFAULT 0, unread_count INTEGER NOT NULL DEFAULT 0)",
            "CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, sender INTEGER, subject_prefix TEXT, subject INTEGER NOT NULL, summary INTEGER, date_received INTEGER, mailbox INTEGER NOT NULL, read INTEGER NOT NULL DEFAULT 0, flagged INTEGER NOT NULL DEFAULT 0, deleted INTEGER NOT NULL DEFAULT 0)",
            "CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER NOT NULL, address INTEGER NOT NULL, type INTEGER, position INTEGER)",
            "INSERT INTO recipients (message, address, type, position) VALUES (1000, 2, 0, 0), (1000, 3, 0, 1), (1000, 1, 1, 0)",
            "INSERT INTO mailboxes (ROWID, url) VALUES (1, 'imap://\(a)/INBOX'), (2, 'imap://\(a)/%5BGmail%5D/Spam'), (3, 'imap://\(a)/Archive'), (4, 'imap://\(b)/INBOX'), (5, 'imap://\(a)/Trash')",
            "INSERT INTO addresses (ROWID, address, comment) VALUES (1, 'billing@acme.com', 'Acme Billing'), (2, 'bob@example.com', ''), (3, 'ann@x.org', 'Ann Lee'), (4, 'spam@junk.biz', 'Prize Desk')",
            "INSERT INTO subjects (ROWID, subject) VALUES (1, 'Invoice 42'), (2, 'Lunch'), (3, 'Zero' || char(8203) || 'Width' || char(8238) || 'Mark'), (4, 'Hello from B'), (5, 'Old invoice'), (6, 'WIN money'), (7, 'Deleted thing'), (8, 'Trashed thing')",
            "INSERT INTO summaries (ROWID, summary) VALUES (1, 'Please pay invoice 42 by Friday'), (2, '\(Self.longSummary)'), (3, 'The quarterly numbers are attached'), (4, 'You won a prize')",
            """
            INSERT INTO messages (ROWID, sender, subject_prefix, subject, summary, date_received, mailbox, read, flagged, deleted) VALUES
              (1000, 1, '', 1, 1, \(t - 3600), 1, 0, 1, 0),
              (1001, 2, 'Re: ', 2, 2, \(t - 86400), 1, 1, 0, 0),
              (1002, 3, '', 3, NULL, \(t - 3 * 86400), 3, 1, 0, 0),
              (1003, 2, '', 4, 3, \(t - 10 * 86400), 4, 0, 0, 0),
              (1004, 1, '', 5, NULL, \(t - 40 * 86400), 1, 1, 0, 0),
              (1005, 4, '', 6, 4, \(t - 1800), 2, 0, 0, 0),
              (1006, 2, '', 7, NULL, \(t - 600), 1, 0, 0, 1),
              (1007, 2, '', 8, NULL, \(t - 1200), 5, 1, 0, 0)
            """,
        ])

        accountsPath = try SQLiteFixture.make([
            "CREATE TABLE ZACCOUNT (ZIDENTIFIER TEXT, ZACCOUNTDESCRIPTION TEXT, ZUSERNAME TEXT)",
            "INSERT INTO ZACCOUNT VALUES ('\(a)', 'Work', 'me@work.example')",
        ])
    }
}
