import Foundation

public enum ModelSupport: Equatable, Sendable {
    case tested
    case notTested
    case notSupported(reason: String)
}

public struct FoundModel: Identifiable, Equatable, Sendable {
    public var id: String
    public var url: URL
    public var name: String
    public var modelType: String
    public var sizeBytes: Int64
    public var support: ModelSupport
    public var writable: Bool

    public init(id: String, url: URL, name: String, modelType: String, sizeBytes: Int64, support: ModelSupport, writable: Bool) {
        self.id = id
        self.url = url
        self.name = name
        self.modelType = modelType
        self.sizeBytes = sizeBytes
        self.support = support
        self.writable = writable
    }
}

public struct ModelFolderScanner: Sendable {
    struct Candidate {
        var url: URL
        var modelType: String
        var sizeBytes: Int64
    }

    let supportsType: @Sendable (String) async -> Bool

    public init(supportsType: @escaping @Sendable (String) async -> Bool) {
        self.supportsType = supportsType
    }

    static func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false

        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    static func children(_ url: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []

        return names.filter { !$0.hasPrefix(".") }.sorted().map { url.appendingPathComponent($0) }.filter(isFolder)
    }

    static func candidate(_ url: URL) -> Candidate? {
        let manager = FileManager.default
        let real = url.resolvingSymlinksInPath()

        guard let data = try? Data(contentsOf: real.appendingPathComponent("config.json")), let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let top = (try? manager.contentsOfDirectory(atPath: real.path)) ?? []

        guard top.contains(where: { $0.hasSuffix(".safetensors") }) else { return nil }

        var size: Int64 = 0

        for path in (try? manager.subpathsOfDirectory(atPath: real.path)) ?? [] {
            if path.hasSuffix(".incomplete") || path.hasSuffix(".partial") { return nil }

            if path.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }

            let file = real.appendingPathComponent(path).resolvingSymlinksInPath()

            if let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true {
                size += Int64(values.fileSize ?? 0)
            }
        }

        return Candidate(url: url, modelType: config["model_type"] as? String ?? "", sizeBytes: size)
    }

    public func scan(ownFolder: URL, userFolders: [URL]) async -> [FoundModel] {
        var found: [FoundModel] = []
        var seen: Set<String> = []

        for (index, root) in ([ownFolder] + userFolders).enumerated() where Self.isFolder(root) {
            var candidates: [Candidate] = []

            if let direct = Self.candidate(root) {
                candidates = [direct]
            } else {
                for child in Self.children(root) {
                    if let model = Self.candidate(child) {
                        candidates.append(model)
                    } else {
                        candidates += Self.children(child).compactMap(Self.candidate)
                    }
                }
            }

            for candidate in candidates {
                let real = candidate.url.resolvingSymlinksInPath().path

                guard seen.insert(real).inserted else { continue }

                let name = candidate.url.lastPathComponent
                let support: ModelSupport

                if await !supportsType(candidate.modelType) {
                    support = .notSupported(reason: "Axel cannot run models of the type \"\(candidate.modelType)\".")
                } else {
                    support = ModelCatalog.profile(forFolderName: name) == nil ? .notTested : .tested
                }

                found.append(FoundModel(id: candidate.url.path, url: candidate.url, name: name, modelType: candidate.modelType, sizeBytes: candidate.sizeBytes, support: support, writable: index == 0))
            }
        }

        return found.sorted { left, right in
            left.name == right.name ? left.id < right.id : left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }
}
