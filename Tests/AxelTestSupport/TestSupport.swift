import Foundation

public enum TestFolders {
    public static func make() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("axel-tests-" + UUID().uuidString)

        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        return url
    }
}
