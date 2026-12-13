import Contacts
import Foundation

public protocol ContactsProviding: Sendable {
    func requestAccess() async throws -> Bool
    func all() throws -> [(name: String, handles: [String])]
}

public final class LiveContacts: ContactsProviding, @unchecked Sendable {
    private let store = CNContactStore()

    public init() {}

    public func requestAccess() async throws -> Bool {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized:
            return true
        case .notDetermined:
            return (try? await store.requestAccess(for: .contacts)) ?? false
        default:
            return false
        }
    }

    public func all() throws -> [(name: String, handles: [String])] {
        guard RunTimeAccess.allows(contacts: CNContactStore.authorizationStatus(for: .contacts)) else {
            throw DataError.permissionMissing(.contacts)
        }

        let keys: [CNKeyDescriptor] = [
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
        ]
        var out: [(name: String, handles: [String])] = []

        try store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
            let formatted = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
            let name = formatted.isEmpty ? contact.organizationName : formatted

            guard !name.isEmpty else { return }

            out.append((name: name, handles: contact.phoneNumbers.map { $0.value.stringValue } + contact.emailAddresses.map { $0.value as String }))
        }

        return out
    }
}

public final class ContactDirectory: @unchecked Sendable {
    private let provider: ContactsProviding
    private let lock = NSLock()
    private var cached: (at: Date, byKey: [String: String])?
    private var failed: (at: Date, error: Error)?

    public init(provider: ContactsProviding) {
        self.provider = provider
    }

    public static func handleKey(_ handle: String) -> String? {
        let text = handle.trimmingCharacters(in: .whitespacesAndNewlines)

        if text.contains("@") {
            return "e:" + text.lowercased()
        }

        guard !text.isEmpty, text.range(of: #"^[+0-9 ()\-.]+$"#, options: .regularExpression) != nil else { return nil }

        let digits = text.filter { $0.isASCII && $0.isNumber }

        guard digits.count >= 7 else { return nil }

        return "p:" + String(digits.suffix(9))
    }

    private func index(now: Date) throws -> [String: String] {
        if let cached = lock.withLock({ cached }), now.timeIntervalSince(cached.at) < 60 {
            return cached.byKey
        }

        if let failed = lock.withLock({ failed }), now.timeIntervalSince(failed.at) < 60 {
            throw failed.error
        }

        var byKey: [String: String] = [:]
        let people: [(name: String, handles: [String])]

        do {
            people = try provider.all()
        } catch {
            lock.withLock { failed = (now, error) }

            throw error
        }

        for person in people {
            for handle in person.handles {
                if let key = Self.handleKey(handle), byKey[key] == nil {
                    byKey[key] = person.name
                }
            }
        }

        lock.withLock {
            cached = (now, byKey)
            failed = nil
        }

        return byKey
    }

    public func displayName(forHandle handle: String) throws -> String? {
        guard let key = Self.handleKey(handle) else { return nil }

        return try index(now: Date())[key]
    }
}
