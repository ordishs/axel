import Foundation

public protocol DataReading: Sendable {
    func mail(_ query: MailQuery) async throws -> [MailItem]
    func messages(sinceHours: Int, limit: Int) async throws -> [ChatMessage]
    func whatsapp(sinceHours: Int, limit: Int) async throws -> [ChatMessage]
    func events(in interval: DateInterval) async throws -> [CalendarEvent]
    func reminders(dueBefore: Date?) async throws -> [Reminder]
    func notes(query: String, limit: Int) async throws -> [NoteHit]
}
