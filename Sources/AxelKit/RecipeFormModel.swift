import AxelCore
import AxelData
import Foundation
import Observation

public enum StepKind: CaseIterable, Sendable {
    case read, shape, ask, show

    public var title: String {
        switch self {
        case .read: return "Read"
        case .shape: return "Shape"
        case .ask: return "Ask"
        case .show: return "Show"
        }
    }
}

@MainActor @Observable public final class RecipeFormModel {
    public var name: String
    public var trigger: Trigger
    public var steps: [Step]
    var expandedSteps = IndexSet()

    @ObservationIgnored private let enabled: Set<Source>

    public static let defaultAsk = "Summarise this for me in a few short lines."

    public init(recipe: Recipe?, enabled: Set<Source>) {
        self.enabled = enabled

        if let recipe {
            name = recipe.name
            trigger = recipe.trigger
            steps = recipe.steps
        } else {
            name = ""
            trigger = .manual
            steps = [
                .read(Self.newRead("mail.list"), as: "mail"),
                .ask(text: Self.defaultAsk, with: ["mail"], as: "answer"),
                .show("answer"),
            ]
            expandedSteps.insert(0)
        }
    }

    public static func newRead(_ name: String, from: String = "") -> ReadAction {
        switch name {
        case "mail.read": return .mailRead(from: from, limit: RecipeLimits.defaultReadLimit, chars: RecipeLimits.defaultReadChars)
        case "notes.read": return .notesRead(from: from, limit: RecipeLimits.defaultReadLimit, chars: RecipeLimits.defaultReadChars)
        case "messages.search": return .messagesSearch(query: "", sinceDays: RecipeLimits.defaultSinceDays, limit: RecipeLimits.defaultChatLimit)
        case "whatsapp.search": return .whatsappSearch(query: "", sinceDays: RecipeLimits.defaultSinceDays, limit: RecipeLimits.defaultChatLimit)
        case "mail.search": return .mailSearch(query: "", sinceDays: RecipeLimits.defaultSinceDays, limit: RecipeLimits.defaultMailLimit, previewChars: RecipeLimits.defaultPreviewChars)
        case "calendar.events": return .calendarEvents(.today)
        case "reminders.list": return .remindersList(.today_or_overdue)
        case "messages.recent": return .messagesRecent(sinceHours: RecipeLimits.defaultSinceHours, limit: RecipeLimits.defaultChatLimit)
        case "whatsapp.recent": return .whatsappRecent(sinceHours: RecipeLimits.defaultSinceHours, limit: RecipeLimits.defaultChatLimit)
        case "notes.search": return .notesSearch(query: "", limit: RecipeLimits.defaultNotesLimit)
        default: return .mailList(sinceDays: RecipeLimits.defaultSinceDays, limit: RecipeLimits.defaultMailLimit, unreadOnly: false, previewChars: RecipeLimits.defaultPreviewChars)
        }
    }

    public static func baseName(_ action: ReadAction) -> String {
        String(action.name.split(separator: ".")[0])
    }

    public static func outputName(_ step: Step) -> String? {
        switch step {
        case .read(_, let name), .shape(_, _, let name), .ask(_, _, let name): return name
        case .show: return nil
        }
    }

    public func build() -> Recipe {
        Recipe(name: name.trimmingCharacters(in: .whitespacesAndNewlines), trigger: trigger, steps: steps)
    }

    public var problems: [RecipeProblem] {
        let recipe = build()

        do {
            _ = try RecipeCodec.decode(try RecipeCodec.encode(recipe))
        } catch let error as RecipeError {
            return error.problems
        } catch {
            return [RecipeProblem(step: nil, message: error.localizedDescription)]
        }

        return RecipeValidator.problems(recipe, enabled: enabled)
    }

    public var canSave: Bool {
        problems.isEmpty
    }

    public var definedNames: [(name: String, isDataset: Bool)] {
        names(before: steps.count)
    }

    public func names(before index: Int) -> [(name: String, isDataset: Bool)] {
        var found: [(name: String, isDataset: Bool)] = []

        for step in steps.prefix(max(0, index)) {
            guard let name = Self.outputName(step), !found.contains(where: { $0.name == name }) else { continue }

            if case .ask = step {
                found.append((name, false))
            } else {
                found.append((name, true))
            }
        }

        return found
    }

    public func names(ofKind kind: DatasetKind, before index: Int) -> [String] {
        names(before: index).filter { $0.isDataset && self.kind(of: $0.name, before: index) == kind }.map(\.name)
    }

    public func kind(of name: String, before index: Int) -> DatasetKind? {
        var kinds: [String: DatasetKind] = [:]

        for step in steps.prefix(max(0, index)) {
            switch step {
            case .read(let action, let output):
                kinds[output] = RecipeRunner.kind(of: action)
            case .shape(_, let from, let output):
                kinds[output] = kinds[from]
            case .ask(_, _, let output):
                kinds[output] = nil
            case .show:
                break
            }
        }

        return kinds[name]
    }

    func freeName(_ base: String) -> String {
        let used = Set(steps.compactMap(Self.outputName))

        if !used.contains(base) { return base }

        var number = 2

        while used.contains("\(base)\(number)") {
            number += 1
        }

        return "\(base)\(number)"
    }

    func freeNameKeeping(_ base: String, at index: Int) -> String {
        let used = Set(steps.enumerated().filter { $0.offset != index }.compactMap { Self.outputName($0.element) })

        if !used.contains(base) { return base }

        var number = 2

        while used.contains("\(base)\(number)") {
            number += 1
        }

        return "\(base)\(number)"
    }

    public var hasShow: Bool {
        steps.contains { if case .show = $0 { return true } else { return false } }
    }

    public var insertPositions: [Int] {
        let showIndex = steps.lastIndex { if case .show = $0 { return true } else { return false } }

        return Array(0...(showIndex ?? steps.count))
    }

    public func addStep(_ kind: StepKind, at position: Int? = nil) {
        let showIndex = steps.lastIndex { if case .show = $0 { return true } else { return false } }
        let end = showIndex ?? steps.count
        let index = min(max(position ?? end, 0), end)
        let datasets = names(before: index).filter(\.isDataset).map(\.name)

        switch kind {
        case .read:
            let action = Self.newRead("mail.list")

            steps.insert(.read(action, as: freeName(Self.baseName(action))), at: index)
        case .shape:
            steps.insert(.shape(.limit(20), from: datasets.last ?? "", as: freeName("short")), at: index)
        case .ask:
            steps.insert(.ask(text: Self.defaultAsk, with: datasets, as: freeName("answer")), at: index)
        case .show:
            guard showIndex == nil else { return }

            steps.insert(.show(names(before: index).last { !$0.isDataset }?.name ?? ""), at: index)
        }

        expandedSteps.shift(startingAt: index, by: 1)
        expandedSteps.insert(index)
    }

    public func removeStep(at index: Int) {
        guard steps.indices.contains(index) else { return }

        steps.remove(at: index)
        expandedSteps.remove(index)
        expandedSteps.shift(startingAt: index + 1, by: -1)
    }

    public func moveStep(from: Int, to: Int) {
        guard steps.indices.contains(from), steps.indices.contains(to), from != to else { return }

        let expanded = expandedSteps.contains(from)
        let step = steps[from]

        removeStep(at: from)
        steps.insert(step, at: to)
        expandedSteps.shift(startingAt: to, by: 1)
        if expanded { expandedSteps.insert(to) }
    }
}
