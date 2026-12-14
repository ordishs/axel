import AxelCore
import AxelTestSupport
import XCTest

final class ModelCatalogTests: XCTestCase {
    private func found(_ name: String, _ support: ModelSupport) -> FoundModel {
        FoundModel(id: name, url: URL(fileURLWithPath: "/m/\(name)"), name: name, modelType: "qwen3_5", sizeBytes: 1, support: support, writable: true)
    }

    func testPreferredModelFollowsMemoryAndIgnoresUntestedModels() {
        let models = [
            found("Aardvark-Untested", .notTested),
            found("Broken", .notSupported(reason: "x")),
            found("Qwen3.5-9B-MLX-4bit", .tested),
            found("Qwen3.6-35B-A3B-4bit", .tested),
        ]

        XCTAssertEqual(ModelCatalog.preferred(models, memoryGB: 16)?.name, "Qwen3.5-9B-MLX-4bit")
        XCTAssertEqual(ModelCatalog.preferred(models, memoryGB: 32)?.name, "Qwen3.5-9B-MLX-4bit")
        XCTAssertEqual(ModelCatalog.preferred(models, memoryGB: 128)?.name, "Qwen3.6-35B-A3B-4bit")
        XCTAssertEqual(ModelCatalog.preferred(models, memoryGB: 8)?.name, "Qwen3.5-9B-MLX-4bit")
        XCTAssertEqual(ModelCatalog.preferred([models[3]], memoryGB: 16)?.name, "Qwen3.6-35B-A3B-4bit")
        XCTAssertNil(ModelCatalog.preferred([models[0], models[1]], memoryGB: 128))
        XCTAssertNil(ModelCatalog.preferred([], memoryGB: 128))
    }

    func testRecommendedByMemory() {
        XCTAssertNil(ModelCatalog.recommended(memoryGB: 8))
        XCTAssertNil(ModelCatalog.recommended(memoryGB: 15))
        XCTAssertEqual(ModelCatalog.recommended(memoryGB: 16)?.repo, "mlx-community/Qwen3.5-9B-MLX-4bit")
        XCTAssertEqual(ModelCatalog.recommended(memoryGB: 24)?.repo, "mlx-community/Qwen3.5-9B-MLX-4bit")
        XCTAssertEqual(ModelCatalog.recommended(memoryGB: 48)?.repo, "mlx-community/Qwen3.6-35B-A3B-4bit")
        XCTAssertEqual(ModelCatalog.recommended(memoryGB: 128)?.repo, "mlx-community/Qwen3.6-35B-A3B-4bit")
    }

    func testProfileByFolderName() {
        XCTAssertEqual(ModelCatalog.profile(forFolderName: "Qwen3.5-9B-MLX-4bit"), ModelProfile(thinking: false, temperature: 0.6, maxOutputTokens: 4000, contextTokens: 24000))
        XCTAssertEqual(ModelCatalog.profile(forFolderName: "Qwen3.6-35B-A3B-4bit")?.contextTokens, 64000)
        XCTAssertNil(ModelCatalog.profile(forFolderName: "Something-else"))
        XCTAssertEqual(ModelProfile.untested, ModelProfile(thinking: false, temperature: 0.6, maxOutputTokens: 4000, contextTokens: 16000))
        XCTAssertEqual(ModelCatalog.entries.map(\.folderName), ["Qwen3.5-9B-MLX-4bit", "Qwen3.6-35B-A3B-4bit"])
        XCTAssertEqual(ModelCatalog.entries.map(\.sizeGB), [6.0, 20.4])
    }
}

final class ModelFolderScannerTests: XCTestCase {
    private let scanner = ModelFolderScanner(supportsType: { $0.hasPrefix("qwen") })

    private func model(_ folder: URL, type: String = "qwen3_5", weights: [String: Int] = ["model.safetensors": 1000], extra: [String] = []) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"model_type\": \"\(type)\"}".utf8).write(to: folder.appendingPathComponent("config.json"))

        for (name, size) in weights {
            try Data(count: size).write(to: folder.appendingPathComponent(name))
        }

        for name in extra {
            let url = folder.appendingPathComponent(name)

            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
    }

    func testFindsModelAtRootAndOneLevelBelow() async throws {
        let own = TestFolders.make()
        let user = TestFolders.make()

        try model(own.appendingPathComponent("Alpha"))
        try model(user.appendingPathComponent("mlx-community/Beta"))
        try model(user.appendingPathComponent("a/b/TooDeep"))

        let found = await scanner.scan(ownFolder: own, userFolders: [user])

        XCTAssertEqual(found.map(\.name), ["Alpha", "Beta"])
        XCTAssertEqual(found.map(\.modelType), ["qwen3_5", "qwen3_5"])
        XCTAssertEqual(found[1].url.lastPathComponent, "Beta")
        XCTAssertEqual(Set(found.map(\.id)).count, 2)
    }

    func testAModelFolderAddedDirectlyIsFound() async throws {
        let user = TestFolders.make().appendingPathComponent("Direct")

        try model(user)

        let found = await scanner.scan(ownFolder: TestFolders.make(), userFolders: [user, user])

        XCTAssertEqual(found.map(\.name), ["Direct"])
    }

    func testFollowsSymbolicLinks() async throws {
        let real = TestFolders.make().appendingPathComponent("Real")
        let user = TestFolders.make()

        try model(real)
        try FileManager.default.createSymbolicLink(at: user.appendingPathComponent("Linked"), withDestinationURL: real)

        let found = await scanner.scan(ownFolder: TestFolders.make(), userFolders: [user])

        XCTAssertEqual(found.map(\.name), ["Linked"])
        XCTAssertEqual(found.first?.sizeBytes, 1000 + 25)
    }

    func testSupportStates() async throws {
        let own = TestFolders.make()

        try model(own.appendingPathComponent("Qwen3.5-9B-MLX-4bit"))
        try model(own.appendingPathComponent("Other-Qwen"))
        try model(own.appendingPathComponent("Inkling-2-Mini"), type: "inkling2_loop")

        let found = await scanner.scan(ownFolder: own, userFolders: [])

        XCTAssertEqual(found.map(\.name), ["Inkling-2-Mini", "Other-Qwen", "Qwen3.5-9B-MLX-4bit"])
        XCTAssertEqual(found.map(\.support), [.notSupported(reason: "Axel cannot run models of the type \"inkling2_loop\"."), .notTested, .tested])
    }

    func testSkipsFolderWithIncompleteDownload() async throws {
        let own = TestFolders.make()

        try model(own.appendingPathComponent("A"), extra: [".cache/huggingface/download/x.incomplete"])
        try model(own.appendingPathComponent("B"), extra: ["model-2.safetensors.partial"])
        try model(own.appendingPathComponent("C"))

        let found = await scanner.scan(ownFolder: own, userFolders: [])

        XCTAssertEqual(found.map(\.name), ["C"])
    }

    func testSkipsFolderWithoutWeights() async throws {
        let own = TestFolders.make()

        try model(own.appendingPathComponent("NoWeights"), weights: [:])
        try FileManager.default.createDirectory(at: own.appendingPathComponent("NoConfig"), withIntermediateDirectories: true)
        try Data(count: 10).write(to: own.appendingPathComponent("NoConfig/model.safetensors"))
        try model(own.appendingPathComponent("BadConfig"))
        try Data("not json".utf8).write(to: own.appendingPathComponent("BadConfig/config.json"))

        let found = await scanner.scan(ownFolder: own, userFolders: [])

        XCTAssertEqual(found, [])
    }

    func testWritableOnlyInOwnFolder() async throws {
        let own = TestFolders.make()
        let user = TestFolders.make()

        try model(own.appendingPathComponent("Mine"))
        try model(user.appendingPathComponent("Theirs"))

        let found = await scanner.scan(ownFolder: own, userFolders: [user])

        XCTAssertEqual(found.map(\.writable), [true, false])
    }

    func testMissingUserFolderIsSkippedNotFatal() async throws {
        let own = TestFolders.make()

        try model(own.appendingPathComponent("Mine"))

        let found = await scanner.scan(ownFolder: own, userFolders: [URL(fileURLWithPath: "/Volumes/Unplugged-\(UUID().uuidString)/models")])

        XCTAssertEqual(found.map(\.name), ["Mine"])
    }

    func testSizeIsSumOfFiles() async throws {
        let own = TestFolders.make()

        try model(own.appendingPathComponent("M"), weights: ["model-1.safetensors": 3000, "model-2.safetensors": 4000], extra: ["tokenizer.json"])

        let found = await scanner.scan(ownFolder: own, userFolders: [])

        XCTAssertEqual(found.first?.sizeBytes, 3000 + 4000 + 25 + 1)
    }
}

final class ModelDownloaderTests: XCTestCase {
    final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [DownloadProgress] = []

        var all: [DownloadProgress] { lock.withLock { seen } }

        func add(_ progress: DownloadProgress) {
            lock.withLock { seen.append(progress) }
        }
    }

    private static func bytes(_ count: Int, seed: UInt8) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) })
    }

    private let files: [String: Data] = [
        "config.json": Data("{\"model_type\": \"qwen3_5\"}".utf8),
        "model.safetensors": ModelDownloaderTests.bytes(300_000, seed: 7),
        "nested/dir/tokenizer.json": ModelDownloaderTests.bytes(5000, seed: 3),
    ]

    private func server(listedSizes: [String: Int] = [:], truncate: [String: Int] = [:], extraPaths: [String] = []) throws -> LocalHTTPServer {
        let files = files
        let server = try LocalHTTPServer { request in
            if request.path == "/api/models/org/repo/tree/main?recursive=true" {
                var entries = files.keys.sorted().map { "{\"type\":\"file\",\"path\":\"\($0)\",\"size\":\(listedSizes[$0] ?? files[$0]!.count)}" }

                entries.append("{\"type\":\"directory\",\"path\":\"nested\",\"size\":0}")
                entries += extraPaths.map { "{\"type\":\"file\",\"path\":\"\($0)\",\"size\":1}" }

                return .json("[" + entries.joined(separator: ",") + "]")
            }

            let prefix = "/org/repo/resolve/main/"

            guard request.path.hasPrefix(prefix), let data = files[String(request.path.dropFirst(prefix.count))] else {
                return .json("{\"error\":\"Repository not found\"}", status: 404)
            }

            let name = String(request.path.dropFirst(prefix.count))
            var body = data
            var status = 200

            if let range = request.header("Range"), range.hasPrefix("bytes="), let start = Int(range.dropFirst(6).dropLast()) {
                body = data.dropFirst(start)
                status = 206
            }

            return LocalHTTPServer.Response(status: status, body: Data(body), truncateAfterBytes: truncate[name])
        }

        addTeardownBlock { server.stop() }

        return server
    }

    private func download(_ server: LocalHTTPServer, to folder: URL, repo: String = "org/repo", progress: Progress = Progress()) async throws {
        try await ModelDownloader(baseURL: server.baseURL).download(repo: repo, to: folder, progress: { progress.add($0) })
    }

    private func error(_ work: () async throws -> Void) async -> DownloadError? {
        do {
            try await work()

            return nil
        } catch {
            return error as? DownloadError
        }
    }

    func testDownloadsAllFilesWithExactBytes() async throws {
        let server = try server()
        let folder = TestFolders.make().appendingPathComponent("Model")

        try await download(server, to: folder)

        for (path, data) in files {
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(path)), data, path)
        }

        let names = try FileManager.default.subpathsOfDirectory(atPath: folder.path)

        XCTAssertFalse(names.contains { $0.hasSuffix(".partial") })
        XCTAssertNil(server.requests.first { $0.header("Authorization") != nil })
    }

    func testProgressEndsAtTotal() async throws {
        let progress = Progress()
        let total = Int64(files.values.map(\.count).reduce(0, +))

        try await download(try server(), to: TestFolders.make(), progress: progress)

        XCTAssertEqual(progress.all.last, DownloadProgress(doneBytes: total, totalBytes: total))
        XCTAssertEqual(progress.all.first?.totalBytes, total)
        XCTAssertEqual(progress.all.map(\.doneBytes), progress.all.map(\.doneBytes).sorted())
    }

    func testResumeSendsRangeAndCompletesFile() async throws {
        let server = try server()
        let folder = TestFolders.make()

        try files["model.safetensors"]!.prefix(100).write(to: folder.appendingPathComponent("model.safetensors.partial"))
        try await download(server, to: folder)

        let request = try XCTUnwrap(server.requests.first { $0.path.hasSuffix("model.safetensors") })

        XCTAssertEqual(request.header("Range"), "bytes=100-")
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("model.safetensors")), files["model.safetensors"])
    }

    func testCompleteFilesAreNotRequestedAgain() async throws {
        let server = try server()
        let folder = TestFolders.make()

        try await download(server, to: folder)

        let first = server.requests.count

        try await download(server, to: folder)

        XCTAssertEqual(first, 4)
        XCTAssertEqual(server.requests.count, 5)
        XCTAssertEqual(server.requests.last?.path, "/api/models/org/repo/tree/main?recursive=true")
    }

    func testTruncatedTransferLeavesPartialAndThrowsNetwork() async throws {
        let folder = TestFolders.make()
        let broken = try server(truncate: ["model.safetensors": 1000])
        let found = await error { try await self.download(broken, to: folder) }

        guard case .network = found else { return XCTFail("\(String(describing: found))") }

        let partial = folder.appendingPathComponent("model.safetensors.partial")
        let kept = try Data(contentsOf: partial)

        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("model.safetensors").path))
        XCTAssertEqual(kept, files["model.safetensors"]!.prefix(kept.count))
        XCTAssertLessThanOrEqual(kept.count, 1000)

        let good = try server()

        try await download(good, to: folder)

        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("model.safetensors")), files["model.safetensors"])
    }

    func testUnknownRepoIsNotFound() async throws {
        let server = try server()
        let found = await error { try await self.download(server, to: TestFolders.make(), repo: "org/missing") }

        XCTAssertEqual(found, .notFound("org/missing"))
    }

    func testSizeMismatchIsDetected() async throws {
        let folder = TestFolders.make()
        let server = try server(listedSizes: ["nested/dir/tokenizer.json": 6000])
        let found = await error { try await self.download(server, to: folder) }

        XCTAssertEqual(found, .sizeMismatch(file: "nested/dir/tokenizer.json"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("nested/dir/tokenizer.json").path))
    }

    func testNestedPathsCreateFolders() async throws {
        let folder = TestFolders.make().appendingPathComponent("a/b/Model")

        try await download(try server(), to: folder)

        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("nested/dir/tokenizer.json")), files["nested/dir/tokenizer.json"])
    }

    func testPathThatLeavesTheFolderIsRefused() async throws {
        let root = TestFolders.make()
        let folder = root.appendingPathComponent("Model")
        let server = try server(extraPaths: ["../escaped.txt"])
        let found = await error { try await self.download(server, to: folder) }

        XCTAssertEqual(found, .network("The file list of org/repo has an unsafe path."))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("escaped.txt").path))
        XCTAssertEqual(server.requests.count, 1)
    }
}
