import AxelCore
import AxelData
import XCTest

func isoDate(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text)!
}

let madrid = TimeZone(identifier: "Europe/Madrid")!

final class TextBlocksTests: XCTestCase {
    func testMailBlockExactText() {
        let mail = [
            MailItem(id: 101, date: isoDate("2026-12-11T17:19:14Z"), read: true, from: "Nora H <t@example.org>", subject: "Trust", preview: "Good afternoon,\nplease reply | soon"),
            MailItem(id: 102, date: isoDate("2026-12-12T08:00:00Z"), read: false, from: "news@shop.example", subject: "Sale", preview: ""),
        ]
        let block = TextBlocks.block(DataMapper.dataset(mail, previewChars: 400), timeZone: madrid)

        XCTAssertEqual(block, """
        MAIL (2 items)
        101 | 2026-12-11T18:19:14+01:00 | read | Nora H <t@example.org> | Trust | Good afternoon, please reply soon
        102 | 2026-12-12T09:00:00+01:00 | UNREAD | news@shop.example | Sale |
        """)
    }

    func testEmptyDatasetHasHeadingWithZero() {
        XCTAssertEqual(TextBlocks.block(DataMapper.dataset([CalendarEvent]()), timeZone: madrid), "CALENDAR (0 items)")
        XCTAssertEqual(TextBlocks.block(DataMapper.dataset([ChatMessage](), kind: .whatsapp), timeZone: madrid), "WHATSAPP (0 items)")
    }

    func testMessageLineUsesMeAndKindPlaceholder() {
        let messages = [
            ChatMessage(date: isoDate("2026-12-12T08:00:00Z"), chat: "Ann", sender: "me", fromMe: true, text: "hello"),
            ChatMessage(date: isoDate("2026-12-12T08:01:00Z"), chat: "Ann", sender: "Ann Lee", fromMe: false, text: "", kind: "audio"),
        ]
        let block = TextBlocks.block(DataMapper.dataset(messages, kind: .messages), timeZone: madrid)

        XCTAssertEqual(block, """
        IMESSAGE (2 items)
        2026-12-12T09:00:00+01:00 | chat: Ann | from: me | hello
        2026-12-12T09:01:00+01:00 | chat: Ann | from: Ann Lee | [audio]
        """)
    }

    func testAllDayEventAndOverdueReminderLines() {
        let events = [
            CalendarEvent(start: isoDate("2026-12-11T23:00:00Z"), end: isoDate("2026-12-12T22:59:59Z"), allDay: true, title: "Company day", location: "Lisbon", calendar: "Work"),
            CalendarEvent(start: isoDate("2026-12-12T14:00:00Z"), end: isoDate("2026-12-12T15:00:00Z"), allDay: false, title: "Dentist", location: nil, calendar: "Home"),
        ]
        let startOfToday = isoDate("2026-12-11T23:00:00Z")
        let reminders = [
            Reminder(title: "Pay tax", list: "Home", due: isoDate("2026-12-10T09:30:00Z"), dueHasTime: true),
            Reminder(title: "Call bank", list: "Work", due: isoDate("2026-12-11T23:00:00Z")),
            Reminder(title: "Some day", list: "Home"),
        ]

        XCTAssertEqual(TextBlocks.block(DataMapper.dataset(events), timeZone: madrid), """
        CALENDAR (2 items)
        2026-12-12 all day | Company day | Lisbon
        2026-12-12T15:00:00+01:00 | Dentist
        """)
        XCTAssertEqual(TextBlocks.block(DataMapper.dataset(reminders, startOfToday: startOfToday), timeZone: madrid), """
        REMINDERS (3 items)
        OVERDUE 2026-12-10T10:30:00+01:00 | Home | Pay tax
        2026-12-12 | Work | Call bank
        no date | Home | Some day
        """)
    }

    func testNotesBlock() {
        let notes = [NoteHit(id: "N1", title: "Plan", folder: "Work", modified: isoDate("2026-12-01T10:00:00Z"), excerpt: "ship it")]

        XCTAssertEqual(TextBlocks.block(DataMapper.dataset(notes), timeZone: madrid), "NOTES (1 items)\n2026-12-01T11:00:00+01:00 | Work | Plan | ship it")
    }

    func testOneLineReplacesPipeNewlineAndHiddenCharacters() {
        XCTAssertEqual(TextBlocks.oneLine("a|b\nc\u{200B}d"), "a b cd")
        XCTAssertEqual(TextBlocks.oneLine("  x \t\r\n  y ||| z  "), "x y z")
    }

    func testCutDoesNotSplitEmojiOrCombiningMarks() {
        XCTAssertEqual(TextBlocks.cut("ab👨‍👩‍👧cd", to: 3), "ab👨‍👩‍👧")
        XCTAssertEqual(TextBlocks.cut("e\u{301}x", to: 1), "e\u{301}")
        XCTAssertEqual(TextBlocks.cut("abc", to: 0), "")
        XCTAssertEqual(TextBlocks.cut("abc", to: 10), "abc")
    }

    func testCutOfFiftyThousandCharacterMessageIsFastAndExact() {
        let long = String(repeating: "words ", count: 10000)
        let dataset = DataMapper.dataset([ChatMessage(date: isoDate("2026-12-12T08:00:00Z"), chat: "C", sender: "S", fromMe: false, text: long)], kind: .whatsapp)
        let started = Date()
        let block = TextBlocks.block(dataset, timeZone: madrid)
        let text = block.components(separatedBy: " | ").last ?? ""

        XCTAssertEqual(text.count, 200)
        XCTAssertTrue(text.hasPrefix("words words"))
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testRightToLeftTextKeepsLogicalOrder() {
        let arabic = "مرحبا بالعالم"
        let dataset = DataMapper.dataset([ChatMessage(date: isoDate("2026-12-12T08:00:00Z"), chat: "C", sender: "S", fromMe: false, text: "\u{202E}" + arabic + " abc")], kind: .messages)

        XCTAssertTrue(TextBlocks.block(dataset, timeZone: madrid).hasSuffix("| from: S | " + arabic + " abc"))
    }
}

final class ShapeTests: XCTestCase {
    private var mail: Dataset {
        DataMapper.dataset([
            MailItem(id: 1, date: Date(timeIntervalSince1970: 0), read: true, from: "Ann <ann@x.org>", subject: "Daily digest Friday", preview: "one two three"),
            MailItem(id: 2, date: Date(timeIntervalSince1970: 0), read: false, from: "Bob <bob@x.org>", subject: "daily news", preview: "four five six"),
            MailItem(id: 3, date: Date(timeIntervalSince1970: 0), read: false, from: "ANN <ann@y.org>", subject: "Invoice", preview: "seven"),
        ], previewChars: 400)
    }

    private func ids(_ dataset: Dataset) -> [FieldValue?] {
        dataset.items.map { $0.fields["id"] }
    }

    func testFilterAllConditionsMustMatchIgnoringCase() throws {
        let out = try Shape.apply(.filter([Condition(field: "from", test: .contains("ann")), Condition(field: "read", test: .isFalse)]), to: mail)

        XCTAssertEqual(ids(out), [.number(3)])
        XCTAssertEqual(ids(try Shape.apply(.filter([Condition(field: "subject", test: .equals("INVOICE"))]), to: mail)), [.number(3)])
        XCTAssertEqual(ids(try Shape.apply(.filter([Condition(field: "from", test: .notContains("ann"))]), to: mail)), [.number(2)])
        XCTAssertEqual(ids(try Shape.apply(.filter([Condition(field: "subject", test: .startsWith("daily"))]), to: mail)), [.number(1), .number(2)])
    }

    func testNotStartsWithDropsDailyDigestMail() throws {
        let out = try Shape.apply(.filter([Condition(field: "subject", test: .notStartsWith("Daily digest"))]), to: mail)

        XCTAssertEqual(ids(out), [.number(2), .number(3)])
    }

    func testIsTrueOnFlagField() throws {
        XCTAssertEqual(ids(try Shape.apply(.filter([Condition(field: "read", test: .isFalse)]), to: mail)), [.number(2), .number(3)])
        XCTAssertEqual(ids(try Shape.apply(.filter([Condition(field: "read", test: .isTrue)]), to: mail)), [.number(1)])
    }

    func testTextTestOnNonTextOrMissingValue() throws {
        let events = DataMapper.dataset([CalendarEvent(start: Date(), end: Date(), allDay: false, title: "T", location: nil, calendar: "C")])

        XCTAssertEqual(try Shape.apply(.filter([Condition(field: "location", test: .contains("x"))]), to: events).items.count, 0)
        XCTAssertEqual(try Shape.apply(.filter([Condition(field: "location", test: .notContains("x"))]), to: events).items.count, 1)
        XCTAssertEqual(try Shape.apply(.filter([Condition(field: "id", test: .equals("1"))]), to: mail).items.count, 0)
    }

    func testUnknownFieldThrowsWithKindAndName() {
        XCTAssertThrowsError(try Shape.apply(.filter([Condition(field: "sender", test: .contains("a"))]), to: mail)) {
            XCTAssertEqual($0 as? ShapeError, ShapeError(message: "The mail data has no field \"sender\"."))
        }
        XCTAssertThrowsError(try Shape.apply(.trim(field: "body", chars: 5), to: mail)) {
            XCTAssertEqual($0 as? ShapeError, ShapeError(message: "The mail data has no field \"body\"."))
        }
    }

    func testLimitKeepsFirstCount() throws {
        XCTAssertEqual(ids(try Shape.apply(.limit(2), to: mail)), [.number(1), .number(2)])
        XCTAssertEqual(try Shape.apply(.limit(50), to: mail).items.count, 3)
    }

    func testTrimCutsOneField() throws {
        let out = try Shape.apply(.trim(field: "preview", chars: 3), to: mail)

        XCTAssertEqual(out.items.map { $0.fields["preview"] }, [.text("one"), .text("fou"), .text("sev")])
        XCTAssertEqual(out.items[0].fields["subject"], .text("Daily digest Friday"))
        XCTAssertThrowsError(try Shape.apply(.trim(field: "id", chars: 3), to: mail)) {
            XCTAssertEqual($0 as? ShapeError, ShapeError(message: "The field \"id\" of the mail data is not text."))
        }
    }
}

final class DataMapperTests: XCTestCase {
    func testMailPreviewIsCutToPreviewChars() {
        let item = MailItem(id: 7, date: Date(timeIntervalSince1970: 5), read: false, flagged: true, from: "F", subject: "S", preview: String(repeating: "x", count: 900), mailbox: "INBOX", account: "Work")
        let dataset = DataMapper.dataset([item], previewChars: 400)

        XCTAssertEqual(dataset.kind, .mail)
        XCTAssertEqual(dataset.items[0].fields, [
            "id": .number(7), "date": .date(Date(timeIntervalSince1970: 5)), "read": .flag(false), "flagged": .flag(true),
            "from": .text("F"), "subject": .text("S"), "preview": .text(String(repeating: "x", count: 400)), "mailbox": .text("INBOX"), "account": .text("Work"),
        ])
        XCTAssertEqual(DataMapper.dataset([item], previewChars: 0).items[0].fields["preview"], .text(""))
    }

    func testReminderOverdueFlagUsesStartOfToday() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let dataset = DataMapper.dataset([
            Reminder(title: "old", list: "L", due: start.addingTimeInterval(-1)),
            Reminder(title: "today", list: "L", due: start),
            Reminder(title: "none", list: "L"),
        ], startOfToday: start)

        XCTAssertEqual(dataset.items.map { $0.fields["overdue"] }, [.flag(true), .flag(false), .flag(false)])
        XCTAssertEqual(dataset.items[2].fields["due"], FieldValue.none)
    }

    func testChatMessageFromMeMapsToFromMeAndFromFieldMe() {
        let dataset = DataMapper.dataset([ChatMessage(date: Date(timeIntervalSince1970: 1), chat: "Ann", sender: "me", fromMe: true, text: "hi")], kind: .whatsapp)

        XCTAssertEqual(dataset.kind, .whatsapp)
        XCTAssertEqual(dataset.items[0].fields, ["date": .date(Date(timeIntervalSince1970: 1)), "chat": .text("Ann"), "from": .text("me"), "from_me": .flag(true), "text": .text("hi"), "kind": FieldValue.none])
    }

    func testEveryKindHasItsFieldNames() {
        XCTAssertEqual(DatasetKind.mail.fieldNames, ["id", "date", "read", "flagged", "from", "subject", "preview", "mailbox", "account"])
        XCTAssertEqual(DatasetKind.messages.fieldNames, ["date", "chat", "from", "from_me", "text", "kind"])
        XCTAssertEqual(DatasetKind.whatsapp.fieldNames, DatasetKind.messages.fieldNames)
        XCTAssertEqual(DatasetKind.calendar.fieldNames, ["start", "end", "all_day", "title", "location", "calendar"])
        XCTAssertEqual(DatasetKind.reminders.fieldNames, ["due", "overdue", "list", "title", "priority", "notes"])
        XCTAssertEqual(DatasetKind.notes.fieldNames, ["id", "title", "folder", "modified", "excerpt"])
    }
}
