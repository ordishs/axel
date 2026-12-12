import Foundation

public enum ReplyCleaner {
    public static func clean(_ raw: String) throws -> String {
        var text = raw

        while let open = text.range(of: "<think>") {
            if let close = text.range(of: "</think>", range: open.upperBound..<text.endIndex) {
                text.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                text.removeSubrange(open.lowerBound..<text.endIndex)
            }
        }

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { throw ModelError.emptyReply }

        return text
    }
}
