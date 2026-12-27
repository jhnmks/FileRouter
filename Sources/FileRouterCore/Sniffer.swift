import Foundation

public enum ContentKind: String, Sendable, Codable {
    case text, binary, unreadable
}

/// Decides text vs binary from the first bytes of a file.
public enum Sniffer {
    public static let defaultLimit = 8192
    /// Share of control bytes above which a non-UTF-8 file counts as binary.
    public static let legacyControlThreshold = 0.05

    /// `head` is at most `limit` bytes from the start of the file.
    public static func classify(_ head: Data, limit: Int = defaultLimit) -> ContentKind {
        let bytes = [UInt8](head.prefix(limit))
        if bytes.isEmpty { return .text }
        if hasTextBOM(bytes) { return .text }
        if bytes.contains(0) { return .binary }

        // The read limit may cut a UTF-8 character in half, so allow up to 3 trailing bytes.
        let maxTrim = head.count >= limit ? 3 : 0
        for trim in 0...min(maxTrim, bytes.count - 1)
        where String(validating: bytes.dropLast(trim), as: UTF8.self) != nil {
            return .text
        }

        // Legacy 8-bit encodings (Windows-1253, Latin-1, ...) are not UTF-8 but have almost no control bytes.
        let controls = bytes.lazy.filter(isControl).count
        return Double(controls) / Double(bytes.count) < legacyControlThreshold ? .text : .binary
    }

    static func hasTextBOM(_ b: [UInt8]) -> Bool {
        b.starts(with: [0xEF, 0xBB, 0xBF])                // UTF-8
            || b.starts(with: [0x00, 0x00, 0xFE, 0xFF])   // UTF-32 BE
            || b.starts(with: [0xFF, 0xFE])               // UTF-16 LE and UTF-32 LE
            || b.starts(with: [0xFE, 0xFF])               // UTF-16 BE
    }

    /// C0 controls and DEL, except tab, LF, FF, CR and ESC (ANSI colour codes in logs).
    static func isControl(_ b: UInt8) -> Bool {
        switch b {
        case 0x09, 0x0A, 0x0C, 0x0D, 0x1B: false
        case 0x00...0x1F, 0x7F: true
        default: false
        }
    }
}
