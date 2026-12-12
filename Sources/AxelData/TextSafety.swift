import Foundation

public enum TextSafety {
    public static func stripHidden(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0x2060...0x2064, 0x2066...0x2069, 0xFEFF:
                return false
            case 0x00...0x08, 0x0B, 0x0C, 0x0E...0x1F, 0x7F:
                return false
            default:
                return true
            }
        }))
    }
}
