import AxelCore
import Foundation

public struct ResultSection: Equatable {
    public var heading: String?
    public var items: [String]

    public init(heading: String?, items: [String]) {
        self.heading = heading
        self.items = items
    }
}

public enum Presentation {
    public static func runLogLine(_ index: Int, _ step: StepLog) -> String {
        let count = step.itemCount.map { ", \($0) items" } ?? ""
        var line = "\(index + 1). \(step.kind) \(step.name)\(count), \(String(format: "%.1f", step.seconds)) s"

        if let problem = step.problem {
            line += ". \(problem)"
        }

        if let note = step.note {
            line += ". \(note)"
        }

        return line
    }

    public static func notificationDetail(_ status: NotificationStatus) -> String {
        switch status {
        case .allowed: return "Allowed. Axel shows a notification when a recipe has a result."
        case .notAsked: return "Not set. Axel cannot show a notification when a recipe has a result."
        case .denied: return "Not allowed. Axel cannot show a notification when a recipe has a result."
        }
    }

    public static func notificationButton(_ status: NotificationStatus) -> String? {
        switch status {
        case .allowed: return nil
        case .notAsked: return "Allow…"
        case .denied: return "Open System Settings…"
        }
    }

    static func isHeading(_ line: String) -> Bool {
        let letters = line.filter(\.isLetter)

        return letters.count >= 4 && line.count <= 60 && !letters.contains(where: \.isLowercase)
    }

    public static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)

        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    public static func plain(_ text: String) -> String {
        resultSections(text)
            .flatMap { section in (section.heading.map { [$0] } ?? []) + section.items.map { String(inline($0).characters) } }
            .joined(separator: "\n")
    }

    static func isRule(_ line: String) -> Bool {
        let marks = line.filter { !$0.isWhitespace }

        return marks.count >= 3 && Set(marks).count == 1 && "-*_".contains(marks.first ?? " ")
    }

    static func headingText(_ text: String) -> String {
        var out = text.trimmingCharacters(in: .whitespaces)

        if out.hasPrefix("**"), out.hasSuffix("**"), out.count > 4 {
            out = String(out.dropFirst(2).dropLast(2))
        }

        if out.hasSuffix(":") {
            out = String(out.dropLast())
        }

        return out.trimmingCharacters(in: .whitespaces)
    }

    // Recognize the starter recipe’s plain-text sections, including older saved results.
    static let digestHeadings = ["Today's calendar", "Reminders due", "Needs your reply or action", "Skipped"]

    static func digestHeading(_ text: String) -> String? {
        let title = headingText(text).replacingOccurrences(of: "’", with: "'")
        return digestHeadings.first { $0.caseInsensitiveCompare(title) == .orderedSame }
    }

    static func markdownHeading(_ line: String) -> String? {
        let hashes = line.prefix { $0 == "#" }.count

        if (1...6).contains(hashes), line.dropFirst(hashes).first == " " {
            return headingText(String(line.dropFirst(hashes)))
        }

        if line.hasPrefix("**"), line.hasSuffix("**"), line.count > 4, !line.dropFirst(2).dropLast(2).contains("**") {
            return headingText(line)
        }

        return nil
    }

    static func bullet(_ line: String) -> String? {
        if let first = line.first, "*-+•".contains(first), line.dropFirst().first?.isWhitespace == true {
            return "• " + line.dropFirst().trimmingCharacters(in: .whitespaces)
        }

        let digits = line.prefix { $0.isASCII && $0.isNumber }
        let rest = line.dropFirst(digits.count)

        if (1...3).contains(digits.count), let mark = rest.first, ".)".contains(mark), rest.dropFirst().first?.isWhitespace == true {
            return "\(digits). " + rest.dropFirst().trimmingCharacters(in: .whitespaces)
        }

        return nil
    }

    public static func resultSections(_ text: String) -> [ResultSection] {
        var sections: [ResultSection] = []

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)

            if line.isEmpty || isRule(line) {
                continue
            }

            if let heading = markdownHeading(line) ?? digestHeading(line) {
                sections.append(ResultSection(heading: heading, items: []))

                continue
            }

            let item = bullet(line)

            if item == nil, isHeading(line) {
                sections.append(ResultSection(heading: line, items: []))
            } else if sections.isEmpty {
                sections.append(ResultSection(heading: nil, items: [item ?? line]))
            } else {
                sections[sections.count - 1].items.append(item ?? line)
            }
        }

        return sections
    }

    public static func triggerText(_ trigger: Trigger) -> String {
        switch trigger {
        case .manual:
            return "Manual only"
        case .daily(let time):
            return "Every day at \(time.text)"
        case .weekly(let days, let time):
            let names = Weekday.allCases.filter(days.contains).map { $0.rawValue.capitalized }

            return "\(names.isEmpty ? "No day" : names.joined(separator: ", ")) at \(time.text)"
        case .everyHours(let count):
            return count == 1 ? "Every hour" : "Every \(count) hours"
        }
    }

    static func format(_ pattern: String, _ date: Date, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()

        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern

        return formatter.string(from: date)
    }

    public static func runTime(_ date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 99

        switch days {
        case 0: return "Today " + format("HH:mm", date, calendar)
        case 1: return "Yesterday " + format("HH:mm", date, calendar)
        default: return format("d MMM HH:mm", date, calendar)
        }
    }

    public static func stateText(_ outcome: RunOutcome) -> String {
        switch outcome.state {
        case .completed:
            let seconds = max(1, Int(outcome.seconds.rounded()))

            return seconds < 60 ? "Completed in \(seconds) s" : "Completed in \(seconds / 60) min \(seconds % 60) s"
        case .completedWithProblems:
            return "Completed with problems"
        case .failed:
            return "Failed"
        }
    }

    public static func problemText(_ problem: RecipeProblem) -> String {
        (problem.step.map { "Step \($0 + 1): " } ?? "") + problem.message
    }
}
