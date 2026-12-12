import AxelData
import Foundation

public final class FakeData: DataReading, @unchecked Sendable {
    public var mailItems: [MailItem] = []
    public var messageItems: [ChatMessage] = []
    public var whatsappItems: [ChatMessage] = []
    public var eventItems: [CalendarEvent] = []
    public var reminderItems: [Reminder] = []
    public var noteItems: [NoteHit] = []
    public var errors: [Source: DataError] = [:]

    private let lock = NSLock()
    private var seenQueries: [MailQuery] = []
    private var seenIntervals: [DateInterval] = []
    private var seenDue: [Date?] = []

    public init() {}

    public var mailQueries: [MailQuery] { lock.withLock { seenQueries } }
    public var intervals: [DateInterval] { lock.withLock { seenIntervals } }
    public var dueBoundaries: [Date?] { lock.withLock { seenDue } }

    private func check(_ source: Source) throws {
        if let error = errors[source] { throw error }
    }

    public func mail(_ query: MailQuery) async throws -> [MailItem] {
        lock.withLock { seenQueries.append(query) }
        try check(.mail)

        return Array(mailItems.prefix(query.limit))
    }

    public func messages(sinceHours: Int, limit: Int) async throws -> [ChatMessage] {
        try check(.messages)

        return Array(messageItems.prefix(limit))
    }

    public func whatsapp(sinceHours: Int, limit: Int) async throws -> [ChatMessage] {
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
}
