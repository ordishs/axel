import AxelData
import Foundation

public enum RunState: String, Codable, Sendable {
    case completed, completedWithProblems, failed
}

public struct StepLog: Codable, Equatable, Sendable {
    public var kind: String
    public var name: String
    public var source: Source?
    public var missingPermission: Permission?
    public var itemCount: Int?
    public var seconds: Double
    public var problem: String?
    public var note: String?

    public init(kind: String, name: String, itemCount: Int? = nil, seconds: Double, problem: String? = nil, source: Source? = nil, missingPermission: Permission? = nil, note: String? = nil) {
        self.kind = kind
        self.name = name
        self.source = source
        self.missingPermission = missingPermission
        self.itemCount = itemCount
        self.seconds = seconds
        self.problem = problem
        self.note = note
    }
}

public struct RunOutcome: Codable, Equatable, Sendable {
    public var recipeName: String
    public var started: Date
    public var seconds: Double
    public var state: RunState
    public var text: String
    public var problems: [String]
    public var failure: String?
    public var steps: [StepLog]
    public var modelName: String

    public init(recipeName: String, started: Date, seconds: Double, state: RunState, text: String, problems: [String] = [], failure: String? = nil, steps: [StepLog] = [], modelName: String) {
        self.recipeName = recipeName
        self.started = started
        self.seconds = seconds
        self.state = state
        self.text = text
        self.problems = problems
        self.failure = failure
        self.steps = steps
        self.modelName = modelName
    }
}
