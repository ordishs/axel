import AppKit

@MainActor
public enum DockPresence {
    public static func policy(windows: [NSWindow], closing: NSWindow?) -> NSApplication.ActivationPolicy {
        windows.contains { $0 !== closing && $0.isVisible && $0.canBecomeMain } ? .regular : .accessory
    }

    public static func closeWindows(_ windows: [NSWindow]) {
        for window in windows where window.isVisible && window.canBecomeMain {
            window.close()
        }
    }

    public static func update(closing: NSWindow? = nil) {
        let wanted = policy(windows: NSApp.windows, closing: closing)

        guard NSApp.activationPolicy() != wanted else { return }

        NSApp.setActivationPolicy(wanted)
    }

    public static func show() {
        guard NSApp.activationPolicy() != .regular else { return }

        NSApp.setActivationPolicy(.regular)
    }
}
