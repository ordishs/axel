import AxelCore
import XCTest

final class PathsTests: XCTestCase {
    func testEnsureCreatesPrivateFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = AxelPaths(root: root)

        try paths.ensure()

        for folder in [paths.recipes, paths.results, paths.models] {
            let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int

            XCTAssertEqual(mode, 0o700)
        }

        XCTAssertEqual(paths.recipes.lastPathComponent, "Recipes")
        XCTAssertEqual(paths.settingsFile.lastPathComponent, "settings.json")
        XCTAssertEqual(paths.scheduleFile.lastPathComponent, "schedule.json")
    }

    func testStandardRootIsApplicationSupportAxel() {
        XCTAssertTrue(AxelPaths.standard.root.path.hasSuffix("Library/Application Support/Axel"))
    }
}
