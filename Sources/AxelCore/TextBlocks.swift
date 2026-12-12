import AxelData
import Foundation

public enum TextBlocks {
    public static func cut(_ text: String, to chars: Int) -> String {
        String(text.prefix(max(0, chars)))
    }

    public static func oneLine(_ text: String) -> String {
        var out = ""
        var gap = false

        out.reserveCapacity(text.utf8.count)

        for character in TextSafety.stripHidden(text) {
            if character == "|" || character.isWhitespace || character.isNewline {
                gap = true

                continue
            }

            if gap, !out.isEmpty {
                out.append(" ")
            }

            gap = false
            out.append(character)
        }

        return out
    }

    static func field(_ item: Item, _ name: String, _ chars: Int) -> String {
        cut(oneLine(cut(item.text(name), to: chars * 8 + 64)), to: chars)
    }

    static func stamp(_ value: FieldValue?, _ timeZone: TimeZone) -> String {
        guard case .date(let date) = value else { return "" }

        let formatter = ISO8601DateFormatter()

        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]

        return formatter.string(from: date)
    }

    static func day(_ value: FieldValue?, _ timeZone: TimeZone) -> String {
        String(stamp(value, timeZone).prefix(10))
    }

    static func isMidnight(_ value: FieldValue?, _ timeZone: TimeZone) -> Bool {
        stamp(value, timeZone).dropFirst(10).hasPrefix("T00:00:00")
    }

    static func line(_ item: Item, _ kind: DatasetKind, _ timeZone: TimeZone) -> String {
        let columns: [String]

        switch kind {
        case .mail:
            var id = ""

            if case .number(let value) = item.fields["id"] {
                id = String(value)
            }

            columns = [id, stamp(item.fields["date"], timeZone), item.fields["read"] == .flag(true) ? "read" : "UNREAD", field(item, "from", 80), field(item, "subject", 120), oneLine(item.text("preview"))]
        case .messages, .whatsapp:
            var text = field(item, "text", 200)

            if text.isEmpty, case .text(let kind) = item.fields["kind"] {
                text = "[\(oneLine(kind))]"
            }

            columns = [stamp(item.fields["date"], timeZone), "chat: " + field(item, "chat", 60), "from: " + field(item, "from", 80), text]
        case .calendar:
            let start = item.fields["all_day"] == .flag(true) ? day(item.fields["start"], timeZone) + " all day" : stamp(item.fields["start"], timeZone)
            let location = field(item, "location", 80)

            columns = [start, field(item, "title", 160)] + (location.isEmpty ? [] : [location])
        case .reminders:
            var due = "no date"

            if case .date = item.fields["due"] {
                due = isMidnight(item.fields["due"], timeZone) ? day(item.fields["due"], timeZone) : stamp(item.fields["due"], timeZone)
            }

            if item.fields["overdue"] == .flag(true) {
                due = "OVERDUE " + due
            }

            columns = [due, field(item, "list", 60), field(item, "title", 160)]
        case .notes:
            columns = [stamp(item.fields["modified"], timeZone), field(item, "folder", 60), field(item, "title", 160), field(item, "excerpt", 200)]
        }

        return columns.joined(separator: " | ").trimmingCharacters(in: .whitespaces)
    }

    public static func block(_ dataset: Dataset, timeZone: TimeZone) -> String {
        if dataset.unavailable {
            return "\(dataset.kind.heading) (not available: Axel could not read this source. Do not say that it has no items.)"
        }

        return (["\(dataset.kind.heading) (\(dataset.items.count) items)"] + dataset.items.map { line($0, dataset.kind, timeZone) }).joined(separator: "\n")
    }
}
