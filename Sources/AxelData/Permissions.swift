import Contacts
import EventKit
import Foundation

public enum PermissionState: String, Sendable {
    case granted, denied, notAsked
}

public struct PermissionItem: Sendable, Equatable {
    public var permission: Permission
    public var state: PermissionState
    public var neededBy: [Source]
    public var settingsURL: URL

    public init(permission: Permission, state: PermissionState, neededBy: [Source], settingsURL: URL) {
        self.permission = permission
        self.state = state
        self.neededBy = neededBy
        self.settingsURL = settingsURL
    }
}

public extension Permission {
    var settingsURL: URL {
        let pane: String

        switch self {
        case .fullDiskAccess: pane = "Privacy_AllFiles"
        case .calendars: pane = "Privacy_Calendars"
        case .reminders: pane = "Privacy_Reminders"
        case .contacts: pane = "Privacy_Contacts"
        }

        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }
}

public extension Source {
    var permission: Permission {
        switch self {
        case .mail, .messages, .whatsapp, .notes: return .fullDiskAccess
        case .calendar: return .calendars
        case .reminders: return .reminders
        case .contacts: return .contacts
        }
    }
}

public struct PermissionProbes: Sendable {
    public var fileReadable: @Sendable (String) -> Bool
    public var calendars: @Sendable () -> PermissionState
    public var reminders: @Sendable () -> PermissionState
    public var contacts: @Sendable () -> PermissionState

    public init(
        fileReadable: @escaping @Sendable (String) -> Bool,
        calendars: @escaping @Sendable () -> PermissionState,
        reminders: @escaping @Sendable () -> PermissionState,
        contacts: @escaping @Sendable () -> PermissionState
    ) {
        self.fileReadable = fileReadable
        self.calendars = calendars
        self.reminders = reminders
        self.contacts = contacts
    }

    static func eventKit(_ type: EKEntityType) -> PermissionState {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    public static var live: PermissionProbes {
        PermissionProbes(
            fileReadable: { path in
                let descriptor = open(path, O_RDONLY)

                guard descriptor >= 0 else { return false }

                close(descriptor)

                return true
            },
            calendars: { eventKit(.event) },
            reminders: { eventKit(.reminder) },
            contacts: {
                switch CNContactStore.authorizationStatus(for: .contacts) {
                case .authorized: return .granted
                case .notDetermined: return .notAsked
                default: return .denied
                }
            }
        )
    }
}

public enum RunTimeAccess {
    public static func allows(_ status: EKAuthorizationStatus) -> Bool {
        status == .fullAccess
    }

    public static func allows(contacts status: CNAuthorizationStatus) -> Bool {
        status == .authorized
    }
}

public struct PermissionChecker: Sendable {
    public static let protectedFiles = [
        "/Library/Application Support/com.apple.TCC/TCC.db",
        NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
    ]

    public let enabled: Set<Source>
    public let probes: PermissionProbes

    public init(enabled: Set<Source>, probes: PermissionProbes = .live) {
        self.enabled = enabled
        self.probes = probes
    }

    public func state(of permission: Permission) -> PermissionState {
        switch permission {
        case .fullDiskAccess: return Self.protectedFiles.contains(where: probes.fileReadable) ? .granted : .denied
        case .calendars: return probes.calendars()
        case .reminders: return probes.reminders()
        case .contacts: return probes.contacts()
        }
    }

    public func check() -> [PermissionItem] {
        Permission.allCases.compactMap { permission in
            let neededBy = Source.allCases.filter { enabled.contains($0) && $0.permission == permission }

            guard !neededBy.isEmpty else { return nil }

            return PermissionItem(permission: permission, state: state(of: permission), neededBy: neededBy, settingsURL: permission.settingsURL)
        }
    }

    public func request(_ permission: Permission) async -> PermissionState {
        guard state(of: permission) == .notAsked else { return state(of: permission) }

        switch permission {
        case .fullDiskAccess:
            break
        case .calendars:
            _ = try? await EKEventStore().requestFullAccessToEvents()
        case .reminders:
            _ = try? await EKEventStore().requestFullAccessToReminders()
        case .contacts:
            _ = try? await CNContactStore().requestAccess(for: .contacts)
        }

        return state(of: permission)
    }
}
