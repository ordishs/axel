import Foundation
import Yams

public enum RecipeCodec {
    public static func decode(_ yaml: String) throws -> Recipe {
        var text = yaml

        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }

        text = text.replacingOccurrences(of: "\r\n", with: "\n")

        let root: Node?

        do {
            root = try Yams.compose(yaml: text)
        } catch {
            throw RecipeError(problems: [RecipeProblem(step: nil, message: "This file is not a recipe. " + RecipeDecoder.summary(of: error))])
        }

        guard let root, case .mapping = root else {
            throw RecipeError(problems: [RecipeProblem(step: nil, message: "This file is not a recipe. It has no \"axel: 1\" line.")])
        }

        var decoder = RecipeDecoder()
        let recipe = decoder.recipe(root)

        guard decoder.problems.isEmpty, let recipe else {
            throw RecipeError(problems: decoder.problems)
        }

        return recipe
    }

    public static func encode(_ recipe: Recipe) throws -> String {
        try Yams.serialize(node: RecipeEncoder.node(recipe), width: -1, allowUnicode: true)
    }
}

struct RecipeDecoder {
    static let kinds = ["read", "shape", "ask", "show"]
    static let partKeys = ["with", "as", "from", "where", "count", "field", "chars"]
    static let tests = ["equals", "contains", "not_contains", "starts_with", "not_starts_with", "is"]

    var problems: [RecipeProblem] = []

    static func summary(of error: Error) -> String {
        let text = String(describing: error).split(separator: "\n").first.map(String.init) ?? ""

        return text.isEmpty ? "The text is not valid YAML." : "The text is not valid YAML: \(text)"
    }

    static func validName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.count <= 40 else { return false }

        let letters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz")
        let rest = letters.union(CharacterSet(charactersIn: "0123456789_"))

        return letters.contains(first) && name.unicodeScalars.allSatisfy(rest.contains)
    }

    mutating func add(_ message: String, _ step: Int? = nil) {
        problems.append(RecipeProblem(step: step, message: message))
    }

    mutating func map(_ node: Node, allowed: [String], _ step: Int?) -> [String: Node] {
        guard case .mapping(let mapping) = node else { return [:] }

        var out: [String: Node] = [:]

        for (key, value) in mapping {
            let name = key.scalar?.string ?? "?"

            if !allowed.contains(name) {
                add("Unknown key \"\(name)\".", step)
            } else if out[name] != nil {
                add("The key \"\(name)\" is there two times.", step)
            } else {
                out[name] = value
            }
        }

        return out
    }

    mutating func int(_ parts: [String: Node], _ key: String, default fallback: Int?, in range: ClosedRange<Int>, _ step: Int?) -> Int {
        guard let node = parts[key] else {
            if let fallback { return fallback }

            add("\"\(key)\" is missing.", step)

            return range.lowerBound
        }

        guard let text = node.scalar?.string, let value = Int(text), range.contains(value) else {
            add("\"\(key)\" must be from \(range.lowerBound) to \(range.upperBound).", step)

            return range.lowerBound
        }

        return value
    }

    mutating func bool(_ parts: [String: Node], _ key: String, default fallback: Bool?, _ step: Int?) -> Bool {
        guard let node = parts[key] else {
            if let fallback { return fallback }

            add("\"\(key)\" is missing.", step)

            return false
        }

        switch node.scalar?.string {
        case "true": return true
        case "false": return false
        default:
            add("\"\(key)\" must be true or false.", step)

            return false
        }
    }

    mutating func choice<T: RawRepresentable & CaseIterable>(_ parts: [String: Node], _ key: String, default fallback: T, _ step: Int?) -> T where T.RawValue == String {
        guard let node = parts[key] else { return fallback }

        guard let text = node.scalar?.string, let value = T(rawValue: text) else {
            add("\"\(key)\" must be one of: \(T.allCases.map(\.rawValue).joined(separator: ", ")).", step)

            return fallback
        }

        return value
    }

    mutating func text(_ parts: [String: Node], _ key: String, default fallback: String?, _ step: Int?) -> String {
        guard let node = parts[key] else {
            if let fallback { return fallback }

            add("\"\(key)\" is missing.", step)

            return ""
        }

        guard let text = node.scalar?.string else {
            add("\"\(key)\" must be text.", step)

            return ""
        }

        if text.count > RecipeLimits.queryLength {
            add("\"\(key)\" is longer than \(RecipeLimits.queryLength) characters.", step)
        }

        return text
    }

    mutating func name(_ parts: [String: Node], _ key: String, _ step: Int?) -> String {
        guard let node = parts[key] else {
            add("\"\(key)\" is missing.", step)

            return ""
        }

        let text = node.scalar?.string ?? ""

        if !Self.validName(text) {
            add("The name \"\(text)\" is not valid. Use lower-case letters, digits and \"_\", and start with a letter.", step)
        }

        return text
    }

    mutating func recipe(_ root: Node) -> Recipe? {
        guard case .mapping(let mapping) = root else { return nil }

        let versionText = mapping.first(where: { $0.key.scalar?.string == "axel" })?.value.scalar?.string

        guard let version = versionText.flatMap({ Int($0) }) else {
            add("The first line of a recipe must be \"axel: 1\".")

            return nil
        }

        guard version == 1 else {
            add(version > 1 ? "This recipe needs a newer version of Axel." : "The first line of a recipe must be \"axel: 1\".")

            return nil
        }

        let parts = map(root, allowed: ["axel", "name", "when", "steps"], nil)
        let name = (parts["name"]?.scalar?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if name.isEmpty {
            add("The recipe needs a name.")
        } else if name.count > 80 {
            add("The name of the recipe is longer than 80 characters.")
        }

        let trigger = parts["when"].map { self.trigger($0) } ?? .manual
        var steps: [Step] = []

        if let node = parts["steps"], case .sequence(let sequence) = node {
            for (index, item) in sequence.enumerated() {
                if let step = step(item, index) {
                    steps.append(step)
                }
            }
        } else {
            add("The recipe has no steps.")
        }

        return Recipe(name: name, trigger: trigger, steps: steps)
    }

    mutating func trigger(_ node: Node) -> Trigger {
        if let text = node.scalar?.string {
            if text != "manual" {
                add("Unknown schedule \"\(text)\". Use manual, or a list with \"every\".")
            }

            return .manual
        }

        guard case .mapping(let mapping) = node, let every = mapping.first(where: { $0.key.scalar?.string == "every" })?.value.scalar?.string else {
            add("\"when\" must be manual, or a list with \"every\".")

            return .manual
        }

        switch every {
        case "day":
            let parts = map(node, allowed: ["every", "at"], nil)

            return .daily(time(parts))
        case "week":
            let parts = map(node, allowed: ["every", "on", "at"], nil)
            var days: Set<Weekday> = []

            if let list = parts["on"], case .sequence(let sequence) = list, sequence.count > 0 {
                for item in sequence {
                    let text = item.scalar?.string ?? "?"

                    if let day = Weekday(rawValue: text) {
                        days.insert(day)
                    } else {
                        add("Unknown day \"\(text)\". Use mon, tue, wed, thu, fri, sat or sun.")
                    }
                }
            } else {
                add("\"on\" must be a list of days such as [mon, wed, fri].")
            }

            return .weekly(days, time(parts))
        case "hours":
            let parts = map(node, allowed: ["every", "count"], nil)

            return .everyHours(int(parts, "count", default: nil, in: RecipeLimits.hoursCount, nil))
        default:
            add("Unknown schedule \"\(every)\". Use day, week or hours.")

            return .manual
        }
    }

    mutating func time(_ parts: [String: Node]) -> TimeOfDay {
        guard let text = parts["at"]?.scalar?.string, let time = TimeOfDay(text: text) else {
            add("\"at\" must be a time such as \"10:00\".")

            return TimeOfDay(hour: 0, minute: 0)
        }

        return time
    }

    mutating func step(_ node: Node, _ index: Int) -> Step? {
        guard case .mapping(let mapping) = node else {
            add("A step must have one kind: read, shape, ask or show.", index)

            return nil
        }

        let keys = mapping.map { $0.key.scalar?.string ?? "?" }
        let found = Self.kinds.filter(keys.contains)

        guard found.count == 1 else {
            let unknown = keys.filter { !Self.partKeys.contains($0) && !Self.kinds.contains($0) }

            if found.count > 1 {
                add("A step has only one kind. This step has: \(found.joined(separator: ", ")).", index)
            } else if unknown.isEmpty {
                add("A step must have one kind: read, shape, ask or show.", index)
            } else {
                unknown.forEach { add("Unknown step kind \"\($0)\".", index) }
            }

            return nil
        }

        switch found[0] {
        case "read": return read(node, index)
        case "shape": return shape(node, index)
        case "ask": return ask(node, index)
        default: return show(node, index)
        }
    }

    mutating func read(_ node: Node, _ index: Int) -> Step? {
        let parts = map(node, allowed: ["read", "from", "with", "as"], index)
        let action = parts["read"]?.scalar?.string ?? ""
        let full = action == "mail.read" || action == "notes.read"

        guard ReadAction.names.contains(action) else {
            add("Unknown read action \"\(action)\".", index)

            return nil
        }

        let allowed: [String]

        switch action {
        case "mail.list": allowed = ["since", "since_days", "limit", "unread_only", "preview_chars"]
        case "mail.search": allowed = ["query", "since", "since_days", "limit", "preview_chars"]
        case "calendar.events": allowed = ["range"]
        case "reminders.list": allowed = ["due"]
        case "notes.search": allowed = ["query", "limit"]
        case "mail.read", "notes.read": allowed = ["limit", "chars"]
        case "messages.search", "whatsapp.search": allowed = ["query", "since", "since_days", "limit"]
        default: allowed = ["since", "since_hours", "limit"]
        }

        if parts["from"] != nil, !full {
            add("\"from\" is only for mail.read and notes.read.", index)
        }

        var arguments: [String: Node] = [:]

        if let with = parts["with"] {
            if case .mapping = with {
                arguments = map(with, allowed: allowed, index)
            } else {
                add("\"with\" must be a list of arguments.", index)
            }
        }

        var lastRun = false

        if let since = arguments["since"] {
            if since.scalar?.string == "last_run" {
                lastRun = true
            } else {
                add("\"since\" must be last_run.", index)
            }
        }

        let result: ReadAction

        switch action {
        case "mail.list":
            let sinceDays = int(arguments, "since_days", default: RecipeLimits.defaultSinceDays, in: RecipeLimits.sinceDays, index)
            let limit = int(arguments, "limit", default: RecipeLimits.defaultMailLimit, in: RecipeLimits.mailLimit, index)
            let unreadOnly = bool(arguments, "unread_only", default: false, index)
            let previewChars = int(arguments, "preview_chars", default: RecipeLimits.defaultPreviewChars, in: RecipeLimits.previewChars, index)

            result = .mailList(sinceDays: sinceDays, limit: limit, unreadOnly: unreadOnly, previewChars: previewChars)
        case "mail.search":
            let query = text(arguments, "query", default: nil, index)

            if arguments["query"] != nil, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                add("\"query\" is missing.", index)
            }

            let sinceDays = int(arguments, "since_days", default: RecipeLimits.defaultSinceDays, in: RecipeLimits.sinceDays, index)
            let limit = int(arguments, "limit", default: RecipeLimits.defaultMailLimit, in: RecipeLimits.mailLimit, index)
            let previewChars = int(arguments, "preview_chars", default: RecipeLimits.defaultPreviewChars, in: RecipeLimits.previewChars, index)

            result = .mailSearch(query: query, sinceDays: sinceDays, limit: limit, previewChars: previewChars)
        case "calendar.events":
            result = .calendarEvents(choice(arguments, "range", default: CalendarRange.today, index))
        case "reminders.list":
            result = .remindersList(choice(arguments, "due", default: ReminderDue.today_or_overdue, index))
        case "notes.search":
            let query = text(arguments, "query", default: "", index)

            result = .notesSearch(query: query, limit: int(arguments, "limit", default: RecipeLimits.defaultNotesLimit, in: RecipeLimits.notesLimit, index))
        case "mail.read", "notes.read":
            var from = ""

            if parts["from"] == nil {
                add("\"from\" is missing. A \(action) step needs the name of an earlier step.", index)
            } else {
                from = name(parts, "from", index)
            }

            let limit = int(arguments, "limit", default: RecipeLimits.defaultReadLimit, in: RecipeLimits.readLimit, index)
            let chars = int(arguments, "chars", default: RecipeLimits.defaultReadChars, in: RecipeLimits.readChars, index)

            result = action == "mail.read" ? .mailRead(from: from, limit: limit, chars: chars) : .notesRead(from: from, limit: limit, chars: chars)
        case "messages.search", "whatsapp.search":
            let query = text(arguments, "query", default: "", index)

            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                add("\"query\" is missing.", index)
            }

            let sinceDays = int(arguments, "since_days", default: RecipeLimits.defaultSinceDays, in: RecipeLimits.sinceDays, index)
            let limit = int(arguments, "limit", default: RecipeLimits.defaultChatLimit, in: RecipeLimits.chatLimit, index)

            result = action == "messages.search" ? .messagesSearch(query: query, sinceDays: sinceDays, limit: limit) : .whatsappSearch(query: query, sinceDays: sinceDays, limit: limit)
        default:
            let sinceHours = int(arguments, "since_hours", default: RecipeLimits.defaultSinceHours, in: RecipeLimits.sinceHours, index)
            let limit = int(arguments, "limit", default: RecipeLimits.defaultChatLimit, in: RecipeLimits.chatLimit, index)

            result = action == "messages.recent" ? .messagesRecent(sinceHours: sinceHours, limit: limit) : .whatsappRecent(sinceHours: sinceHours, limit: limit)
        }

        return .read(lastRun ? .sinceLastRun(result) : result, as: name(parts, "as", index))
    }

    mutating func shape(_ node: Node, _ index: Int) -> Step? {
        guard case .mapping(let mapping) = node else { return nil }

        let action = mapping.first(where: { $0.key.scalar?.string == "shape" })?.value.scalar?.string ?? ""
        let result: ShapeAction
        let parts: [String: Node]

        switch action {
        case "filter":
            parts = map(node, allowed: ["shape", "from", "where", "as"], index)

            var conditions: [Condition] = []

            if let list = parts["where"], case .sequence(let sequence) = list, sequence.count > 0 {
                for line in sequence {
                    if let condition = condition(line, index) {
                        conditions.append(condition)
                    }
                }
            } else {
                add("\"where\" is missing.", index)
            }

            result = .filter(conditions)
        case "limit":
            parts = map(node, allowed: ["shape", "from", "count", "as"], index)
            result = .limit(int(parts, "count", default: nil, in: RecipeLimits.shapeCount, index))
        case "trim":
            parts = map(node, allowed: ["shape", "from", "field", "chars", "as"], index)

            let field = text(parts, "field", default: nil, index)

            result = .trim(field: field, chars: int(parts, "chars", default: nil, in: RecipeLimits.trimChars, index))
        default:
            add("Unknown shape action \"\(action)\".", index)

            return nil
        }

        let from = text(parts, "from", default: nil, index)

        return .shape(result, from: from, as: name(parts, "as", index))
    }

    mutating func condition(_ node: Node, _ index: Int) -> Condition? {
        guard case .mapping = node else {
            add("A \"where\" line has one field and one test.", index)

            return nil
        }

        let parts = map(node, allowed: ["field"] + Self.tests, index)
        let found = Self.tests.filter { parts[$0] != nil }

        guard let field = parts["field"]?.scalar?.string, !field.isEmpty, found.count == 1, let value = parts[found[0]]?.scalar?.string else {
            add("A \"where\" line has one field and one test.", index)

            return nil
        }

        switch found[0] {
        case "equals": return Condition(field: field, test: .equals(value))
        case "contains": return Condition(field: field, test: .contains(value))
        case "not_contains": return Condition(field: field, test: .notContains(value))
        case "starts_with": return Condition(field: field, test: .startsWith(value))
        case "not_starts_with": return Condition(field: field, test: .notStartsWith(value))
        default:
            guard value == "true" || value == "false" else {
                add("\"is\" must be true or false.", index)

                return nil
            }

            return Condition(field: field, test: value == "true" ? .isTrue : .isFalse)
        }
    }

    mutating func ask(_ node: Node, _ index: Int) -> Step? {
        let parts = map(node, allowed: ["ask", "with", "as"], index)
        let text = parts["ask"]?.scalar?.string ?? ""

        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add("The ask step has no text.", index)
        }

        var names: [String] = []

        if let with = parts["with"] {
            if case .sequence(let sequence) = with, sequence.allSatisfy({ $0.scalar != nil }) {
                names = sequence.compactMap { $0.scalar?.string }
            } else {
                add("\"with\" must be a list of names such as [mail, calendar].", index)
            }
        }

        return .ask(text: text, with: names, as: name(parts, "as", index))
    }

    mutating func show(_ node: Node, _ index: Int) -> Step? {
        let parts = map(node, allowed: ["show"], index)

        guard let name = parts["show"]?.scalar?.string, !name.isEmpty else {
            add("The show step needs the name of an ask output.", index)

            return nil
        }

        return .show(name)
    }
}

enum RecipeEncoder {
    static func key(_ text: String) -> Node {
        Node(text, Tag(.str), .plain)
    }

    static func word(_ text: String) -> Node {
        Node(text, Tag(.str), .plain)
    }

    static func number(_ value: Int) -> Node {
        Node(String(value), Tag(.int), .plain)
    }

    static func flag(_ value: Bool) -> Node {
        Node(value ? "true" : "false", Tag(.bool), .plain)
    }

    static func text(_ value: String) -> Node {
        Node(value, Tag(.str), value.contains("\n") ? .literal : .any)
    }

    static func flow(_ pairs: [(String, Node)]) -> Node {
        Node(pairs.map { (key($0.0), $0.1) }, Tag(.map), .flow)
    }

    static func block(_ pairs: [(String, Node)]) -> Node {
        Node(pairs.map { (key($0.0), $0.1) }, Tag(.map), .block)
    }

    static func names(_ list: [String]) -> Node {
        Node(list.map(text), Tag(.seq), .flow)
    }

    static func node(_ recipe: Recipe) -> Node {
        block([
            ("axel", number(1)),
            ("name", text(recipe.name)),
            ("when", trigger(recipe.trigger)),
            ("steps", Node(recipe.steps.map(step), Tag(.seq), .block)),
        ])
    }

    static func trigger(_ trigger: Trigger) -> Node {
        switch trigger {
        case .manual:
            return word("manual")
        case .daily(let time):
            return block([("every", word("day")), ("at", Node(time.text, Tag(.str), .doubleQuoted))])
        case .weekly(let days, let time):
            let ordered = Weekday.allCases.filter(days.contains).map { word($0.rawValue) }

            return block([("every", word("week")), ("on", Node(ordered, Tag(.seq), .flow)), ("at", Node(time.text, Tag(.str), .doubleQuoted))])
        case .everyHours(let count):
            return block([("every", word("hours")), ("count", number(count))])
        }
    }

    static func arguments(_ action: ReadAction) -> [(String, Node)] {
        var out: [(String, Node)] = []

        func add(_ name: String, _ value: Int, default fallback: Int) {
            if value != fallback {
                out.append((name, number(value)))
            }
        }

        switch action {
        case .sinceLastRun(let inner):
            return [("since", word("last_run"))] + arguments(inner)
        case .mailList(let sinceDays, let limit, let unreadOnly, let previewChars):
            add("since_days", sinceDays, default: RecipeLimits.defaultSinceDays)
            add("limit", limit, default: RecipeLimits.defaultMailLimit)

            if unreadOnly {
                out.append(("unread_only", flag(true)))
            }

            add("preview_chars", previewChars, default: RecipeLimits.defaultPreviewChars)
        case .mailSearch(let query, let sinceDays, let limit, let previewChars):
            out.append(("query", text(query)))
            add("since_days", sinceDays, default: RecipeLimits.defaultSinceDays)
            add("limit", limit, default: RecipeLimits.defaultMailLimit)
            add("preview_chars", previewChars, default: RecipeLimits.defaultPreviewChars)
        case .calendarEvents(let range):
            if range != .today {
                out.append(("range", word(range.rawValue)))
            }
        case .remindersList(let due):
            if due != .today_or_overdue {
                out.append(("due", word(due.rawValue)))
            }
        case .messagesRecent(let sinceHours, let limit), .whatsappRecent(let sinceHours, let limit):
            add("since_hours", sinceHours, default: RecipeLimits.defaultSinceHours)
            add("limit", limit, default: RecipeLimits.defaultChatLimit)
        case .notesSearch(let query, let limit):
            if !query.isEmpty {
                out.append(("query", text(query)))
            }

            add("limit", limit, default: RecipeLimits.defaultNotesLimit)
        case .mailRead(_, let limit, let chars), .notesRead(_, let limit, let chars):
            add("limit", limit, default: RecipeLimits.defaultReadLimit)
            add("chars", chars, default: RecipeLimits.defaultReadChars)
        case .messagesSearch(let query, let sinceDays, let limit), .whatsappSearch(let query, let sinceDays, let limit):
            out.append(("query", text(query)))
            add("since_days", sinceDays, default: RecipeLimits.defaultSinceDays)
            add("limit", limit, default: RecipeLimits.defaultChatLimit)
        }

        return out
    }

    static func condition(_ condition: Condition) -> Node {
        let test: (String, Node)

        switch condition.test {
        case .equals(let value): test = ("equals", text(value))
        case .contains(let value): test = ("contains", text(value))
        case .notContains(let value): test = ("not_contains", text(value))
        case .startsWith(let value): test = ("starts_with", text(value))
        case .notStartsWith(let value): test = ("not_starts_with", text(value))
        case .isTrue: test = ("is", flag(true))
        case .isFalse: test = ("is", flag(false))
        }

        return flow([("field", text(condition.field)), test])
    }

    static func step(_ step: Step) -> Node {
        switch step {
        case .read(let action, let name):
            var pairs = [("read", word(action.name))]
            let with = arguments(action)

            if let from = action.from {
                pairs.append(("from", text(from)))
            }

            if !with.isEmpty {
                pairs.append(("with", flow(with)))
            }

            pairs.append(("as", text(name)))

            return block(pairs)
        case .shape(let action, let from, let name):
            var pairs = [("shape", word(action.name)), ("from", text(from))]

            switch action {
            case .filter(let conditions):
                pairs.append(("where", Node(conditions.map(condition), Tag(.seq), .block)))
            case .limit(let count):
                pairs.append(("count", number(count)))
            case .trim(let field, let chars):
                pairs.append(("field", text(field)))
                pairs.append(("chars", number(chars)))
            }

            pairs.append(("as", text(name)))

            return block(pairs)
        case .ask(let instruction, let with, let name):
            return block([("ask", text(instruction)), ("with", names(with)), ("as", text(name))])
        case .show(let name):
            return block([("show", text(name))])
        }
    }
}
