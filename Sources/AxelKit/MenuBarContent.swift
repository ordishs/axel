import AppKit
import AxelCore
import SwiftUI

enum MenuBarIcon {
    static func image(unread: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let body = CGRect(x: 3.5, y: 1, width: 11, height: 8.5)
            let shackle = NSBezierPath()

            NSColor.black.set()
            shackle.move(to: CGPoint(x: 5.7, y: 9.5))
            shackle.line(to: CGPoint(x: 5.7, y: 11.2))
            shackle.appendArc(withCenter: CGPoint(x: 9, y: 11.2), radius: 3.3, startAngle: 180, endAngle: 0, clockwise: true)
            shackle.line(to: CGPoint(x: 12.3, y: 9.5))
            shackle.lineWidth = 1.6
            shackle.stroke()

            let base = NSFont.systemFont(ofSize: 7.5, weight: .heavy)
            let font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: 7.5) ?? base
            let letter = NSAttributedString(string: "A", attributes: [.font: font, .foregroundColor: NSColor.black])
            let size = letter.size()
            let origin = CGPoint(x: body.midX - size.width / 2, y: body.midY - size.height / 2 + 0.2)

            if unread {
                NSBezierPath(roundedRect: body, xRadius: 2.2, yRadius: 2.2).fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                letter.draw(at: origin)
                NSBezierPath(ovalIn: CGRect(x: 12.6, y: 12.6, width: 5.8, height: 5.8)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: CGRect(x: 13.5, y: 13.5, width: 4, height: 4)).fill()
            } else {
                let outline = NSBezierPath(roundedRect: body.insetBy(dx: 0.7, dy: 0.7), xRadius: 1.8, yRadius: 1.8)

                outline.lineWidth = 1.4
                outline.stroke()
                letter.draw(at: origin)
            }

            return true
        }

        image.isTemplate = true

        return image
    }
}

public struct MenuBarLabel: View {
    let model: AppModel

    @Environment(\.openWindow) private var openWindow

    public init(model: AppModel) {
        self.model = model
    }

    var icon: Image {
        if model.activeRecipeID != nil { return Image(systemName: "arrow.triangle.2.circlepath.circle") }

        return Image(nsImage: MenuBarIcon.image(unread: model.unreadCount > 0))
    }

    public var body: some View {
        icon
            .accessibilityLabel(model.unreadCount > 0 ? "Axel, \(model.unreadCount) unread results" : "Axel")
            .onChange(of: model.openRequests) {
                DockPresence.show()
                openWindow(id: "main")
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
    }
}

public struct MenuBarContent: View {
    let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        if let active = model.activeRecipeID, let name = model.recipes.first(where: { $0.id == active })?.recipe?.name {
            Text("Running \(name)…")

            Divider()
        }

        ForEach(model.results.prefix(5)) { result in
            Button("\(result.unread ? "● " : "")\(result.outcome.recipeName), \(Presentation.runTime(result.outcome.started, now: Date(), calendar: .current))") {
                model.requestOpen(resultID: result.id)
            }
        }

        if !model.results.isEmpty {
            Divider()
        }

        Menu("Run now") {
            ForEach(model.recipes.filter { $0.recipe != nil && $0.problems.isEmpty }) { file in
                Button(file.recipe?.name ?? file.id) {
                    Task { await model.runNow(file.id) }
                }
            }
        }
        .disabled(model.activeRecipeID != nil)

        Button("Open Axel") {
            model.requestOpen(resultID: nil)
        }

        Divider()

        Button("Quit Axel") {
            NSApplication.shared.terminate(nil)
        }
    }
}
