import Foundation

public protocol DataReading: Sendable {
    func mail(_ query: MailQuery) async throws -> [MailItem]
    func messages(sinceHours: Int, limit: Int) async throws -> [ChatMessage]
    func whatsapp(sinceHours: Int, limit: Int) async throws -> [ChatMessage]
    func events(in interval: DateInterval) async throws -> [CalendarEvent]
    func reminders(dueBefore: Date?) async throws -> [Reminder]
    func notes(query: String, limit: Int) async throws -> [NoteHit]
    func mailMessage(id: Int, maxChars: Int) async throws -> MailMessage?
    func note(id: String, maxChars: Int) async throws -> Note?
    func searchMessages(query: String, sinceDays: Int, limit: Int) async throws -> [ChatMessage]
    func searchWhatsapp(query: String, sinceDays: Int, limit: Int) async throws -> [ChatMessage]
}
