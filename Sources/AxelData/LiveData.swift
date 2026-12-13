import Foundation

public struct LiveData: DataReading {
    private let mailReader = MailReader()
    private let messagesReader = MessagesReader()
    private let whatsappReader = WhatsAppReader()
    private let notesReader = NotesReader()
    private let eventSource = EventKitEvents()
    private let reminderSource = EventKitReminders()
    private let directory: ContactDirectory?

    public init(contactNames: Bool) {
        directory = contactNames ? ContactDirectory(provider: LiveContacts()) : nil
    }

    public func mail(_ query: MailQuery) async throws -> [MailItem] {
        try mailReader.list(query)
    }

    public func messages(sinceHours: Int, limit: Int) async throws -> [ChatMessage] {
        guard let directory else {
            return try messagesReader.recent(sinceHours: sinceHours, limit: limit)
        }

        return try messagesReader.recent(sinceHours: sinceHours, limit: limit, names: { try? directory.displayName(forHandle: $0) })
    }

    public func whatsapp(sinceHours: Int, limit: Int) async throws -> [ChatMessage] {
        try whatsappReader.recent(sinceHours: sinceHours, limit: limit)
    }

    public func events(in interval: DateInterval) async throws -> [CalendarEvent] {
        try await eventSource.events(in: interval)
    }

    public func reminders(dueBefore: Date?) async throws -> [Reminder] {
        ReminderFilter.due(try await reminderSource.open(), before: dueBefore)
    }

    public func notes(query: String, limit: Int) async throws -> [NoteHit] {
        try notesReader.search(query: query, limit: limit)
    }

    public func mailMessage(id: Int, maxChars: Int) async throws -> MailMessage? {
        try mailReader.message(id: id, maxChars: maxChars)
    }

    public func note(id: String, maxChars: Int) async throws -> Note? {
        try notesReader.read(id: id, maxChars: maxChars)
    }

    public func searchMessages(query: String, sinceDays: Int, limit: Int) async throws -> [ChatMessage] {
        guard let directory else {
            return try messagesReader.search(query: query, sinceDays: sinceDays, limit: limit)
        }

        return try messagesReader.search(query: query, sinceDays: sinceDays, limit: limit, names: { try? directory.displayName(forHandle: $0) })
    }

    public func searchWhatsapp(query: String, sinceDays: Int, limit: Int) async throws -> [ChatMessage] {
        try whatsappReader.search(query: query, sinceDays: sinceDays, limit: limit)
    }
}
