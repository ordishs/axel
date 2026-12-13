import AppKit
import AxelKit
import XCTest

@MainActor
final class DockPresenceTests: XCTestCase {
    private func window(_ style: NSWindow.StyleMask, visible: Bool) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: style, backing: .buffered, defer: false)

        window.isReleasedWhenClosed = false

        if visible {
            window.orderFront(nil)
        }

        return window
    }

    func testAnOpenAppWindowKeepsAxelInTheDock() {
        let main = window([.titled, .closable], visible: true)

        defer { main.close() }

        XCTAssertEqual(DockPresence.policy(windows: [main], closing: nil), .regular)
    }

    func testNoWindowHidesAxelFromTheDockAndTheAppSwitcher() {
        XCTAssertEqual(DockPresence.policy(windows: [], closing: nil), .accessory)
    }

    func testAClosedWindowDoesNotCount() {
        let main = window([.titled, .closable], visible: true)

        main.close()

        XCTAssertEqual(DockPresence.policy(windows: [main], closing: nil), .accessory)
    }

    func testTheWindowThatClosesNowDoesNotCount() {
        let main = window([.titled, .closable], visible: true)

        defer { main.close() }

        XCTAssertEqual(DockPresence.policy(windows: [main], closing: main), .accessory)
    }

    func testASecondOpenWindowKeepsAxelInTheDockWhenOneCloses() {
        let first = window([.titled, .closable], visible: true)
        let second = window([.titled, .closable], visible: true)

        defer {
            first.close()
            second.close()
        }

        XCTAssertEqual(DockPresence.policy(windows: [first, second], closing: first), .regular)
    }

    func testAMenuBarWindowDoesNotCount() {
        let menu = window([.borderless], visible: true)

        defer { menu.close() }

        XCTAssertFalse(menu.canBecomeMain)
        XCTAssertEqual(DockPresence.policy(windows: [menu], closing: nil), .accessory)
    }

    func testCloseWindowsClosesEachAppWindowOnly() {
        let main = window([.titled, .closable], visible: true)
        let menu = window([.borderless], visible: true)

        defer { menu.close() }

        DockPresence.closeWindows([main, menu])

        XCTAssertFalse(main.isVisible)
        XCTAssertTrue(menu.isVisible)
    }
}
