import AxelData
import Foundation

public struct Recipe: Equatable, Sendable {
    public var name: String
    public var trigger: Trigger
    public var steps: [Step]

    public init(name: String, trigger: Trigger, steps: [Step]) {
        self.name = name
        self.trigger = trigger
        self.steps = steps
    }
}

public struct TimeOfDay: Equatable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    public init?(text: String) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)

        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2 else { return nil }

        guard parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }), let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }

        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }

        self.init(hour: hour, minute: minute)
    }

    public var text: String {
        String(format: "%02d:%02d", hour, minute)
    }
}

public enum Weekday: String, CaseIterable, Equatable, Sendable {
    case mon, tue, wed, thu, fri, sat, sun
}

public enum Trigger: Equatable, Sendable {
    case manual
    case daily(TimeOfDay)
    case weekly(Set<Weekday>, TimeOfDay)
    case everyHours(Int)
}

public enum CalendarRange: String, CaseIterable, Equatable, Sendable {
    case today, tomorrow, next_7_days
}

public enum ReminderDue: String, CaseIterable, Equatable, Sendable {
    case today_or_overdue, next_7_days, all_open
}

public enum RecipeLimits {
    public static let sinceDays = 1...30
    public static let sinceHours = 1...168
    public static let mailLimit = 1...200
    public static let chatLimit = 1...200
    public static let notesLimit = 1...100
    public static let previewChars = 0...2000
    public static let hoursCount = 1...24
    public static let shapeCount = 1...1000
    public static let trimChars = 0...2000
    public static let queryLength = 200
    public static let readLimit = 1...20
    public static let readChars = 200...20000

    public static let defaultSinceDays = 2
    public static let defaultSinceHours = 24
    public static let defaultMailLimit = 60
    public static let defaultChatLimit = 80
    public static let defaultNotesLimit = 20
    public static let defaultPreviewChars = 400
    public static let defaultReadLimit = 5
    public static let defaultReadChars = 4000
}

public enum ReadAction: Equatable, Sendable {
    case mailList(sinceDays: Int, limit: Int, unreadOnly: Bool, previewChars: Int)
    case mailSearch(query: String, sinceDays: Int, limit: Int, previewChars: Int)
    case mailRead(from: String, limit: Int, chars: Int)
    case calendarEvents(CalendarRange)
    case remindersList(ReminderDue)
    case messagesRecent(sinceHours: Int, limit: Int)
    case messagesSearch(query: String, sinceDays: Int, limit: Int)
    case whatsappRecent(sinceHours: Int, limit: Int)
    case whatsappSearch(query: String, sinceDays: Int, limit: Int)
    case notesSearch(query: String, limit: Int)
    case notesRead(from: String, limit: Int, chars: Int)
    indirect case sinceLastRun(ReadAction)

    public var base: ReadAction {
        if case .sinceLastRun(let inner) = self { return inner.base }

        return self
    }

    public var usesLastRun: Bool {
        if case .sinceLastRun = self { return true }

        return false
    }

    public var hasTimeRange: Bool {
        switch base {
        case .mailList, .mailSearch, .messagesRecent, .messagesSearch, .whatsappRecent, .whatsappSearch: return true
        default: return false
        }
    }

    public func withLastRun(_ on: Bool) -> ReadAction {
        on && hasTimeRange ? .sinceLastRun(base) : base
    }

    public var source: Source {
        switch self {
        case .sinceLastRun(let inner): return inner.source
        case .mailList, .mailSearch, .mailRead: return .mail
        case .calendarEvents: return .calendar
        case .remindersList: return .reminders
        case .messagesRecent, .messagesSearch: return .messages
        case .whatsappRecent, .whatsappSearch: return .whatsapp
        case .notesSearch, .notesRead: return .notes
        }
    }

    public var name: String {
        switch self {
        case .sinceLastRun(let inner): return inner.name
        case .mailList: return "mail.list"
        case .mailSearch: return "mail.search"
        case .mailRead: return "mail.read"
        case .calendarEvents: return "calendar.events"
        case .remindersList: return "reminders.list"
        case .messagesRecent: return "messages.recent"
        case .messagesSearch: return "messages.search"
        case .whatsappRecent: return "whatsapp.recent"
        case .whatsappSearch: return "whatsapp.search"
        case .notesSearch: return "notes.search"
        case .notesRead: return "notes.read"
        }
    }

    public var from: String? {
        switch self {
        case .mailRead(let from, _, _), .notesRead(let from, _, _): return from
        default: return nil
        }
    }

    public static let names = ["mail.list", "mail.search", "mail.read", "calendar.events", "reminders.list", "messages.recent", "messages.search", "whatsapp.recent", "whatsapp.search", "notes.search", "notes.read"]
}

public enum FieldTest: Equatable, Sendable {
    case equals(String)
    case contains(String)
    case notContains(String)
    case startsWith(String)
    case notStartsWith(String)
    case isTrue
    case isFalse
}

public struct Condition: Equatable, Sendable {
    public var field: String
    public var test: FieldTest

    public init(field: String, test: FieldTest) {
        self.field = field
        self.test = test
    }
}

public enum ShapeAction: Equatable, Sendable {
    case filter([Condition])
    case limit(Int)
    case trim(field: String, chars: Int)

    public var name: String {
        switch self {
        case .filter: return "filter"
        case .limit: return "limit"
        case .trim: return "trim"
        }
    }
}

public enum Step: Equatable, Sendable {
    case read(ReadAction, as: String)
    case shape(ShapeAction, from: String, as: String)
    case ask(text: String, with: [String], as: String)
    case show(String)
}

public struct RecipeProblem: Equatable, Sendable {
    public var step: Int?
    public var message: String

    public init(step: Int?, message: String) {
        self.step = step
        self.message = message
    }
}

public struct RecipeError: Error, Equatable, Sendable {
    public var problems: [RecipeProblem]

    public init(problems: [RecipeProblem]) {
        self.problems = problems
    }
}
