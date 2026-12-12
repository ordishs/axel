import EventKit
import Foundation

public protocol ReminderSource: Sendable {
    func authorize() async throws
    func open() async throws -> [Reminder]
}

public enum ReminderFilter {
    public static func due(_ all: [Reminder], before: Date?) -> [Reminder] {
        let kept = all.filter { reminder in
            guard let before else { return true }

            guard let due = reminder.due else { return false }

            return due < before
        }

        return kept.sorted { left, right in
            switch (left.due, right.due) {
            case let (first?, second?): return first < second
            case (_?, nil): return true
            default: return false
            }
        }
    }
}

public final class EventKitReminders: ReminderSource, @unchecked Sendable {
    private let store = EKEventStore()

    public init() {}

    public func authorize() async throws {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            return
        case .denied, .restricted, .writeOnly:
            throw DataError.permissionMissing(.reminders)
        default:
            let granted = (try? await store.requestFullAccessToReminders()) ?? false

            guard granted else {
                throw DataError.permissionMissing(.reminders)
            }
        }
    }

    public func open() async throws -> [Reminder] {
        try await authorize()

        let calendar = Calendar.current
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)

        return await withCheckedContinuation { (continuation: CheckedContinuation<[Reminder], Never>) in
            store.fetchReminders(matching: predicate) { reminders in
                let records = (reminders ?? []).map { reminder in
                    let components = reminder.dueDateComponents

                    return Reminder(
                        title: TextSafety.stripHidden(reminder.title ?? ""),
                        list: reminder.calendar?.title ?? "",
                        due: components.flatMap { calendar.date(from: $0) },
                        dueHasTime: components?.hour != nil,
                        priority: reminder.priority,
                        notes: reminder.notes.map(TextSafety.stripHidden)
                    )
                }

                continuation.resume(returning: records)
            }
        }
    }
}
