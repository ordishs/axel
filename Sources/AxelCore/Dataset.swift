import Foundation

public enum FieldValue: Equatable, Sendable {
    case text(String)
    case number(Int)
    case flag(Bool)
    case date(Date)
    case none
}

public enum FieldType: Equatable, Sendable {
    case text, number, flag, date
}

public struct Item: Equatable, Sendable {
    public var fields: [String: FieldValue]

    public init(fields: [String: FieldValue]) {
        self.fields = fields
    }

    public func text(_ name: String) -> String {
        if case .text(let value) = fields[name] { return value }

        return ""
    }
}

public enum DatasetKind: String, Sendable, CaseIterable {
    case mail, messages, whatsapp, calendar, reminders, notes

    public var fieldList: [(name: String, type: FieldType)] {
        switch self {
        case .mail:
            return [("id", .number), ("date", .date), ("read", .flag), ("flagged", .flag), ("from", .text), ("subject", .text), ("preview", .text), ("mailbox", .text), ("account", .text)]
        case .messages, .whatsapp:
            return [("date", .date), ("chat", .text), ("from", .text), ("from_me", .flag), ("text", .text), ("kind", .text)]
        case .calendar:
            return [("start", .date), ("end", .date), ("all_day", .flag), ("title", .text), ("location", .text), ("calendar", .text)]
        case .reminders:
            return [("due", .date), ("overdue", .flag), ("list", .text), ("title", .text), ("priority", .number), ("notes", .text)]
        case .notes:
            return [("id", .text), ("title", .text), ("folder", .text), ("modified", .date), ("excerpt", .text)]
        }
    }

    public var fieldNames: [String] {
        fieldList.map(\.name)
    }

    public func type(of field: String) -> FieldType? {
        fieldList.first { $0.name == field }?.type
    }

    public var heading: String {
        switch self {
        case .mail: return "MAIL"
        case .messages: return "IMESSAGE"
        case .whatsapp: return "WHATSAPP"
        case .calendar: return "CALENDAR"
        case .reminders: return "REMINDERS"
        case .notes: return "NOTES"
        }
    }
}

public struct Dataset: Equatable, Sendable {
    public var kind: DatasetKind
    public var items: [Item]
    public var unavailable: Bool

    public init(kind: DatasetKind, items: [Item], unavailable: Bool = false) {
        self.kind = kind
        self.items = items
        self.unavailable = unavailable
    }
}
