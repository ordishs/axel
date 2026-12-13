import Foundation

public enum PrivacyState: Equatable, Sendable {
    case local
    case remote(host: String)

    public static func host(ofAddress address: String) -> String? {
        guard let components = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }

        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }

        guard var host = components.host?.lowercased(), !host.isEmpty else { return nil }

        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }

        return host.isEmpty ? nil : host
    }

    public static func isLoopback(_ host: String) -> Bool {
        if host == "localhost" || host == "::1" { return true }

        let parts = host.split(separator: ".", omittingEmptySubsequences: false)

        guard parts.count == 4 else { return false }

        let numbers = parts.map { part -> Int? in
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part), value <= 255 else { return nil }

            return value
        }

        return numbers.allSatisfy { $0 != nil } && numbers[0] == 127
    }

    public static func of(_ choice: ModelChoice) -> PrivacyState {
        switch choice {
        case .builtIn:
            return .local
        case .external(let config):
            guard let host = host(ofAddress: config.address) else {
                return .remote(host: config.address)
            }

            return isLoopback(host) ? .local : .remote(host: host)
        }
    }

    public var text: String {
        switch self {
        case .local: return "Nothing leaves this Mac"
        case .remote(let host): return "Your data goes to \(host)"
        }
    }

    public static let mcpText = "Other apps on this Mac can read your data through Axel"

    public func notice(mcpOn: Bool) -> (text: String, warning: Bool) {
        guard mcpOn else { return (text, self != .local) }

        return (self == .local ? Self.mcpText : text + ". " + Self.mcpText, true)
    }
}
