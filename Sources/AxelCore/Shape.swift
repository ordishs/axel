import Foundation

public struct ShapeError: Error, Equatable, Sendable {
    public var message: String

    public init(message: String) {
        self.message = message
    }
}

public enum Shape {
    static func matches(_ item: Item, _ condition: Condition) -> Bool {
        let value = item.fields[condition.field] ?? .none

        func text(_ test: (String) -> Bool) -> Bool? {
            if case .text(let found) = value { return test(found.lowercased()) }

            return nil
        }

        switch condition.test {
        case .equals(let wanted): return text { $0 == wanted.lowercased() } ?? false
        case .contains(let wanted): return text { $0.contains(wanted.lowercased()) } ?? false
        case .notContains(let wanted): return !(text { $0.contains(wanted.lowercased()) } ?? false)
        case .startsWith(let wanted): return text { $0.hasPrefix(wanted.lowercased()) } ?? false
        case .notStartsWith(let wanted): return !(text { $0.hasPrefix(wanted.lowercased()) } ?? false)
        case .isTrue: return value == .flag(true)
        case .isFalse: return value == .flag(false)
        }
    }

    static func check(_ field: String, in dataset: Dataset) throws -> FieldType {
        guard let type = dataset.kind.type(of: field) else {
            throw ShapeError(message: "The \(dataset.kind.rawValue) data has no field \"\(field)\".")
        }

        return type
    }

    public static func apply(_ action: ShapeAction, to dataset: Dataset) throws -> Dataset {
        switch action {
        case .filter(let conditions):
            for condition in conditions {
                _ = try check(condition.field, in: dataset)
            }

            return Dataset(kind: dataset.kind, items: dataset.items.filter { item in
                conditions.allSatisfy { matches(item, $0) }
            }, unavailable: dataset.unavailable)
        case .limit(let count):
            return Dataset(kind: dataset.kind, items: Array(dataset.items.prefix(max(0, count))), unavailable: dataset.unavailable)
        case .trim(let field, let chars):
            guard try check(field, in: dataset) == .text else {
                throw ShapeError(message: "The field \"\(field)\" of the \(dataset.kind.rawValue) data is not text.")
            }

            return Dataset(kind: dataset.kind, items: dataset.items.map { item in
                guard case .text(let value) = item.fields[field] else { return item }

                var changed = item

                changed.fields[field] = .text(TextBlocks.cut(value, to: chars))

                return changed
            }, unavailable: dataset.unavailable)
        }
    }
}
