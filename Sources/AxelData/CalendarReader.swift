import EventKit
import Foundation

public protocol EventSource: Sendable {
    func authorize() async throws
    func events(in interval: DateInterval) async throws -> [CalendarEvent]
}

public enum CalendarMapping {
    public static func event(_ event: EKEvent) -> CalendarEvent {
        let location = event.location.flatMap { $0.isEmpty ? nil : TextSafety.stripHidden($0) }

        return CalendarEvent(
            start: event.startDate,
            end: event.endDate,
            allDay: event.isAllDay,
            title: TextSafety.stripHidden(event.title ?? ""),
            location: location,
            calendar: event.calendar?.title ?? ""
        )
    }
}

public final class EventKitEvents: EventSource, @unchecked Sendable {
    private let store = EKEventStore()

    public init() {}

    public func authorize() async throws {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            return
        case .denied, .restricted, .writeOnly:
            throw DataError.permissionMissing(.calendars)
        default:
            let granted = (try? await store.requestFullAccessToEvents()) ?? false

            guard granted else {
                throw DataError.permissionMissing(.calendars)
            }
        }
    }

    public func events(in interval: DateInterval) async throws -> [CalendarEvent] {
        try await authorize()

        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)

        return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.map(CalendarMapping.event)
    }
}
