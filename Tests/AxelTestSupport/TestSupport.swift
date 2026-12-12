import Foundation

public enum TestFolders {
    static let root: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("axel-tests-" + UUID().uuidString)

        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        atexit {
            try? FileManager.default.removeItem(at: TestFolders.root)
        }

        return url
    }()

    public static func make() -> URL {
        let url = root.appendingPathComponent(UUID().uuidString)

        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        return url
    }
}
