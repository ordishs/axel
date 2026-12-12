import AppKit
import AxelCore
import AxelKit
import SwiftUI

enum LaunchArguments {
    static func value(after flag: String) -> String? {
        let arguments = CommandLine.arguments

        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }

        return arguments[index + 1]
    }

    static var paths: AxelPaths {
        if let folder = value(after: "--support-dir") {
            return AxelPaths(root: URL(fileURLWithPath: folder, isDirectory: true))
        }

        return .standard
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct AxelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow

    private let paths = LaunchArguments.paths

    var body: some Scene {
        Window("Axel", id: "main") {
            MainWindow()
        }

        MenuBarExtra("Axel", systemImage: "a.circle") {
            Button("Open Axel") {
                openWindow(id: "main")
                NSApplication.shared.activate(ignoringOtherApps: true)
            }

            Divider()

            Button("Quit Axel") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
