import AxelCore
import AxelData
import AxelMCP
import AxelTestSupport
import XCTest

let mcpNow = ISO8601DateFormatter().date(from: "2026-12-12T09:00:00Z")!
let mcpZone = TimeZone(identifier: "Europe/Madrid")!

func mcpCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)

    calendar.timeZone = mcpZone

    return calendar
}

func mcpData() -> FakeData {
    let data = FakeData()

    data.mailItems = [
        MailItem(id: 7, date: mcpNow.addingTimeInterval(-3600), read: false, flagged: true, from: "Ann <a@example.org>", subject: "Invoice 42", preview: String(repeating: "p", count: 500), mailbox: "INBOX", account: "Work"),
        MailItem(id: 8, date: mcpNow.addingTimeInterval(-7200), read: true, from: "Bob <b@example.org>", subject: "Trip", preview: "short"),
    ]
    data.mailMessages = [
        7: MailMessage(item: data.mailItems[0], to: ["me@example.org"], cc: ["cy@example.org"], body: "The full text of the invoice mail.", attachments: ["invoice.pdf"]),
        8: MailMessage(item: data.mailItems[1], body: "", bodyAvailable: false),
    ]
    data.eventItems = [CalendarEvent(start: mcpNow, end: mcpNow.addingTimeInterval(1800), title: "Dentist", location: "High Street", calendar: "Home")]
    data.reminderItems = [Reminder(title: "Pay tax", list: "Home", due: mcpNow.addingTimeInterval(-2 * 86400), dueHasTime: true, priority: 1, notes: "form 100")]
    data.messageItems = [ChatMessage(date: mcpNow.addingTimeInterval(-60), chat: "Ann", sender: "Ann", fromMe: false, text: "Where is the car key?"), ChatMessage(date: mcpNow.addingTimeInterval(-90), chat: "Ann", sender: "me", fromMe: true, text: "Lunch?")]
    data.whatsappItems = [ChatMessage(date: mcpNow.addingTimeInterval(-30), chat: "Climbing Group", sender: "Bea", fromMe: false, text: "", kind: "image")]
    data.noteItems = [NoteHit(id: "N1", title: "Plan", folder: "Work", modified: mcpNow.addingTimeInterval(-500), excerpt: "ship in March")]
    data.fullNotes = ["N1": Note(id: "N1", title: "Plan", folder: "Work", modified: mcpNow.addingTimeInterval(-500), text: "Plan\nship the feature in March")]

    return data
}

final class McpToolboxTests: XCTestCase {
    private func box(_ data: FakeData = mcpData(), enabled: Set<Source> = Set(Source.allCases)) -> McpToolbox {
        McpToolbox(data: data, enabled: { enabled }, clock: TestClock(now: mcpNow), calendar: mcpCalendar())
    }

    private func call(_ box: McpToolbox, _ name: String, _ arguments: [String: JSONValue] = [:]) async throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(try await box.call(name, arguments).text.utf8))
    }

    private func failure(_ box: McpToolbox, _ name: String, _ arguments: [String: JSONValue] = [:]) async -> String {
        do {
            _ = try await box.call(name, arguments)

            return "no error"
        } catch {
            return (error as? McpError)?.message ?? "\(error)"
        }
    }

    func testTheToolListHasElevenReadToolsInAFixedOrder() {
        XCTAssertEqual(McpToolbox.tools.map(\.name), ["mail_list", "mail_search", "mail_read", "calendar_events", "reminders_list", "messages_recent", "messages_search", "whatsapp_recent", "whatsapp_search", "notes_search", "notes_read"])
    }

    func testEveryToolHasADescriptionAndAClosedObjectSchema() {
        for tool in McpToolbox.tools {
            XCTAssertFalse(tool.title.isEmpty, tool.name)
            XCTAssertGreaterThan(tool.description.count, 40, tool.name)
            XCTAssertEqual(tool.schema["type"]?.string, "object", tool.name)
            XCTAssertEqual(tool.schema["additionalProperties"]?.bool, false, tool.name)
        }
    }

    func testAvailableToolsFollowTheSourcesThatAreOnInSettings() {
        XCTAssertEqual(box(enabled: [.mail, .notes]).available().map(\.name), ["mail_list", "mail_search", "mail_read", "notes_search", "notes_read"])
        XCTAssertEqual(box(enabled: []).available().map(\.name), [])
    }

    func testMailListReturnsItemsWithLocalDatesAndACutPreview() async throws {
        let data = mcpData()
        let result = try await call(box(data), "mail_list", ["since_days": 3, "limit": 5, "unread_only": true, "preview_chars": 10])

        XCTAssertEqual(data.mailQueries, [MailQuery(sinceDays: 3, limit: 5, unreadOnly: true)])
        XCTAssertEqual(result["returned"]?.int, 2)

        let first = try XCTUnwrap(result["items"]?.array?.first)

        XCTAssertEqual(first["id"]?.int, 7)
        XCTAssertEqual(first["date"]?.string, "2026-12-12T09:00:00+01:00")
        XCTAssertEqual(first["read"]?.bool, false)
        XCTAssertEqual(first["flagged"]?.bool, true)
        XCTAssertEqual(first["from"]?.string, "Ann <a@example.org>")
        XCTAssertEqual(first["subject"]?.string, "Invoice 42")
        XCTAssertEqual(first["preview"]?.string, "pppppppppp…")
        XCTAssertEqual(first["account"]?.string, "Work")
    }

    func testMailListUsesItsDefaults() async throws {
        let data = mcpData()

        _ = try await call(box(data), "mail_list")

        XCTAssertEqual(data.mailQueries, [MailQuery(sinceDays: 7, limit: 30, unreadOnly: false)])
    }

    func testMailSearchNeedsAQueryAndPassesIt() async throws {
        let data = mcpData()

        _ = try await call(box(data), "mail_search", ["query": "invoice"])

        XCTAssertEqual(data.mailQueries, [MailQuery(sinceDays: 90, limit: 30, unreadOnly: false, search: "invoice")])

        let missing = await failure(box(), "mail_search")
        let blank = await failure(box(), "mail_search", ["query": "  "])

        XCTAssertEqual(missing, "\"query\" is required.")
        XCTAssertEqual(blank, "\"query\" is required.")
    }

    func testMailReadReturnsTheFullMail() async throws {
        let result = try await call(box(), "mail_read", ["id": 7])

        XCTAssertEqual(result["id"]?.int, 7)
        XCTAssertEqual(result["subject"]?.string, "Invoice 42")
        XCTAssertEqual(result["to"], ["me@example.org"])
        XCTAssertEqual(result["cc"], ["cy@example.org"])
        XCTAssertEqual(result["body"]?.string, "The full text of the invoice mail.")
        XCTAssertEqual(result["body_available"]?.bool, true)
        XCTAssertEqual(result["truncated"]?.bool, false)
        XCTAssertEqual(result["attachments"], ["invoice.pdf"])
        XCTAssertNil(result["note"])
    }

    func testMailReadCutsTheTextAndSaysSo() async throws {
        let result = try await call(box(), "mail_read", ["id": 7, "max_chars": 200])

        XCTAssertEqual(result["truncated"]?.bool, false)

        let data = mcpData()

        data.mailMessages[7]?.body = String(repeating: "b", count: 300)

        let cut = try await call(box(data), "mail_read", ["id": 7, "max_chars": 200])

        XCTAssertEqual(cut["truncated"]?.bool, true)
        XCTAssertEqual(cut["body"]?.string?.count, 200)
    }

    func testMailReadOfAMailWithoutLocalTextExplainsWhy() async throws {
        let result = try await call(box(), "mail_read", ["id": 8])

        XCTAssertEqual(result["body_available"]?.bool, false)
        XCTAssertEqual(result["preview"]?.string, "short")
        XCTAssertEqual(result["note"]?.string, "The text of this mail is not stored on this Mac. Open the mail in Mail to download it.")
    }

    func testMailReadOfAnUnknownIdIsAnError() async {
        let unknown = await failure(box(), "mail_read", ["id": 99])
        let missing = await failure(box(), "mail_read")

        XCTAssertEqual(unknown, "No mail with id 99.")
        XCTAssertEqual(missing, "\"id\" is required.")
    }

    func testCalendarEventsDefaultToTheLocalDayOfToday() async throws {
        let data = mcpData()
        let result = try await call(box(data), "calendar_events")

        XCTAssertEqual(data.intervals, [DateInterval(start: ISO8601DateFormatter().date(from: "2026-12-11T23:00:00Z")!, duration: 86400)])

        let first = try XCTUnwrap(result["items"]?.array?.first)

        XCTAssertEqual(first["title"]?.string, "Dentist")
        XCTAssertEqual(first["start"]?.string, "2026-12-12T10:00:00+01:00")
        XCTAssertEqual(first["end"]?.string, "2026-12-12T10:30:00+01:00")
        XCTAssertEqual(first["all_day"]?.bool, false)
        XCTAssertEqual(first["location"]?.string, "High Street")
    }

    func testCalendarEventsTakeAStartDayAndANumberOfDays() async throws {
        let data = mcpData()

        _ = try await call(box(data), "calendar_events", ["start": "2026-12-20", "days": 3])

        XCTAssertEqual(data.intervals, [DateInterval(start: ISO8601DateFormatter().date(from: "2026-12-19T23:00:00Z")!, end: ISO8601DateFormatter().date(from: "2026-12-22T23:00:00Z")!)])

        let bad = await failure(box(), "calendar_events", ["start": "20 December"])
        let wrong = await failure(box(), "calendar_events", ["start": "2026-02-31"])

        XCTAssertEqual(bad, "\"start\" must be a date in the form YYYY-MM-DD.")
        XCTAssertEqual(wrong, "\"start\" must be a date in the form YYYY-MM-DD.")
    }

    func testRemindersListMarksOverdueAndTakesADueWindow() async throws {
        let data = mcpData()
        let result = try await call(box(data), "reminders_list")
        let first = try XCTUnwrap(result["items"]?.array?.first)

        XCTAssertEqual(data.dueBoundaries, [ISO8601DateFormatter().date(from: "2026-12-12T23:00:00Z")!])
        XCTAssertEqual(first["title"]?.string, "Pay tax")
        XCTAssertEqual(first["overdue"]?.bool, true)
        XCTAssertEqual(first["notes"]?.string, "form 100")

        _ = try await call(box(data), "reminders_list", ["due": "all_open"])

        XCTAssertEqual(data.dueBoundaries.count, 2)
        XCTAssertNil(data.dueBoundaries[1])

        let bad = await failure(box(), "reminders_list", ["due": "soon"])

        XCTAssertEqual(bad, "\"due\" must be one of: today_or_overdue, next_7_days, all_open.")
    }

    func testMessagesToolsReturnChatsAndSearchPassesTheWindow() async throws {
        let data = mcpData()
        let recent = try await call(box(data), "messages_recent", ["since_hours": 48, "limit": 1])

        XCTAssertEqual(recent["returned"]?.int, 1)
        XCTAssertEqual(recent["items"]?.array?.first?["text"]?.string, "Where is the car key?")
        XCTAssertEqual(recent["items"]?.array?.first?["from"]?.string, "Ann")
        XCTAssertEqual(recent["items"]?.array?.first?["from_me"]?.bool, false)

        let found = try await call(box(data), "messages_search", ["query": "lunch", "since_days": 400, "limit": 5])

        XCTAssertEqual(data.searches, ["messages:lunch:400:5"])
        XCTAssertEqual(found["items"]?.array?.first?["from"]?.string, "me")
    }

    func testWhatsAppToolsReturnTheKindOfAMessageWithoutText() async throws {
        let data = mcpData()
        let recent = try await call(box(data), "whatsapp_recent")

        XCTAssertEqual(recent["items"]?.array?.first?["kind"]?.string, "image")
        XCTAssertEqual(recent["items"]?.array?.first?["chat"]?.string, "Climbing Group")

        _ = try await call(box(data), "whatsapp_search", ["query": "climbing"])

        XCTAssertEqual(data.searches, ["whatsapp:climbing:90:30"])
    }

    func testNotesSearchAndReadReturnTheNote() async throws {
        let found = try await call(box(), "notes_search", ["query": "plan"])

        XCTAssertEqual(found["items"]?.array?.first?["id"]?.string, "N1")
        XCTAssertEqual(found["items"]?.array?.first?["excerpt"]?.string, "ship in March")

        let note = try await call(box(), "notes_read", ["id": "N1"])

        XCTAssertEqual(note["title"]?.string, "Plan")
        XCTAssertEqual(note["folder"]?.string, "Work")
        XCTAssertEqual(note["text"]?.string, "Plan\nship the feature in March")
        XCTAssertEqual(note["truncated"]?.bool, false)

        let unknown = await failure(box(), "notes_read", ["id": "nope"])

        XCTAssertEqual(unknown, "No note with id nope.")
    }

    func testArgumentsOutOfRangeOfTheWrongTypeOrUnknownAreErrors() async {
        let high = await failure(box(), "mail_list", ["limit": 500])
        let type = await failure(box(), "mail_list", ["limit": "ten"])
        let fraction = await failure(box(), "mail_list", ["limit": 2.5])
        let flag = await failure(box(), "mail_list", ["unread_only": "yes"])
        let unknown = await failure(box(), "mail_list", ["folder": "INBOX"])
        let long = await failure(box(), "mail_search", ["query": .string(String(repeating: "q", count: 201))])

        XCTAssertEqual(high, "\"limit\" must be from 1 to 200.")
        XCTAssertEqual(type, "\"limit\" must be a whole number.")
        XCTAssertEqual(fraction, "\"limit\" must be a whole number.")
        XCTAssertEqual(flag, "\"unread_only\" must be true or false.")
        XCTAssertEqual(unknown, "Unknown argument \"folder\".")
        XCTAssertEqual(long, "\"query\" is longer than 200 characters.")
    }

    func testAToolOfASourceThatIsOffCannotBeCalled() async {
        let off = await failure(box(enabled: [.calendar]), "mail_list")
        let unknown = await failure(box(), "mail_send")

        XCTAssertEqual(off, "Mail is turned off in the Axel settings.")
        XCTAssertEqual(unknown, "Unknown tool: mail_send")
    }

    func testAMissingPermissionIsNamedInTheError() async {
        let data = mcpData()

        data.errors[.messages] = .permissionMissing(.fullDiskAccess)
        data.errors[.notes] = .unavailable(.notes, reason: "The Notes database is locked.")

        let permission = await failure(box(data), "messages_recent")
        let locked = await failure(box(data), "notes_search")

        XCTAssertEqual(permission, "Could not read Messages: Axel does not have the Full Disk Access permission.")
        XCTAssertEqual(locked, "Could not read Notes: The Notes database is locked.")
    }

    func testTheCallReportsHowManyItemsItReturned() async throws {
        let list = try await box().call("mail_list", [:])
        let one = try await box().call("mail_read", ["id": 7])

        XCTAssertEqual(list.summary, "2 items")
        XCTAssertEqual(one.summary, "1 mail")
    }
}
