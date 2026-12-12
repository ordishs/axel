import Foundation

public struct DownloadProgress: Equatable, Sendable {
    public var doneBytes: Int64
    public var totalBytes: Int64

    public init(doneBytes: Int64, totalBytes: Int64) {
        self.doneBytes = doneBytes
        self.totalBytes = totalBytes
    }
}

public enum DownloadError: Error, Equatable {
    case notFound(String)
    case network(String)
    case sizeMismatch(file: String)
    case noSpace(neededBytes: Int64)

    public var userMessage: String {
        switch self {
        case .notFound(let repo): return "The model \"\(repo)\" is not on Hugging Face."
        case .network(let reason): return "The download stopped: \(reason) Axel continues from the same point when you try again."
        case .sizeMismatch(let file): return "The file \"\(file)\" has the wrong size. Try the download again."
        case .noSpace(let needed): return "This Mac does not have enough free space. The download needs \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file))."
        }
    }
}

final class FileStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: URL
    private let offset: Int64
    private let onBytes: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var handle: FileHandle?
    private var continuation: CheckedContinuation<Int, Error>?
    private var status = 0
    private var failure: Error?

    init(file: URL, offset: Int64, onBytes: @escaping @Sendable (Int64) -> Void) {
        self.file = file
        self.offset = offset
        self.onBytes = onBytes
    }

    func run(_ task: URLSessionDataTask) async throws -> Int {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { self.continuation = continuation }
                task.delegate = self
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        status = (response as? HTTPURLResponse)?.statusCode ?? 0

        guard status == 200 || status == 206 else {
            completionHandler(.cancel)

            return
        }

        do {
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: nil)
            }

            let handle = try FileHandle(forWritingTo: file)

            if status == 206 {
                try handle.seekToEnd()
            } else {
                try handle.truncate(atOffset: 0)

                if offset > 0 {
                    onBytes(-offset)
                }
            }

            self.handle = handle
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try handle?.write(contentsOf: data)
            onBytes(Int64(data.count))
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()

        let continuation = lock.withLock { () -> CheckedContinuation<Int, Error>? in
            defer { self.continuation = nil }

            return self.continuation
        }

        if let failure {
            continuation?.resume(throwing: failure)
        } else if let error, status == 200 || status == 206 || status == 0 {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume(returning: status)
        }
    }
}

public struct ModelDownloader: Sendable {
    struct Entry {
        var path: String
        var size: Int64
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var done: Int64
        private let total: Int64
        private let report: @Sendable (DownloadProgress) -> Void

        init(done: Int64, total: Int64, report: @escaping @Sendable (DownloadProgress) -> Void) {
            self.done = done
            self.total = total
            self.report = report
        }

        func add(_ bytes: Int64) {
            let value = lock.withLock { () -> Int64 in
                done += bytes

                return done
            }

            report(DownloadProgress(doneBytes: min(max(0, value), total), totalBytes: total))
        }
    }

    let baseURL: URL
    let session: URLSession

    public init(baseURL: URL = URL(string: "https://huggingface.co")!, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    static func size(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? -1
    }

    static func safe(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)

        return !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && !path.contains("\0") && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func describe(_ error: Error) -> String {
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            return "The download was cancelled."
        }

        let text = error.localizedDescription

        return text.hasSuffix(".") ? text : text + "."
    }

    func tree(_ repo: String) async throws -> [Entry] {
        guard let url = URL(string: baseURL.absoluteString + "/api/models/" + repo + "/tree/main?recursive=true") else {
            throw DownloadError.notFound(repo)
        }

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw DownloadError.network(Self.describe(error))
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 404 || status == 401 {
            throw DownloadError.notFound(repo)
        }

        guard status == 200, let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw DownloadError.network("Hugging Face returned HTTP \(status) for the file list.")
        }

        let entries = list.filter { $0["type"] as? String == "file" }.compactMap { item -> Entry? in
            guard let path = item["path"] as? String, let size = (item["size"] as? NSNumber)?.int64Value else { return nil }

            return Entry(path: path, size: size)
        }

        guard entries.allSatisfy({ Self.safe($0.path) }) else {
            throw DownloadError.network("The file list of \(repo) has an unsafe path.")
        }

        guard !entries.isEmpty else {
            throw DownloadError.notFound(repo)
        }

        return entries
    }

    public func download(repo: String, to folder: URL, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws {
        let entries = try await tree(repo)
        let manager = FileManager.default
        let total = entries.map(\.size).reduce(0, +)
        var present: Int64 = 0

        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw DownloadError.network(Self.describe(error))
        }

        for entry in entries {
            let target = folder.appendingPathComponent(entry.path)
            let partial = folder.appendingPathComponent(entry.path + ".partial")

            if Self.size(target) == entry.size {
                present += entry.size
            } else {
                let existing = Self.size(partial)

                if existing > entry.size {
                    try? manager.removeItem(at: partial)
                } else if existing > 0 {
                    present += existing
                }
            }
        }

        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free < total - present {
            throw DownloadError.noSpace(neededBytes: total - present)
        }

        let counter = Counter(done: present, total: total, report: progress)

        counter.add(0)

        for entry in entries {
            let target = folder.appendingPathComponent(entry.path)
            let partial = folder.appendingPathComponent(entry.path + ".partial")

            if Self.size(target) == entry.size { continue }

            let existing = max(0, Self.size(partial))

            if existing < entry.size || entry.size == 0 {
                var request = URLRequest(url: baseURL.appendingPathComponent(repo).appendingPathComponent("resolve/main").appendingPathComponent(entry.path))

                if existing > 0 {
                    request.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range")
                }

                let status: Int

                do {
                    try manager.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)

                    if entry.size == 0 {
                        manager.createFile(atPath: partial.path, contents: nil)
                    }

                    status = try await FileStream(file: partial, offset: existing, onBytes: { counter.add($0) }).run(session.dataTask(with: request))
                } catch {
                    throw DownloadError.network(Self.describe(error))
                }

                if status == 404 {
                    throw DownloadError.notFound(repo)
                }

                guard status == 200 || status == 206 else {
                    throw DownloadError.network("Hugging Face returned HTTP \(status) for \(entry.path).")
                }
            }

            guard Self.size(partial) == entry.size else {
                try? manager.removeItem(at: partial)

                throw DownloadError.sizeMismatch(file: entry.path)
            }

            do {
                if manager.fileExists(atPath: target.path) {
                    try manager.removeItem(at: target)
                }

                try manager.moveItem(at: partial, to: target)
            } catch {
                throw DownloadError.network(Self.describe(error))
            }
        }

        progress(DownloadProgress(doneBytes: total, totalBytes: total))
    }
}
