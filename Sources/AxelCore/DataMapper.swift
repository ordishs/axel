import AxelData
import Foundation

public enum DataMapper {
    static func optional(_ text: String?) -> FieldValue {
        text.map { .text($0) } ?? .none
    }

    public static func dataset(_ mail: [MailItem], previewChars: Int) -> Dataset {
        Dataset(kind: .mail, items: mail.map { item in
            Item(fields: [
                "id": .number(item.id),
                "date": .date(item.date),
                "read": .flag(item.read),
                "flagged": .flag(item.flagged),
                "from": .text(item.from),
                "subject": .text(item.subject),
                "preview": .text(TextBlocks.cut(item.preview, to: previewChars)),
                "mailbox": .text(item.mailbox),
                "account": .text(item.account),
            ])
        })
    }

    public static func dataset(_ messages: [ChatMessage], kind: DatasetKind) -> Dataset {
        Dataset(kind: kind, items: messages.map { message in
            Item(fields: [
                "date": .date(message.date),
                "chat": .text(message.chat),
                "from": .text(message.fromMe ? "me" : message.sender),
                "from_me": .flag(message.fromMe),
                "text": .text(message.text),
                "kind": optional(message.kind),
            ])
        })
    }

    public static func dataset(_ events: [CalendarEvent]) -> Dataset {
        Dataset(kind: .calendar, items: events.map { event in
            Item(fields: [
                "start": .date(event.start),
                "end": .date(event.end),
                "all_day": .flag(event.allDay),
                "title": .text(event.title),
                "location": optional(event.location),
                "calendar": .text(event.calendar),
            ])
        })
    }

    public static func dataset(_ reminders: [Reminder], startOfToday: Date) -> Dataset {
        Dataset(kind: .reminders, items: reminders.map { reminder in
            Item(fields: [
                "due": reminder.due.map { .date($0) } ?? .none,
                "overdue": .flag(reminder.due.map { $0 < startOfToday } ?? false),
                "list": .text(reminder.list),
                "title": .text(reminder.title),
                "priority": .number(reminder.priority),
                "notes": optional(reminder.notes),
            ])
        })
    }

    public static func dataset(_ notes: [NoteHit]) -> Dataset {
        Dataset(kind: .notes, items: notes.map { note in
            Item(fields: [
                "id": .text(note.id),
                "title": .text(note.title),
                "folder": .text(note.folder),
                "modified": .date(note.modified),
                "excerpt": .text(note.excerpt),
            ])
        })
    }
}
