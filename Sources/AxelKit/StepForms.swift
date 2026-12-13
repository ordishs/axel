import AxelCore
import SwiftUI

struct IntRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack {
            Text(title)

            Spacer()

            TextField(title, value: $value, format: .number.grouping(.never))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 70)

            Stepper(title, value: $value, in: range).labelsHidden()
        }
    }
}

struct NameRow: View {
    @Binding var name: String

    var body: some View {
        HStack {
            Text("Name of the output")

            Spacer()

            TextField("name", text: $name)
                .labelsHidden()
                .frame(width: 160)
                .font(.body.monospaced())
        }
    }
}

enum ReadTitles {
    static let titles: [String: String] = [
        "mail.list": "Mail: recent mail",
        "mail.search": "Mail: search",
        "mail.read": "Mail: full text",
        "calendar.events": "Calendar: events",
        "reminders.list": "Reminders: open reminders",
        "messages.recent": "Messages: recent messages",
        "messages.search": "Messages: search",
        "whatsapp.recent": "WhatsApp: recent messages",
        "whatsapp.search": "WhatsApp: search",
        "notes.search": "Notes: search",
        "notes.read": "Notes: full text",
    ]

    static func title(_ name: String) -> String {
        titles[name] ?? name
    }

    static func range(_ range: CalendarRange) -> String {
        switch range {
        case .today: return "Today"
        case .tomorrow: return "Tomorrow"
        case .next_7_days: return "Next 7 days"
        }
    }

    static func due(_ due: ReminderDue) -> String {
        switch due {
        case .today_or_overdue: return "Today or overdue"
        case .next_7_days: return "Next 7 days"
        case .all_open: return "All open"
        }
    }
}

struct ReadStepForm: View {
    @Binding var action: ReadAction
    @Binding var name: String
    let sources: (DatasetKind) -> [String]

    private func fresh(_ name: String) -> ReadAction {
        let kind: DatasetKind = name == "notes.read" ? .notes : .mail

        return RecipeFormModel.newRead(name, from: sources(kind).last ?? "")
    }

    @ViewBuilder
    private func fromPicker(_ from: String, _ kind: DatasetKind, _ make: @escaping (String) -> ReadAction) -> some View {
        let names = sources(kind)

        if names.isEmpty {
            Text("Add a \(kind == .mail ? "Mail" : "Notes") step before this step.")
                .font(.callout)
                .foregroundStyle(.orange)
        } else {
            Picker("Full text of", selection: part(from, make)) {
                if !names.contains(from) {
                    Text("Select").tag(from)
                }

                ForEach(names, id: \.self) { Text($0).tag($0) }
            }
        }
    }

    private func part<T>(_ value: T, _ make: @escaping (T) -> ReadAction) -> Binding<T> {
        Binding(get: { value }, set: { action = make($0).withLastRun(action.usesLastRun) })
    }

    var body: some View {
        Picker("Read", selection: Binding(get: { action.name }, set: { action = fresh($0) })) {
            ForEach(ReadAction.names, id: \.self) { Text(ReadTitles.title($0)).tag($0) }
        }

        switch action.base {
        case .sinceLastRun:
            EmptyView()
        case .mailList(let days, let limit, let unread, let preview):
            IntRow(title: "Days back", value: part(days) { .mailList(sinceDays: $0, limit: limit, unreadOnly: unread, previewChars: preview) }, range: RecipeLimits.sinceDays)
            IntRow(title: "Most mail", value: part(limit) { .mailList(sinceDays: days, limit: $0, unreadOnly: unread, previewChars: preview) }, range: RecipeLimits.mailLimit)
            IntRow(title: "Characters of each mail", value: part(preview) { .mailList(sinceDays: days, limit: limit, unreadOnly: unread, previewChars: $0) }, range: RecipeLimits.previewChars)
            Toggle("Unread only", isOn: part(unread) { .mailList(sinceDays: days, limit: limit, unreadOnly: $0, previewChars: preview) })
        case .mailSearch(let query, let days, let limit, let preview):
            TextField("Search for", text: part(query) { .mailSearch(query: $0, sinceDays: days, limit: limit, previewChars: preview) })
            IntRow(title: "Days back", value: part(days) { .mailSearch(query: query, sinceDays: $0, limit: limit, previewChars: preview) }, range: RecipeLimits.sinceDays)
            IntRow(title: "Most mail", value: part(limit) { .mailSearch(query: query, sinceDays: days, limit: $0, previewChars: preview) }, range: RecipeLimits.mailLimit)
            IntRow(title: "Characters of each mail", value: part(preview) { .mailSearch(query: query, sinceDays: days, limit: limit, previewChars: $0) }, range: RecipeLimits.previewChars)
        case .calendarEvents(let range):
            Picker("Days", selection: part(range) { .calendarEvents($0) }) {
                ForEach(CalendarRange.allCases, id: \.self) { Text(ReadTitles.range($0)).tag($0) }
            }
        case .remindersList(let due):
            Picker("Due", selection: part(due) { .remindersList($0) }) {
                ForEach(ReminderDue.allCases, id: \.self) { Text(ReadTitles.due($0)).tag($0) }
            }
        case .messagesRecent(let hours, let limit):
            IntRow(title: "Hours back", value: part(hours) { .messagesRecent(sinceHours: $0, limit: limit) }, range: RecipeLimits.sinceHours)
            IntRow(title: "Most messages", value: part(limit) { .messagesRecent(sinceHours: hours, limit: $0) }, range: RecipeLimits.chatLimit)
        case .whatsappRecent(let hours, let limit):
            IntRow(title: "Hours back", value: part(hours) { .whatsappRecent(sinceHours: $0, limit: limit) }, range: RecipeLimits.sinceHours)
            IntRow(title: "Most messages", value: part(limit) { .whatsappRecent(sinceHours: hours, limit: $0) }, range: RecipeLimits.chatLimit)
        case .notesSearch(let query, let limit):
            TextField("Search for", text: part(query) { .notesSearch(query: $0, limit: limit) })
            IntRow(title: "Most notes", value: part(limit) { .notesSearch(query: query, limit: $0) }, range: RecipeLimits.notesLimit)
        case .mailRead(let from, let limit, let chars):
            fromPicker(from, .mail) { .mailRead(from: $0, limit: limit, chars: chars) }
            IntRow(title: "Most mail", value: part(limit) { .mailRead(from: from, limit: $0, chars: chars) }, range: RecipeLimits.readLimit)
            IntRow(title: "Characters of each mail", value: part(chars) { .mailRead(from: from, limit: limit, chars: $0) }, range: RecipeLimits.readChars)
        case .notesRead(let from, let limit, let chars):
            fromPicker(from, .notes) { .notesRead(from: $0, limit: limit, chars: chars) }
            IntRow(title: "Most notes", value: part(limit) { .notesRead(from: from, limit: $0, chars: chars) }, range: RecipeLimits.readLimit)
            IntRow(title: "Characters of each note", value: part(chars) { .notesRead(from: from, limit: limit, chars: $0) }, range: RecipeLimits.readChars)
        case .messagesSearch(let query, let days, let limit):
            TextField("Search for", text: part(query) { .messagesSearch(query: $0, sinceDays: days, limit: limit) })
            IntRow(title: "Days back", value: part(days) { .messagesSearch(query: query, sinceDays: $0, limit: limit) }, range: RecipeLimits.sinceDays)
            IntRow(title: "Most messages", value: part(limit) { .messagesSearch(query: query, sinceDays: days, limit: $0) }, range: RecipeLimits.chatLimit)
        case .whatsappSearch(let query, let days, let limit):
            TextField("Search for", text: part(query) { .whatsappSearch(query: $0, sinceDays: days, limit: limit) })
            IntRow(title: "Days back", value: part(days) { .whatsappSearch(query: query, sinceDays: $0, limit: limit) }, range: RecipeLimits.sinceDays)
            IntRow(title: "Most messages", value: part(limit) { .whatsappSearch(query: query, sinceDays: days, limit: $0) }, range: RecipeLimits.chatLimit)
        }

        if action.hasTimeRange {
            Toggle("Only items since this recipe last ran", isOn: Binding(get: { action.usesLastRun }, set: { action = action.withLastRun($0) }))

            if action.usesLastRun {
                Text("The first run uses the range above. A later run reads only newer items.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }

        NameRow(name: $name)
    }
}

enum TestKind: String, CaseIterable {
    case equals = "is exactly"
    case contains = "contains"
    case notContains = "does not contain"
    case startsWith = "starts with"
    case notStartsWith = "does not start with"
    case isTrue = "is true"
    case isFalse = "is false"

    static let forText: [TestKind] = [.contains, .notContains, .startsWith, .notStartsWith, .equals]
    static let forFlag: [TestKind] = [.isTrue, .isFalse]

    init(_ test: FieldTest) {
        switch test {
        case .equals: self = .equals
        case .contains: self = .contains
        case .notContains: self = .notContains
        case .startsWith: self = .startsWith
        case .notStartsWith: self = .notStartsWith
        case .isTrue: self = .isTrue
        case .isFalse: self = .isFalse
        }
    }

    func test(_ value: String) -> FieldTest {
        switch self {
        case .equals: return .equals(value)
        case .contains: return .contains(value)
        case .notContains: return .notContains(value)
        case .startsWith: return .startsWith(value)
        case .notStartsWith: return .notStartsWith(value)
        case .isTrue: return .isTrue
        case .isFalse: return .isFalse
        }
    }

    static func value(_ test: FieldTest) -> String {
        switch test {
        case .equals(let value), .contains(let value), .notContains(let value), .startsWith(let value), .notStartsWith(let value): return value
        case .isTrue, .isFalse: return ""
        }
    }
}

struct ConditionRow: View {
    @Binding var condition: Condition
    let kind: DatasetKind?
    let remove: () -> Void

    var fields: [String] {
        let known = kind?.fieldNames ?? []

        return known.contains(condition.field) || condition.field.isEmpty ? known : known + [condition.field]
    }

    var isFlag: Bool {
        kind?.type(of: condition.field) == .flag
    }

    var body: some View {
        HStack {
            Picker("Field", selection: Binding(get: { condition.field }, set: { field in
                let flag = kind?.type(of: field) == .flag

                condition = Condition(field: field, test: flag ? .isTrue : (isFlag ? .contains("") : condition.test))
            })) {
                ForEach(fields, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 120)

            Picker("Test", selection: Binding(get: { TestKind(condition.test) }, set: { condition.test = $0.test(TestKind.value(condition.test)) })) {
                ForEach(isFlag ? TestKind.forFlag : TestKind.forText, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .frame(width: 170)

            if !isFlag {
                TextField("text", text: Binding(get: { TestKind.value(condition.test) }, set: { condition.test = TestKind(condition.test).test($0) }))
                    .labelsHidden()
            } else {
                Spacer()
            }

            Button(action: remove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove this test")
        }
    }
}

struct ShapeStepForm: View {
    @Binding var action: ShapeAction
    @Binding var from: String
    @Binding var name: String
    let datasets: [String]
    let kind: DatasetKind?

    var sources: [String] {
        datasets.contains(from) || from.isEmpty ? datasets : datasets + [from]
    }

    var textFields: [String] {
        (kind?.fieldList ?? []).filter { $0.type == .text }.map(\.name)
    }

    var firstField: String {
        kind?.fieldNames.first ?? ""
    }

    var body: some View {
        Picker("Shape", selection: Binding(get: { action.name }, set: { choice in
            switch choice {
            case "filter": action = .filter([Condition(field: textFields.first ?? firstField, test: .contains(""))])
            case "trim": action = .trim(field: textFields.last ?? firstField, chars: 400)
            default: action = .limit(20)
            }
        })) {
            Text("Keep the items that match").tag("filter")
            Text("Keep the first items").tag("limit")
            Text("Cut a long text").tag("trim")
        }

        Picker("From", selection: $from) {
            if from.isEmpty {
                Text("Choose").tag("")
            }

            ForEach(sources, id: \.self) { Text($0).tag($0) }
        }

        switch action {
        case .filter(let conditions):
            ForEach(Array(conditions.enumerated()), id: \.offset) { index, condition in
                ConditionRow(condition: Binding(get: { condition }, set: { changed in
                    var list = conditions

                    list[index] = changed
                    action = .filter(list)
                }), kind: kind, remove: {
                    var list = conditions

                    list.remove(at: index)
                    action = .filter(list)
                })
            }

            Button("Add a test") {
                action = .filter(conditions + [Condition(field: textFields.first ?? firstField, test: .contains(""))])
            }
            .buttonStyle(.link)
        case .limit(let count):
            IntRow(title: "Number of items", value: Binding(get: { count }, set: { action = .limit($0) }), range: RecipeLimits.shapeCount)
        case .trim(let field, let chars):
            Picker("Field", selection: Binding(get: { field }, set: { action = .trim(field: $0, chars: chars) })) {
                ForEach(textFields.contains(field) || field.isEmpty ? textFields : textFields + [field], id: \.self) { Text($0).tag($0) }
            }

            IntRow(title: "Characters", value: Binding(get: { chars }, set: { action = .trim(field: field, chars: $0) }), range: RecipeLimits.trimChars)
        }

        NameRow(name: $name)
    }
}

struct AskStepForm: View {
    @Binding var text: String
    @Binding var with: [String]
    @Binding var name: String
    let datasets: [String]

    var body: some View {
        Text("What do you want Axel to write?")

        TextEditor(text: $text)
            .font(.body)
            .frame(minHeight: 90)
            .scrollContentBackground(.hidden)
            .padding(6)
            .background(.background, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
            .accessibilityLabel("Request")

        Text("Data for the model").foregroundStyle(.secondary)

        ForEach(datasets + with.filter { !datasets.contains($0) }, id: \.self) { dataset in
            Toggle(dataset, isOn: Binding(get: { with.contains(dataset) }, set: { on in
                let kept = with.filter { $0 != dataset }

                with = on ? (datasets + with).filter { kept.contains($0) || $0 == dataset }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } } : kept
            }))
            .font(.body.monospaced())
        }

        NameRow(name: $name)
    }
}

struct ShowStepForm: View {
    @Binding var name: String
    let answers: [String]

    var body: some View {
        Picker("Show", selection: $name) {
            if name.isEmpty {
                Text("Choose").tag("")
            }

            ForEach(answers.contains(name) || name.isEmpty ? answers : answers + [name], id: \.self) { Text($0).tag($0) }
        }
    }
}
