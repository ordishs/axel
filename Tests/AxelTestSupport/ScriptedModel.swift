import AxelCore
import Foundation

public final class ScriptedModel: LanguageModel, @unchecked Sendable {
    public let name: String
    public let contextTokens: Int

    private let lock = NSLock()
    private var replies: [Result<String, ModelError>]
    private var recorded: [(system: String, user: String)] = []

    public init(replies: [Result<String, ModelError>], contextTokens: Int = 32_000, name: String = "scripted") {
        self.replies = replies
        self.contextTokens = contextTokens
        self.name = name
    }

    public var calls: [(system: String, user: String)] {
        lock.withLock { recorded }
    }

    public func countTokens(_ text: String) async throws -> Int {
        (text.count + 2) / 3
    }

    public func respond(system: String, user: String, options: ModelOptions) async throws -> ModelReply {
        let next: Result<String, ModelError> = lock.withLock {
            recorded.append((system, user))

            return replies.isEmpty ? .failure(.server("the scripted model has no reply left")) : replies.removeFirst()
        }
        let text = try next.get()

        return ModelReply(text: text, promptTokens: (system.count + user.count + 2) / 3, outputTokens: (text.count + 2) / 3, seconds: 0.01)
    }
}
