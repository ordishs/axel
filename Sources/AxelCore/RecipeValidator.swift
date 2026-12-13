import AxelData
import Foundation

public enum RecipeValidator {
    enum Output {
        case data(DatasetKind?)
        case text
    }

    public static func problems(_ recipe: Recipe, enabled: Set<Source>) -> [RecipeProblem] {
        guard !recipe.steps.isEmpty else {
            return [RecipeProblem(step: nil, message: "The recipe has no steps.")]
        }

        var problems: [RecipeProblem] = []
        var defined: [String: Output] = [:]
        let last = recipe.steps.count - 1
        var shows = 0

        func undefined(_ name: String) -> String {
            "\"\(name)\" is not the output of an earlier step."
        }

        func needsData(_ name: String, _ index: Int) {
            switch defined[name] {
            case .data:
                break
            case .text:
                problems.append(RecipeProblem(step: index, message: "\"\(name)\" is text from an ask step. This step needs data from a read step."))
            case nil:
                problems.append(RecipeProblem(step: index, message: undefined(name)))
            }
        }

        func define(_ name: String, _ output: Output, _ index: Int, reuse: String? = nil) {
            if defined[name] != nil, name != reuse {
                problems.append(RecipeProblem(step: index, message: "The name \"\(name)\" is already in use."))

                return
            }

            defined[name] = output
        }

        for (index, step) in recipe.steps.enumerated() {
            switch step {
            case .read(let action, let name):
                if !enabled.contains(action.source) {
                    problems.append(RecipeProblem(step: index, message: "Turn on \(action.source.displayName) in Settings to use this step."))
                }

                let kind = RecipeRunner.kind(of: action)

                if let from = action.from {
                    needsData(from, index)

                    if case .data(let found?) = defined[from], found != kind {
                        problems.append(RecipeProblem(step: index, message: "A \(action.name) step needs \(kind.rawValue) from an earlier step. \"\(from)\" is \(found.rawValue) data."))
                    }
                }

                define(name, .data(kind), index)
            case .shape(_, let from, let name):
                var kind: DatasetKind?

                if case .data(let found) = defined[from] {
                    kind = found
                }

                needsData(from, index)
                define(name, .data(kind), index, reuse: from)
            case .ask(_, let with, let name):
                if with.isEmpty {
                    problems.append(RecipeProblem(step: index, message: "An ask step needs data. Add one name or more to \"with\"."))
                }

                with.forEach { needsData($0, index) }
                define(name, .text, index)
            case .show(let name):
                shows += 1

                if index != last {
                    problems.append(RecipeProblem(step: index, message: "A recipe has only one show step, and it is the last step."))

                    continue
                }

                switch defined[name] {
                case .text:
                    break
                case .data:
                    problems.append(RecipeProblem(step: index, message: "A show step needs the output of an ask step. \"\(name)\" is data."))
                case nil:
                    problems.append(RecipeProblem(step: index, message: undefined(name)))
                }
            }
        }

        if shows == 0 {
            problems.append(RecipeProblem(step: nil, message: "The recipe needs one show step, and it is the last step."))
        }

        return problems
    }
}
