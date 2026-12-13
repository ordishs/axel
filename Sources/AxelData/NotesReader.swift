import Compression
import Foundation
import SQLite3

enum NoteBody {
    static let maxInflated = 32 * 1024 * 1024
    static let attachmentMarker = "\u{FFFC}"

    static func text(fromGzip data: Data) -> String? {
        guard let inflated = gunzip(data), let note = inner(inflated) else { return nil }

        return TextSafety.stripHidden(note.replacingOccurrences(of: attachmentMarker, with: "[attachment]"))
    }

    static func gunzip(_ data: Data) -> Data? {
        let bytes = [UInt8](data)

        guard bytes.count > 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { return nil }

        let flags = bytes[3]
        var position = 10

        if flags & 4 != 0 {
            guard position + 2 <= bytes.count else { return nil }

            position += 2 + Int(bytes[position]) + (Int(bytes[position + 1]) << 8)
        }

        for bit: UInt8 in [8, 16] where flags & bit != 0 {
            while position < bytes.count, bytes[position] != 0 { position += 1 }

            position += 1
        }

        if flags & 2 != 0 { position += 2 }

        guard position < bytes.count - 8 else { return nil }

        return inflate(Array(bytes[position..<(bytes.count - 8)]))
    }

    static func inflate(_ input: [UInt8]) -> Data? {
        let scratch = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { scratch.deallocate() }

        var stream = compression_stream(dst_ptr: scratch, dst_size: 0, src_ptr: scratch, src_size: 0, state: nil)

        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return nil }

        defer { compression_stream_destroy(&stream) }

        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }

        var output = Data()

        return input.withUnsafeBufferPointer { source -> Data? in
            guard let base = source.baseAddress else { return nil }

            stream.src_ptr = base
            stream.src_size = source.count

            while true {
                stream.dst_ptr = buffer
                stream.dst_size = chunk

                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                output.append(buffer, count: chunk - stream.dst_size)

                if output.count > maxInflated { return nil }

                switch status {
                case COMPRESSION_STATUS_END: return output
                case COMPRESSION_STATUS_OK: continue
                default: return nil
                }
            }
        }
    }

    static func varint(_ bytes: [UInt8], _ position: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0

        while position < bytes.count, shift < 64 {
            let byte = bytes[position]
            position += 1
            result |= UInt64(byte & 0x7F) << shift

            if byte & 0x80 == 0 { return result }

            shift += 7
        }

        return nil
    }

    static func fields(_ bytes: [UInt8]) -> [(number: Int, payload: [UInt8])]? {
        var position = 0
        var found: [(Int, [UInt8])] = []

        while position < bytes.count {
            guard let key = varint(bytes, &position) else { return nil }

            let number = Int(key >> 3)

            switch key & 7 {
            case 0:
                guard varint(bytes, &position) != nil else { return nil }
            case 1:
                position += 8
            case 5:
                position += 4
            case 2:
                guard let length = varint(bytes, &position), length <= UInt64(bytes.count - position) else { return nil }

                found.append((number, Array(bytes[position..<(position + Int(length))])))
                position += Int(length)
            default:
                return nil
            }

            guard position <= bytes.count else { return nil }
        }

        return found
    }

    static func inner(_ inflated: Data) -> String? {
        guard
            let document = fields([UInt8](inflated))?.first(where: { $0.number == 2 })?.payload,
            let note = fields(document)?.first(where: { $0.number == 3 })?.payload,
            let text = fields(note)?.first(where: { $0.number == 2 })?.payload
        else { return nil }

        return String(bytes: text, encoding: .utf8)
    }
}

public struct NotesReader: Sendable {
    public let path: String

    public init(path: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/group.com.apple.notes/NoteStore.sqlite").path) {
        self.path = path
    }

    private var reader: SQLiteReader { SQLiteReader(path: path, source: .notes) }

    static let visible = """
    n.ZNOTEDATA IS NOT NULL
    AND COALESCE(n.ZISPASSWORDPROTECTED, 0) = 0
    AND COALESCE(n.ZMARKEDFORDELETION, 0) = 0
    AND COALESCE(f.ZFOLDERTYPE, 0) != 1
    """

    static func compare(_ text: String, _ term: String) -> Range<String.Index>? {
        text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive])
    }

    static func excerpt(_ body: String, around term: String?, width: Int = 160) -> String {
        let flat = body.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")

        guard let term, let range = compare(flat, term) else {
            return String(flat.prefix(width))
        }

        let start = flat.index(range.lowerBound, offsetBy: -(width / 2), limitedBy: flat.startIndex) ?? flat.startIndex
        let end = flat.index(range.upperBound, offsetBy: width / 2, limitedBy: flat.endIndex) ?? flat.endIndex
        let prefix = start > flat.startIndex ? "…" : ""
        let suffix = end < flat.endIndex ? "…" : ""

        return prefix + String(flat[start..<end]) + suffix
    }

    public func search(query: String, limit: Int) throws -> [NoteHit] {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var hits: [NoteHit] = []

        let sql = """
        SELECT n.ZIDENTIFIER, n.ZTITLE1, COALESCE(f.ZTITLE2, ''), n.ZMODIFICATIONDATE1, d.ZDATA
        FROM ZICCLOUDSYNCINGOBJECT n
        JOIN ZICNOTEDATA d ON d.Z_PK = n.ZNOTEDATA
        LEFT JOIN ZICCLOUDSYNCINGOBJECT f ON f.Z_PK = n.ZFOLDER
        WHERE \(Self.visible)
        ORDER BY n.ZMODIFICATIONDATE1 DESC
        """

        try reader.run(sql, row: { statement in
            guard hits.count < limit, let id = SQLiteReader.text(statement, 0) else { return }

            let title = TextSafety.stripHidden(SQLiteReader.text(statement, 1) ?? "")
            let length = Int(sqlite3_column_bytes(statement, 4))
            var body = ""

            if length > 0, let blob = sqlite3_column_blob(statement, 4) {
                body = NoteBody.text(fromGzip: Data(bytes: blob, count: length)) ?? ""
            }

            guard terms.allSatisfy({ Self.compare(title, $0) != nil || Self.compare(body, $0) != nil }) else { return }

            let anchor = terms.first { Self.compare(body, $0) != nil }

            hits.append(NoteHit(
                id: id,
                title: title,
                folder: SQLiteReader.text(statement, 2) ?? "",
                modified: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 3)),
                excerpt: TextSafety.stripHidden(Self.excerpt(body, around: anchor))
            ))
        })

        return hits
    }

    public func read(id: String, maxChars: Int) throws -> Note? {
        var note: Note?

        let sql = """
        SELECT n.ZTITLE1, COALESCE(f.ZTITLE2, ''), n.ZMODIFICATIONDATE1, d.ZDATA
        FROM ZICCLOUDSYNCINGOBJECT n
        JOIN ZICNOTEDATA d ON d.Z_PK = n.ZNOTEDATA
        LEFT JOIN ZICCLOUDSYNCINGOBJECT f ON f.Z_PK = n.ZFOLDER
        WHERE \(Self.visible) AND n.ZIDENTIFIER = ?1
        """

        try reader.run(sql, bind: { SQLiteReader.bind($0, 1, id) }, row: { statement in
            let length = Int(sqlite3_column_bytes(statement, 3))
            var body = ""

            if length > 0, let blob = sqlite3_column_blob(statement, 3) {
                body = NoteBody.text(fromGzip: Data(bytes: blob, count: length)) ?? ""
            }

            body = TextSafety.stripHidden(body)

            note = Note(
                id: id,
                title: TextSafety.stripHidden(SQLiteReader.text(statement, 0) ?? ""),
                folder: SQLiteReader.text(statement, 1) ?? "",
                modified: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 2)),
                text: String(body.prefix(maxChars)),
                truncated: body.count > maxChars
            )
        })

        return note
    }
}
