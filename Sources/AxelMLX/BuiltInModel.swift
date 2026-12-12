import AxelCore
import Foundation
import HuggingFace
import MLX
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers

public actor BuiltInModel: AxelCore.LanguageModel {
    public nonisolated let name: String
    public nonisolated let contextTokens: Int

    private let folder: URL
    private let profile: ModelProfile
    private let idleUnloadSeconds: Int
    private var container: ModelContainer?
    private var loading: Task<ModelContainer, Error>?
    private var activeCalls = 0
    private var idleTask: Task<Void, Never>?

    public init(folder: URL, profile: ModelProfile, idleUnloadSeconds: Int) {
        self.folder = folder
        self.profile = profile
        self.idleUnloadSeconds = idleUnloadSeconds
        name = folder.lastPathComponent
        contextTokens = profile.contextTokens
    }

    public static func supports(modelType: String) async -> Bool {
        guard !modelType.isEmpty else { return false }

        return await LLMModelFactory.shared.typeRegistry.contains(modelType)
    }

    public var isLoaded: Bool { container != nil }

    public func unload() {
        guard activeCalls == 0 else { return }

        idleTask?.cancel()
        idleTask = nil
        container = nil
        MLX.Memory.clearCache()
    }

    static func weightBytes(_ folder: URL) -> Int64 {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []

        return names.filter { $0.hasSuffix(".safetensors") }.reduce(0) { total, name in
            let file = folder.appendingPathComponent(name).resolvingSymlinksInPath()

            return total + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    static func translate(_ error: Error) -> ModelError {
        if let known = error as? ModelError { return known }

        let text = String(describing: error)

        if text.localizedCaseInsensitiveContains("memory") {
            return .outOfMemory
        }

        return .loadFailed(String(text.prefix(300)))
    }

    private func loaded() async throws -> ModelContainer {
        if let container { return container }

        if let loading {
            return try await loading.value
        }

        let folder = folder.resolvingSymlinksInPath()

        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("config.json").path) else {
            throw ModelError.notFound(name)
        }

        guard Self.weightBytes(folder) < Int64(ProcessInfo.processInfo.physicalMemory) * 3 / 4 else {
            throw ModelError.outOfMemory
        }

        let task = Task { try await loadModelContainer(from: folder, using: #huggingFaceTokenizerLoader()) }

        loading = task

        defer { loading = nil }

        do {
            let container = try await task.value

            self.container = container

            return container
        } catch {
            throw Self.translate(error)
        }
    }

    private func begin() {
        activeCalls += 1
        idleTask?.cancel()
        idleTask = nil
    }

    private func end() {
        activeCalls -= 1

        guard activeCalls == 0 else { return }

        let seconds = UInt64(max(0, idleUnloadSeconds))

        idleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)

            guard !Task.isCancelled else { return }

            await self?.unload()
        }
    }

    public func countTokens(_ text: String) async throws -> Int {
        begin()

        defer { end() }

        return try await loaded().encode(text).count
    }

    public func respond(system: String, user: String, options: ModelOptions) async throws -> ModelReply {
        begin()

        defer { end() }

        let container = try await loaded()
        let session = ChatSession(
            container,
            instructions: system,
            generateParameters: GenerateParameters(maxTokens: min(options.maxOutputTokens, profile.maxOutputTokens), temperature: Float(profile.temperature)),
            additionalContext: ["enable_thinking": profile.thinking]
        )
        let began = Date()
        var answer = ""
        var promptTokens = 0
        var outputTokens = 0

        do {
            for try await event in session.streamDetails(to: user) {
                switch event {
                case .chunk(let text):
                    answer += text
                case .info(let info):
                    promptTokens = info.promptTokenCount
                    outputTokens = info.generationTokenCount
                default:
                    break
                }
            }
        } catch {
            throw Self.translate(error)
        }

        return ModelReply(text: try ReplyCleaner.clean(answer), promptTokens: promptTokens, outputTokens: outputTokens, seconds: Date().timeIntervalSince(began))
    }
}
