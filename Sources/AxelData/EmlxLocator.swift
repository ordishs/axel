import Foundation

enum EmlxLocator {
    static func find(root: String, mailboxURL: String, id: Int) -> URL? {
        let parts = MailReader.split(url: mailboxURL)
        let manager = FileManager.default
        let rootURL = URL(fileURLWithPath: root, isDirectory: true)

        guard !parts.host.isEmpty,
              let accountDirectory = (try? manager.contentsOfDirectory(atPath: root))?.first(where: { $0.caseInsensitiveCompare(parts.host) == .orderedSame })
        else {
            return nil
        }

        var directory = rootURL.appendingPathComponent(accountDirectory, isDirectory: true)

        for component in parts.path.split(separator: "/") {
            directory.appendPathComponent(String(component) + ".mbox", isDirectory: true)
        }

        guard let stores = try? manager.contentsOfDirectory(atPath: directory.path) else { return nil }

        let shard = shardPath(for: id)
        let names = ["\(id).emlx", "\(id).partial.emlx"]

        for store in stores.sorted() {
            let data = directory.appendingPathComponent(store, isDirectory: true).appendingPathComponent("Data", isDirectory: true)

            guard manager.fileExists(atPath: data.path) else { continue }

            for name in names {
                let direct = data.appendingPathComponent(shard, isDirectory: true).appendingPathComponent("Messages", isDirectory: true).appendingPathComponent(name)

                if manager.fileExists(atPath: direct.path) {
                    return direct
                }
            }

            if let walker = manager.enumerator(at: data, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for case let url as URL in walker where names.contains(url.lastPathComponent) {
                    return url
                }
            }
        }

        return nil
    }

    static func shardPath(for id: Int) -> String {
        let digits = String(id / 1000).reversed().map { String($0) }

        return id < 1000 ? "" : digits.joined(separator: "/")
    }

    static func rfc822(from raw: Data) -> Data {
        guard let newline = raw.firstIndex(of: 0x0A),
              let length = Int(String(decoding: raw[raw.startIndex..<newline], as: UTF8.self).trimmingCharacters(in: .whitespaces))
        else {
            return raw
        }

        let start = newline + 1
        let end = min(start + length, raw.endIndex)

        return raw[start..<end]
    }
}
