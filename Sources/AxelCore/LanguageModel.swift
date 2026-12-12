import Foundation

public struct ModelOptions: Sendable, Equatable {
    public var maxOutputTokens: Int

    public init(maxOutputTokens: Int = 4000) {
        self.maxOutputTokens = maxOutputTokens
    }
}

public struct ModelReply: Sendable, Equatable {
    public var text: String
    public var promptTokens: Int
    public var outputTokens: Int
    public var seconds: Double

    public init(text: String, promptTokens: Int, outputTokens: Int, seconds: Double) {
        self.text = text
        self.promptTokens = promptTokens
        self.outputTokens = outputTokens
        self.seconds = seconds
    }
}

public enum ModelError: Error, Equatable, Sendable {
    case noModel
    case notFound(String)
    case outOfMemory
    case unreachable(String)
    case server(String)
    case emptyReply
    case loadFailed(String)

    public var userMessage: String {
        switch self {
        case .noModel: return "No model is installed. Open Settings to download one."
        case .notFound(let name): return "The model \"\(name)\" is not on this Mac."
        case .outOfMemory: return "The model needs more memory than this Mac has free. Close other apps or choose a smaller model."
        case .unreachable(let host): return "Axel cannot reach the model server at \(host)."
        case .server(let message): return "The model server reported: \(message)"
        case .emptyReply: return "The model returned no text."
        case .loadFailed(let reason): return "Axel cannot run the model: \(reason)"
        }
    }
}

public protocol LanguageModel: Sendable {
    var name: String { get }
    var contextTokens: Int { get }

    func countTokens(_ text: String) async throws -> Int
    func respond(system: String, user: String, options: ModelOptions) async throws -> ModelReply
}

public protocol Clock: Sendable {
    var now: Date { get }
}

public struct SystemClock: Clock {
    public init() {}

    public var now: Date { Date() }
}
