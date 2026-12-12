import Foundation

public struct ExternalModel: LanguageModel {
    public let config: ExternalConfig
    let key: String?
    let session: URLSession
    let timeout: TimeInterval

    public init(config: ExternalConfig, key: String?, session: URLSession = .shared, timeout: TimeInterval = 600) {
        self.config = config
        self.key = key
        self.session = session
        self.timeout = timeout
    }

    public var name: String { config.model }
    public var contextTokens: Int { config.contextTokens }

    var host: String {
        PrivacyState.host(ofAddress: config.address) ?? config.address
    }

    public func countTokens(_ text: String) async throws -> Int {
        (text.count + 2) / 3
    }

    static func errorMessage(_ object: Any?) -> String? {
        guard let dictionary = object as? [String: Any], let error = dictionary["error"] else { return nil }

        if let text = error as? String { return text }

        return (error as? [String: Any])?["message"] as? String
    }

    public func respond(system: String, user: String, options: ModelOptions) async throws -> ModelReply {
        var address = config.address.trimmingCharacters(in: .whitespacesAndNewlines)

        if address.hasSuffix("/") {
            address.removeLast()
        }

        guard PrivacyState.host(ofAddress: address) != nil, let url = URL(string: address + "/chat/completions") else {
            throw ModelError.unreachable(config.address)
        }

        var request = URLRequest(url: url, timeoutInterval: timeout)

        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let key, !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": config.model,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
            "max_tokens": options.maxOutputTokens,
            "temperature": 0.6,
            "stream": false,
        ] as [String: Any])

        let began = Date()
        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cannotConnectToHost, .cannotFindHost, .timedOut, .dnsLookupFailed, .networkConnectionLost, .notConnectedToInternet:
                throw ModelError.unreachable(host)
            default:
                throw ModelError.server(error.localizedDescription)
            }
        }

        let object = try? JSONSerialization.jsonObject(with: data)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        guard (200..<300).contains(status) else {
            let detail = Self.errorMessage(object) ?? String(String(decoding: data, as: UTF8.self).prefix(200))

            throw ModelError.server("HTTP \(status): \(detail)")
        }

        if let message = Self.errorMessage(object) {
            throw ModelError.server(message)
        }

        guard let dictionary = object as? [String: Any], let choices = dictionary["choices"] as? [[String: Any]], let first = choices.first else {
            throw ModelError.server("The reply has no choices.")
        }

        let content = (first["message"] as? [String: Any])?["content"] as? String ?? ""
        let text = try ReplyCleaner.clean(content)
        let usage = dictionary["usage"] as? [String: Any]

        return ModelReply(
            text: text,
            promptTokens: usage?["prompt_tokens"] as? Int ?? (system.count + user.count + 2) / 3,
            outputTokens: usage?["completion_tokens"] as? Int ?? (text.count + 2) / 3,
            seconds: Date().timeIntervalSince(began)
        )
    }

    public func test() async throws -> String {
        try await respond(system: "Follow the instruction of the user.", user: "Reply with the single word: ready", options: ModelOptions(maxOutputTokens: 200)).text
    }
}
