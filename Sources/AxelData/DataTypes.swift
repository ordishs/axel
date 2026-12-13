import Foundation

public enum Source: String, CaseIterable, Codable, Sendable {
    case mail, messages, whatsapp, calendar, reminders, notes, contacts

    public var displayName: String {
        switch self {
        case .mail: return "Mail"
        case .messages: return "Messages"
        case .whatsapp: return "WhatsApp"
        case .calendar: return "Calendar"
        case .reminders: return "Reminders"
        case .notes: return "Notes"
        case .contacts: return "Contacts"
        }
    }
}

public enum Permission: String, Sendable, CaseIterable, Codable {
    case fullDiskAccess, calendars, reminders, contacts

    public var displayName: String {
        switch self {
        case .fullDiskAccess: return "Full Disk Access"
        case .calendars: return "Calendars"
        case .reminders: return "Reminders"
        case .contacts: return "Contacts"
        }
    }
}

public enum DataError: Error, Equatable, Sendable {
    case permissionMissing(Permission)
    case unavailable(Source, reason: String)
}

public struct MailItem: Sendable, Equatable {
    public var id: Int
    public var date: Date
    public var read: Bool
    public var flagged: Bool
    public var from: String
    public var subject: String
    public var preview: String
    public var mailbox: String
    public var account: String

    public init(id: Int, date: Date, read: Bool, flagged: Bool = false, from: String, subject: String, preview: String, mailbox: String = "INBOX", account: String = "") {
        self.id = id
        self.date = date
        self.read = read
        self.flagged = flagged
        self.from = from
        self.subject = subject
        self.preview = preview
        self.mailbox = mailbox
        self.account = account
    }
}

public struct MailQuery: Sendable, Equatable {
    public var sinceDays: Int
    public var limit: Int
    public var unreadOnly: Bool
    public var search: String?

    public init(sinceDays: Int, limit: Int, unreadOnly: Bool = false, search: String? = nil) {
        self.sinceDays = sinceDays
        self.limit = limit
        self.unreadOnly = unreadOnly
        self.search = search
    }
}

public struct ChatMessage: Sendable, Equatable {
    public var date: Date
    public var chat: String
    public var sender: String
    public var fromMe: Bool
    public var text: String
    public var kind: String?

    public init(date: Date, chat: String, sender: String, fromMe: Bool, text: String, kind: String? = nil) {
        self.date = date
        self.chat = chat
        self.sender = sender
        self.fromMe = fromMe
        self.text = text
        self.kind = kind
    }
}

public struct CalendarEvent: Sendable, Equatable {
    public var start: Date
    public var end: Date
    public var allDay: Bool
    public var title: String
    public var location: String?
    public var calendar: String

    public init(start: Date, end: Date, allDay: Bool = false, title: String, location: String? = nil, calendar: String = "") {
        self.start = start
        self.end = end
        self.allDay = allDay
        self.title = title
        self.location = location
        self.calendar = calendar
    }
}

public struct Reminder: Sendable, Equatable {
    public var title: String
    public var list: String
    public var due: Date?
    public var dueHasTime: Bool
    public var priority: Int
    public var notes: String?

    public init(title: String, list: String, due: Date? = nil, dueHasTime: Bool = false, priority: Int = 0, notes: String? = nil) {
        self.title = title
        self.list = list
        self.due = due
        self.dueHasTime = dueHasTime
        self.priority = priority
        self.notes = notes
    }
}

public struct NoteHit: Sendable, Equatable {
    public var id: String
    public var title: String
    public var folder: String
    public var modified: Date
    public var excerpt: String

    public init(id: String, title: String, folder: String, modified: Date, excerpt: String) {
        self.id = id
        self.title = title
        self.folder = folder
        self.modified = modified
        self.excerpt = excerpt
    }
}

public struct MailMessage: Sendable, Equatable {
    public var item: MailItem
    public var to: [String]
    public var cc: [String]
    public var body: String
    public var bodyAvailable: Bool
    public var truncated: Bool
    public var attachments: [String]

    public init(item: MailItem, to: [String] = [], cc: [String] = [], body: String, bodyAvailable: Bool = true, truncated: Bool = false, attachments: [String] = []) {
        self.item = item
        self.to = to
        self.cc = cc
        self.body = body
        self.bodyAvailable = bodyAvailable
        self.truncated = truncated
        self.attachments = attachments
    }
}

public struct Note: Sendable, Equatable {
    public var id: String
    public var title: String
    public var folder: String
    public var modified: Date
    public var text: String
    public var truncated: Bool

    public init(id: String, title: String, folder: String, modified: Date, text: String, truncated: Bool = false) {
        self.id = id
        self.title = title
        self.folder = folder
        self.modified = modified
        self.text = text
        self.truncated = truncated
    }
}
