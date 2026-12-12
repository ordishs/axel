import AxelData
import XCTest

final class PermissionsTests: XCTestCase {
    private func probes(disk: Bool = true, calendars: PermissionState = .granted, reminders: PermissionState = .granted, contacts: PermissionState = .granted) -> PermissionProbes {
        PermissionProbes(fileReadable: { _ in disk }, calendars: { calendars }, reminders: { reminders }, contacts: { contacts })
    }

    func testOnlyPermissionsOfEnabledSourcesAreListed() {
        let items = PermissionChecker(enabled: [.calendar], probes: probes()).check()

        XCTAssertEqual(items.map(\.permission), [.calendars])
        XCTAssertEqual(items[0].neededBy, [.calendar])
    }

    func testNoEnabledSourceListsNothing() {
        XCTAssertEqual(PermissionChecker(enabled: [], probes: probes()).check(), [])
    }

    func testFullDiskAccessListsEachSourceThatNeedsIt() {
        let items = PermissionChecker(enabled: [.mail, .notes], probes: probes()).check()

        XCTAssertEqual(items.map(\.permission), [.fullDiskAccess])
        XCTAssertEqual(items[0].neededBy, [.mail, .notes])
    }

    func testAllSourcesListFourPermissionsInFixedOrder() {
        let items = PermissionChecker(enabled: Set(Source.allCases), probes: probes()).check()

        XCTAssertEqual(items.map(\.permission), [.fullDiskAccess, .calendars, .reminders, .contacts])
        XCTAssertEqual(items[0].neededBy, [.mail, .messages, .whatsapp, .notes])
    }

    func testStatesComeFromProbes() {
        let items = PermissionChecker(enabled: Set(Source.allCases), probes: probes(disk: false, calendars: .denied, reminders: .notAsked, contacts: .granted)).check()

        XCTAssertEqual(items.map(\.state), [.denied, .denied, .notAsked, .granted])
    }

    func testFullDiskAccessProbesTheSystemFileThatEachMacHas() {
        XCTAssertTrue(PermissionChecker.protectedFiles.contains("/Library/Application Support/com.apple.TCC/TCC.db"))
        XCTAssertTrue(PermissionChecker.protectedFiles.contains(NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"))
    }

    func testFullDiskAccessIsGrantedWhenOneProtectedFileOpens() {
        for readable in PermissionChecker.protectedFiles {
            var custom = probes()

            custom.fileReadable = { $0 == readable }

            XCTAssertEqual(PermissionChecker(enabled: [.mail], probes: custom).state(of: .fullDiskAccess), .granted, readable)
        }
    }

    func testFullDiskAccessIsDeniedWhenNoProtectedFileOpens() {
        final class Seen: @unchecked Sendable { var paths: [String] = [] }

        let seen = Seen()
        var custom = probes()

        custom.fileReadable = { seen.paths.append($0); return false }

        XCTAssertEqual(PermissionChecker(enabled: [.mail], probes: custom).state(of: .fullDiskAccess), .denied)
        XCTAssertEqual(seen.paths, PermissionChecker.protectedFiles)
    }

    func testRequestOfFullDiskAccessReturnsThePresentState() async {
        let denied = await PermissionChecker(enabled: [.mail], probes: probes(disk: false)).request(.fullDiskAccess)
        let granted = await PermissionChecker(enabled: [.mail], probes: probes(disk: true)).request(.fullDiskAccess)

        XCTAssertEqual(denied, .denied)
        XCTAssertEqual(granted, .granted)
    }

    func testSettingsURLPerPermission() {
        let items = PermissionChecker(enabled: Set(Source.allCases), probes: probes()).check()

        XCTAssertEqual(items.map(\.settingsURL.absoluteString), [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts",
        ])
    }
}

final class RunTimeAccessTests: XCTestCase {
    func testOnlyFullAccessAllowsAReadAndNothingAsksThePerson() {
        XCTAssertTrue(RunTimeAccess.allows(.fullAccess))
        XCTAssertFalse(RunTimeAccess.allows(.notDetermined))
        XCTAssertFalse(RunTimeAccess.allows(.denied))
        XCTAssertFalse(RunTimeAccess.allows(.restricted))
        XCTAssertFalse(RunTimeAccess.allows(.writeOnly))
    }

    func testContactsNeedAuthorizedStatus() {
        XCTAssertTrue(RunTimeAccess.allows(contacts: .authorized))
        XCTAssertFalse(RunTimeAccess.allows(contacts: .notDetermined))
        XCTAssertFalse(RunTimeAccess.allows(contacts: .denied))
        XCTAssertFalse(RunTimeAccess.allows(contacts: .restricted))
    }
}
