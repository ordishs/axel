import Foundation

public enum Source: String, CaseIterable, Codable, Sendable {
    case mail, messages, whatsapp, calendar, reminders, notes, contacts
}
