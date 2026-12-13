import AxelData
import EventKit
import XCTest

struct FixedContacts: ContactsProviding {
    var people: [(name: String, handles: [String])]
    var granted = true

    func requestAccess() async throws -> Bool { granted }

    func all() throws -> [(name: String, handles: [String])] { people }
}

final class RemindersFilterTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_797_000_000)

    private var sample: [Reminder] {
        [
            Reminder(title: "later", list: "Home", due: base.addingTimeInterval(5 * 86400)),
            Reminder(title: "undated", list: "Home"),
            Reminder(title: "overdue", list: "Work", due: base.addingTimeInterval(-3 * 86400)),
            Reminder(title: "today", list: "Home", due: base.addingTimeInterval(-3600)),
        ]
    }

    func testDueBeforeKeepsOverdueAndSortsSoonestFirst() {
        XCTAssertEqual(ReminderFilter.due(sample, before: base).map(\.title), ["overdue", "today"])
    }

    func testNilBoundaryKeepsUndatedLast() {
        XCTAssertEqual(ReminderFilter.due(sample, before: nil).map(\.title), ["overdue", "today", "later", "undated"])
    }
}

final class DeniedContacts: ContactsProviding, @unchecked Sendable {
    struct Denied: Error {}

    private let lock = NSLock()
    private var count = 0

    var calls: Int { lock.withLock { count } }

    func requestAccess() async throws -> Bool { false }

    func all() throws -> [(name: String, handles: [String])] {
        lock.withLock { count += 1 }

        throw Denied()
    }
}

final class ContactDirectoryTests: XCTestCase {
    func testAFailedContactReadIsNotRepeatedForEachLookup() {
        let provider = DeniedContacts()
        let directory = ContactDirectory(provider: provider)

        for index in 0..<500 {
            XCTAssertThrowsError(try directory.displayName(forHandle: "+4477009\(String(format: "%05d", index))"))
        }

        XCTAssertEqual(provider.calls, 1)
    }

    func testHandleKeyMatchesPhoneFormats() {
        let keys = ["+44 7700 900123", "07700900123", "(0)7700-900123", "+447700900123"].map(ContactDirectory.handleKey)

        XCTAssertEqual(Set(keys).count, 1)
        XCTAssertNotNil(keys[0])
    }

    func testHandleKeyLowercasesEmail() {
        XCTAssertEqual(ContactDirectory.handleKey("Ann@Example.ORG"), ContactDirectory.handleKey("ann@example.org"))
    }

    func testHandleKeyRejectsNamesAndShortNumbers() {
        XCTAssertNil(ContactDirectory.handleKey("RoamingInfo"))
        XCTAssertNil(ContactDirectory.handleKey("12345"))
        XCTAssertNil(ContactDirectory.handleKey(""))
    }

    func testDisplayNameForKnownAndUnknownHandle() throws {
        let directory = ContactDirectory(provider: FixedContacts(people: [(name: "Ann Lee", handles: ["+44 7700 900123", "ann@x.org"])]))

        XCTAssertEqual(try directory.displayName(forHandle: "07700900123"), "Ann Lee")
        XCTAssertEqual(try directory.displayName(forHandle: "ANN@x.org"), "Ann Lee")
        XCTAssertNil(try directory.displayName(forHandle: "+15550001111"))
    }
}

final class CalendarMappingTests: XCTestCase {
    func testAllDayEventMapping() {
        let event = EKEvent(eventStore: EKEventStore())
        let start = Date(timeIntervalSince1970: 1_797_000_000)

        event.title = "Company day"
        event.location = "Lisbon"
        event.isAllDay = true
        event.startDate = start
        event.endDate = start.addingTimeInterval(86400)

        let mapped = CalendarMapping.event(event)

        XCTAssertTrue(mapped.allDay)
        XCTAssertEqual(mapped.title, "Company day")
        XCTAssertEqual(mapped.location, "Lisbon")
        XCTAssertEqual(mapped.calendar, "")
        XCTAssertEqual(mapped.start, event.startDate)
        XCTAssertEqual(mapped.end, event.endDate)
        XCTAssertEqual(mapped.start, Calendar.current.startOfDay(for: start))
    }

    func testEmptyLocationBecomesNilAndHiddenCharactersAreRemoved() {
        let event = EKEvent(eventStore: EKEventStore())

        event.title = "Stand\u{200B}up"
        event.location = ""
        event.startDate = Date(timeIntervalSince1970: 0)
        event.endDate = Date(timeIntervalSince1970: 900)

        let mapped = CalendarMapping.event(event)

        XCTAssertEqual(mapped.title, "Standup")
        XCTAssertNil(mapped.location)
        XCTAssertFalse(mapped.allDay)
    }
}
