import AppKit
@testable import AxelKit
import XCTest

final class MenuBarIconTests: XCTestCase {
    private func coverage(_ image: NSImage) throws -> (opaque: Int, topRight: Int) {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 36, pixelsHigh: 36, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))

        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()

        var opaque = 0
        var topRight = 0

        for y in 0..<36 {
            for x in 0..<36 where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                opaque += 1

                if x >= 27, y <= 8 {
                    topRight += 1
                }
            }
        }

        return (opaque, topRight)
    }

    func testIconIsATemplateOfMenuBarSize() {
        let image = MenuBarIcon.image(unread: false)

        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
    }

    func testIdleIconIsAnOutlinedLockWithoutADot() throws {
        let idle = try coverage(MenuBarIcon.image(unread: false))

        XCTAssertGreaterThan(idle.opaque, 150)
        XCTAssertEqual(idle.topRight, 0)
    }

    func testUnreadIconIsAFilledLockWithADot() throws {
        let idle = try coverage(MenuBarIcon.image(unread: false))
        let unread = try coverage(MenuBarIcon.image(unread: true))

        XCTAssertGreaterThan(unread.opaque, idle.opaque + 80)
        XCTAssertGreaterThan(unread.topRight, 20)
    }
}
