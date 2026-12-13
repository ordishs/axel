import AxelData
import Foundation

public struct RecipeRunner: Sendable {
    struct Failure: Error {
        var message: String
    }

    let data: DataReading
    let model: LanguageModel
    let clock: Clock
    let calendar: Calendar
    let options: ModelOptions

    public init(data: DataReading, model: LanguageModel, clock: Clock = SystemClock(), calendar: Calendar = .current, options: ModelOptions = ModelOptions()) {
        self.data = data
        self.model = model
        self.clock = clock
        self.calendar = calendar
        self.options = options
    }

    static func grouped(_ value: Int) -> String {
        let formatter = NumberFormatter()

        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal

        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    public static func reason(_ error: Error) -> String {
        switch error {
        case DataError.permissionMissing(let permission): return "Axel does not have the \(permission.displayName) permission."
        case DataError.unavailable(_, let reason): return reason
        default: return error.localizedDescription
        }
    }

    public static let longestGap: TimeInterval = 30 * 86400

    public static func kind(of action: ReadAction) -> DatasetKind {
        switch action {
        case .sinceLastRun(let inner): return kind(of: inner)
        case .mailList, .mailSearch, .mailRead: return .mail
        case .calendarEvents: return .calendar
        case .remindersList: return .reminders
        case .messagesRecent, .messagesSearch: return .messages
        case .whatsappRecent, .whatsappSearch: return .whatsapp
        case .notesSearch, .notesRead: return .notes
        }
    }

    func day(_ offset: Int, from now: Date) -> Date {
        let start = calendar.startOfDay(for: now)

        return calendar.date(byAdding: .day, value: offset, to: start) ?? start.addingTimeInterval(Double(offset) * 86400)
    }

    func full(_ action: ReadAction, _ input: Dataset, limit: Int, chars: Int) async throws -> Dataset {
        var items: [Item] = []

        for var item in input.items.prefix(limit) {
            if case .mailRead = action, case .number(let id) = item.fields["id"], let message = try await data.mailMessage(id: id, maxChars: chars), message.bodyAvailable {
                item.fields["preview"] = .text(message.body)
            }

            if case .notesRead = action, case .text(let id) = item.fields["id"], let note = try await data.note(id: id, maxChars: chars) {
                item.fields["excerpt"] = .text(note.text)
            }

            items.append(item)
        }

        return Dataset(kind: Self.kind(of: action), items: items, unavailable: input.unavailable)
    }

    static func limit(of action: ReadAction) -> Int? {
        switch action {
        case .mailList(_, let limit, _, _), .mailSearch(_, _, let limit, _): return limit
        case .messagesRecent(_, let limit), .whatsappRecent(_, let limit): return limit
        case .messagesSearch(_, _, let limit), .whatsappSearch(_, _, let limit): return limit
        default: return nil
        }
    }

    static func widened(_ action: ReadAction, seconds: TimeInterval) -> ReadAction {
        let days = min(30, max(1, Int((seconds / 86400).rounded(.up))))
        let hours = min(720, max(1, Int((seconds / 3600).rounded(.up))))

        switch action {
        case .mailList(_, let limit, let unreadOnly, let previewChars): return .mailList(sinceDays: days, limit: limit, unreadOnly: unreadOnly, previewChars: previewChars)
        case .mailSearch(let query, _, let limit, let previewChars): return .mailSearch(query: query, sinceDays: days, limit: limit, previewChars: previewChars)
        case .messagesRecent(_, let limit): return .messagesRecent(sinceHours: hours, limit: limit)
        case .whatsappRecent(_, let limit): return .whatsappRecent(sinceHours: hours, limit: limit)
        case .messagesSearch(let query, _, let limit): return .messagesSearch(query: query, sinceDays: days, limit: limit)
        case .whatsappSearch(let query, _, let limit): return .whatsappSearch(query: query, sinceDays: days, limit: limit)
        default: return action
        }
    }

    func read(_ action: ReadAction, since: Date, now: Date) async throws -> (Dataset, String?) {
        let gap = now.timeIntervalSince(since)
        let cut = gap > Self.longestGap
        let from = cut ? now.addingTimeInterval(-Self.longestGap) : since
        let fetched = try await read(Self.widened(action, seconds: min(gap, Self.longestGap)), now: now)

        let kept = fetched.items.filter { item in
            if case .date(let date) = item.fields["date"] { return date >= from }

            return true
        }

        var notes: [String] = []

        if cut {
            notes.append("The last run was more than 30 days ago. Axel read the last 30 days.")
        }

        if let limit = Self.limit(of: action), fetched.items.count >= limit, kept.count == fetched.items.count {
            notes.append("Axel reached the limit of \(limit) items. Older new items are not included.")
        }

        return (Dataset(kind: fetched.kind, items: kept, unavailable: fetched.unavailable), notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    func read(_ action: ReadAction, from input: Dataset? = nil, now: Date) async throws -> Dataset {
        switch action {
        case .sinceLastRun(let inner):
            return try await read(inner, from: input, now: now)
        case .mailRead(_, let limit, let chars), .notesRead(_, let limit, let chars):
            return try await full(action, input ?? Dataset(kind: Self.kind(of: action), items: []), limit: limit, chars: chars)
        case .messagesSearch(let query, let sinceDays, let limit):
            return DataMapper.dataset(try await data.searchMessages(query: query, sinceDays: sinceDays, limit: limit), kind: .messages)
        case .whatsappSearch(let query, let sinceDays, let limit):
            return DataMapper.dataset(try await data.searchWhatsapp(query: query, sinceDays: sinceDays, limit: limit), kind: .whatsapp)
        case .mailList(let sinceDays, let limit, let unreadOnly, let previewChars):
            return DataMapper.dataset(try await data.mail(MailQuery(sinceDays: sinceDays, limit: limit, unreadOnly: unreadOnly)), previewChars: previewChars)
        case .mailSearch(let query, let sinceDays, let limit, let previewChars):
            return DataMapper.dataset(try await data.mail(MailQuery(sinceDays: sinceDays, limit: limit, search: query)), previewChars: previewChars)
        case .calendarEvents(let range):
            let interval: DateInterval

            switch range {
            case .today: interval = DateInterval(start: day(0, from: now), end: day(1, from: now))
            case .tomorrow: interval = DateInterval(start: day(1, from: now), end: day(2, from: now))
            case .next_7_days: interval = DateInterval(start: day(0, from: now), end: day(7, from: now))
            }

            return DataMapper.dataset(try await data.events(in: interval))
        case .remindersList(let due):
            let boundary: Date?

            switch due {
            case .today_or_overdue: boundary = day(1, from: now)
            case .next_7_days: boundary = day(7, from: now)
            case .all_open: boundary = nil
            }

            return DataMapper.dataset(try await data.reminders(dueBefore: boundary), startOfToday: day(0, from: now))
        case .messagesRecent(let sinceHours, let limit):
            return DataMapper.dataset(try await data.messages(sinceHours: sinceHours, limit: limit), kind: .messages)
        case .whatsappRecent(let sinceHours, let limit):
            return DataMapper.dataset(try await data.whatsapp(sinceHours: sinceHours, limit: limit), kind: .whatsapp)
        case .notesSearch(let query, let limit):
            return DataMapper.dataset(try await data.notes(query: query, limit: limit))
        }
    }

    func ask(_ text: String, _ inputs: [Dataset], now: Date) async throws -> String {
        let blocks = inputs.map { TextBlocks.block($0, timeZone: calendar.timeZone) }
        let system = AskPrompt.system(ask: text)
        let user = AskPrompt.user(blocks: blocks, now: now, timeZone: calendar.timeZone)
        let limit = model.contextTokens - options.maxOutputTokens

        do {
            let used = try await model.countTokens(system + "\n" + user)

            if used > limit {
                var message = "The data is too large for the model: \(Self.grouped(used)) tokens, the limit is \(Self.grouped(limit))."

                if let largest = zip(inputs, blocks).max(by: { $0.1.count < $1.1.count }) {
                    message += " The largest source is \(largest.0.kind.heading) with \(Self.grouped(largest.0.items.count)) items."
                }

                throw Failure(message: message + " Lower \"limit\" or \"preview_chars\" in the recipe.")
            }

            return try ReplyCleaner.clean(try await model.respond(system: system, user: user, options: options).text)
        } catch let error as ModelError {
            throw Failure(message: error.userMessage)
        } catch let error as Failure {
            throw error
        } catch {
            throw Failure(message: ModelError.server(error.localizedDescription).userMessage)
        }
    }

    public func run(_ recipe: Recipe, lastReads: [String: Date] = [:]) async -> RunOutcome {
        let now = clock.now
        let began = Date()
        var datasets: [String: Dataset] = [:]
        var texts: [String: String] = [:]
        var problems: [String] = []
        var logs: [StepLog] = []
        var shown: String?
        var failure: String?

        steps: for (index, step) in recipe.steps.enumerated() {
            let stepBegan = Date()

            func log(_ kind: String, _ name: String, count: Int? = nil, problem: String? = nil, source: Source? = nil, missingPermission: Permission? = nil, note: String? = nil) {
                logs.append(StepLog(kind: kind, name: name, itemCount: count, seconds: Date().timeIntervalSince(stepBegan), problem: problem, source: source, missingPermission: missingPermission, note: note))
            }

            func fail(_ kind: String, _ name: String, _ message: String) {
                failure = message
                log(kind, name, problem: message)
            }

            func undefined(_ name: String) -> String {
                "Step \(index + 1): \"\(name)\" is not the output of an earlier step."
            }

            switch step {
            case .read(let action, let name):
                var input: Dataset?

                if let from = action.from {
                    guard let found = datasets[from] else {
                        fail("read", name, undefined(from))

                        break steps
                    }

                    input = found
                }

                do {
                    let dataset: Dataset
                    var note: String?

                    if case .sinceLastRun(let inner) = action, let since = lastReads[name] {
                        (dataset, note) = try await read(inner, since: since, now: now)
                    } else {
                        dataset = try await read(action, from: input, now: now)
                    }

                    datasets[name] = dataset
                    log("read", name, count: dataset.items.count, source: input?.items.isEmpty == true ? nil : action.source, note: note)
                } catch {
                    let problem = "Could not read \(action.source.displayName): \(Self.reason(error))"

                    datasets[name] = Dataset(kind: Self.kind(of: action), items: [], unavailable: true)
                    problems.append(problem)
                    let permission: Permission?
                    if case DataError.permissionMissing(let missing) = error {
                        permission = missing
                    } else {
                        permission = nil
                    }
                    log("read", name, count: 0, problem: problem, source: action.source, missingPermission: permission)
                }
            case .shape(let action, let from, let name):
                guard let input = datasets[from] else {
                    fail("shape", name, undefined(from))

                    break steps
                }

                do {
                    let dataset = try Shape.apply(action, to: input)

                    datasets[name] = dataset
                    log("shape", name, count: dataset.items.count)
                } catch {
                    fail("shape", name, "Step \(index + 1): \((error as? ShapeError)?.message ?? error.localizedDescription)")

                    break steps
                }
            case .ask(let text, let with, let name):
                var inputs: [Dataset] = []

                for input in with {
                    guard let dataset = datasets[input] else {
                        fail("ask", name, undefined(input))

                        break steps
                    }

                    inputs.append(dataset)
                }

                do {
                    texts[name] = try await ask(text, inputs, now: now)
                    log("ask", name)
                } catch {
                    fail("ask", name, (error as? Failure)?.message ?? error.localizedDescription)

                    break steps
                }
            case .show(let name):
                guard let text = texts[name] else {
                    fail("show", name, undefined(name))

                    break steps
                }

                shown = text
                log("show", name)
            }
        }

        if failure == nil, shown == nil {
            failure = "The recipe has no show step."
        }

        let state: RunState = failure != nil ? .failed : (problems.isEmpty ? .completed : .completedWithProblems)
        var text = ""

        if failure == nil {
            text = problems.isEmpty ? (shown ?? "") : (problems + ["", shown ?? ""]).joined(separator: "\n")
        }

        return RunOutcome(
            recipeName: recipe.name,
            started: now,
            seconds: Date().timeIntervalSince(began),
            state: state,
            text: text,
            problems: problems,
            failure: failure,
            steps: logs,
            modelName: model.name
        )
    }
}
