import AxelData
import Foundation

public final class FakeData: DataReading, @unchecked Sendable {
    public var mailItems: [MailItem] = []
    public var messageItems: [ChatMessage] = []
    public var whatsappItems: [ChatMessage] = []
    public var eventItems: [CalendarEvent] = []
    public var reminderItems: [Reminder] = []
    public var noteItems: [NoteHit] = []
    public var mailMessages: [Int: MailMessage] = [:]
    public var fullNotes: [String: Note] = [:]
    public var failNoteRead = false
    public var mailDelay: TimeInterval = 0
    public var errors: [Source: DataError] = [:]

    private let lock = NSLock()
    private var seenQueries: [MailQuery] = []
    private var seenIntervals: [DateInterval] = []
    private var seenDue: [Date?] = []
    private var seenSearches: [String] = []
    private var seenWindows: [String] = []

    public init() {}

    public var mailQueries: [MailQuery] { lock.withLock { seenQueries } }
    public var intervals: [DateInterval] { lock.withLock { seenIntervals } }
    public var dueBoundaries: [Date?] { lock.withLock { seenDue } }
    public var searches: [String] { lock.withLock { seenSearches } }
    public var windows: [String] { lock.withLock { seenWindows } }

    private func check(_ source: Source) throws {
        if let error = errors[source] { throw error }
    }

    public func mail(_ query: MailQuery) async throws -> [MailItem] {
        lock.withLock { seenQueries.append(query) }
        try check(.mail)

        if mailDelay > 0 {
            try await Task.sleep(nanoseconds: UInt64(mailDelay * 1_000_000_000))
        }

        return Array(mailItems.prefix(query.limit))
    }

    public func messages(sinceHours: Int, limit: Int) async throws -> [ChatMessage] {
        lock.withLock { seenWindows.append("messages:\(sinceHours):\(limit)") }
        try check(.messages)

        return Array(messageItems.prefix(limit))
    }

    public func whatsapp(sinceHours: Int, limit: Int) async throws -> [ChatMessage] {
        lock.withLock { seenWindows.append("whatsapp:\(sinceHours):\(limit)") }
        try check(.whatsapp)

        return Array(whatsappItems.prefix(limit))
    }

    public func events(in interval: DateInterval) async throws -> [CalendarEvent] {
        lock.withLock { seenIntervals.append(interval) }
        try check(.calendar)

        return eventItems
    }

    public func reminders(dueBefore: Date?) async throws -> [Reminder] {
        lock.withLock { seenDue.append(dueBefore) }
        try check(.reminders)

        return reminderItems
    }

    public func notes(query: String, limit: Int) async throws -> [NoteHit] {
        try check(.notes)

        return Array(noteItems.prefix(limit))
    }

    public func mailMessage(id: Int, maxChars: Int) async throws -> MailMessage? {
        try check(.mail)

        guard var message = mailMessages[id] else { return nil }

        message.truncated = message.body.count > maxChars
        message.body = String(message.body.prefix(maxChars))

        return message
    }

    public func note(id: String, maxChars: Int) async throws -> Note? {
        try check(.notes)

        if failNoteRead {
            throw DataError.unavailable(.notes, reason: "The Notes database is locked.")
        }

        guard var note = fullNotes[id] else { return nil }

        note.truncated = note.text.count > maxChars
        note.text = String(note.text.prefix(maxChars))

        return note
    }

    public func searchMessages(query: String, sinceDays: Int, limit: Int) async throws -> [ChatMessage] {
        lock.withLock { seenSearches.append("messages:\(query):\(sinceDays):\(limit)") }
        try check(.messages)

        return Array(messageItems.filter { $0.text.localizedCaseInsensitiveContains(query) }.prefix(limit))
    }

    public func searchWhatsapp(query: String, sinceDays: Int, limit: Int) async throws -> [ChatMessage] {
        lock.withLock { seenSearches.append("whatsapp:\(query):\(sinceDays):\(limit)") }
        try check(.whatsapp)

        return Array(whatsappItems.filter { $0.text.localizedCaseInsensitiveContains(query) }.prefix(limit))
    }
}
