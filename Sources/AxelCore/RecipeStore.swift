import AxelData
import Foundation

public struct RecipeFile: Identifiable, Equatable, Sendable {
    public var id: String
    public var url: URL
    public var recipe: Recipe?
    public var problems: [RecipeProblem]

    public init(id: String, url: URL, recipe: Recipe?, problems: [RecipeProblem]) {
        self.id = id
        self.url = url
        self.recipe = recipe
        self.problems = problems
    }
}

public struct RecipeStoreError: Error, Equatable {
    public var message: String
}

public final class RecipeStore: @unchecked Sendable {
    static let maxBytes = 1_000_000

    private let paths: AxelPaths
    private let lock = NSLock()

    public init(paths: AxelPaths) {
        self.paths = paths
    }

    public static func slug(_ name: String) -> String {
        var out = ""

        for character in name.lowercased() {
            if character.isLetter || character.isNumber {
                out.append(character)
            } else if !out.isEmpty, out.last != "-" {
                out.append("-")
            }
        }

        while out.last == "-" {
            out.removeLast()
        }

        return out.isEmpty ? "recipe" : String(out.prefix(60))
    }

    private func url(_ id: String) throws -> URL {
        guard !id.isEmpty, !id.hasPrefix("."), !id.contains("/"), !id.contains("\\"), !id.contains("\0") else {
            throw RecipeStoreError(message: "\"\(id)\" is not the id of a recipe.")
        }

        return paths.recipes.appendingPathComponent(id + ".yaml")
    }

    private func files() -> [URL] {
        let found = (try? FileManager.default.contentsOfDirectory(at: paths.recipes, includingPropertiesForKeys: [.isRegularFileKey])) ?? []

        return found.filter { url in
            url.pathExtension == "yaml" && !url.lastPathComponent.hasPrefix(".") && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.map { paths.recipes.appendingPathComponent($0.lastPathComponent) }.sorted { left, right in
            left.deletingPathExtension().lastPathComponent.localizedStandardCompare(right.deletingPathExtension().lastPathComponent) == .orderedAscending
        }
    }

    public func load(enabled: Set<Source>) -> [RecipeFile] {
        lock.withLock {
            files().map { url in
                let id = url.deletingPathExtension().lastPathComponent

                guard let data = try? Data(contentsOf: url) else {
                    return RecipeFile(id: id, url: url, recipe: nil, problems: [RecipeProblem(step: nil, message: "Axel cannot read this file.")])
                }

                guard data.count <= Self.maxBytes, let text = String(data: data, encoding: .utf8) else {
                    return RecipeFile(id: id, url: url, recipe: nil, problems: [RecipeProblem(step: nil, message: "This file is not a recipe. It is too large or it is not text.")])
                }

                do {
                    let recipe = try RecipeCodec.decode(text)

                    return RecipeFile(id: id, url: url, recipe: recipe, problems: RecipeValidator.problems(recipe, enabled: enabled))
                } catch let error as RecipeError {
                    return RecipeFile(id: id, url: url, recipe: nil, problems: error.problems)
                } catch {
                    return RecipeFile(id: id, url: url, recipe: nil, problems: [RecipeProblem(step: nil, message: error.localizedDescription)])
                }
            }
        }
    }

    public func save(_ recipe: Recipe, replacing id: String?) throws -> RecipeFile {
        try lock.withLock {
            try paths.ensure()

            let text = try RecipeCodec.encode(recipe)
            let base = Self.slug(recipe.name)
            let taken = Set(files().map { $0.deletingPathExtension().lastPathComponent }).subtracting([id].compactMap { $0 })
            var chosen = base
            var number = 2

            while taken.contains(chosen) {
                chosen = "\(base)-\(number)"
                number += 1
            }

            let target = try url(chosen)

            try PrivateFile.write(Data(text.utf8), to: target)

            if let id, id != chosen {
                let old = try url(id)

                if FileManager.default.fileExists(atPath: old.path) {
                    try FileManager.default.removeItem(at: old)
                }
            }

            return RecipeFile(id: chosen, url: target, recipe: recipe, problems: [])
        }
    }

    public func delete(id: String) throws {
        try lock.withLock {
            try FileManager.default.removeItem(at: try url(id))
        }
    }
}
