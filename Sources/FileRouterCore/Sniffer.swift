import Foundation

public enum ContentKind: String, Sendable, Codable {
    case text, binary, unreadable
}

/// Decides text vs binary from the first bytes of a file.
///
/// Order: known binary signatures, byte-order marks, UTF-16 without a mark, then UTF-8 or a
/// legacy 8-bit encoding, both with a limit on control bytes.
public enum Sniffer {
    public static let defaultLimit = 8192
    /// Share of control bytes above which a file counts as binary.
    public static let controlThreshold = 0.05
    /// For legacy 8-bit text: share of bytes in 0x80-0x9F above which it counts as binary.
    /// Greek, Cyrillic and Western 8-bit text rarely uses that range; random data uses 12.5%.
    public static let legacyHighControlThreshold = 0.05

    /// `head` is at most `limit` bytes from the start of the file.
    public static func classify(_ head: Data, limit: Int = defaultLimit) -> ContentKind {
        let bytes = [UInt8](head.prefix(limit))
        if bytes.isEmpty { return .text }
        if hasBinarySignature(bytes) { return .binary }
        if hasTextBOM(bytes) { return .text }
        if looksLikeUTF16WithoutBOM(bytes) { return .text }

        // A single stray zero byte doesn't make a text file binary; several do.
        let zeros = bytes.lazy.filter { $0 == 0 }.count
        if zeros > max(1, bytes.count / 4096) { return .binary }

        let controls = bytes.lazy.filter(isControl).count
        let controlShare = Double(controls) / Double(bytes.count)
        guard controlShare < controlThreshold else { return .binary }

        // The read limit may cut a UTF-8 character in half, so allow up to 3 trailing bytes.
        let clean = bytes.map { $0 == 0 ? 0x20 : $0 }
        let maxTrim = head.count >= limit ? 3 : 0
        for trim in 0...min(maxTrim, clean.count - 1)
        where String(validating: clean.dropLast(trim), as: UTF8.self) != nil {
            return .text
        }

        // Legacy 8-bit encodings (Windows-1253, Latin-1, ...) aren't UTF-8 but have almost no
        // control bytes, in either the C0 range or the C1 range (0x80-0x9F).
        let highControls = bytes.lazy.filter { (0x80...0x9F).contains($0) }.count
        return Double(highControls) / Double(bytes.count) < legacyHighControlThreshold ? .text : .binary
    }

    /// Fewest packets in a row that must start with the sync byte.
    static let minSyncPackets = 5
    /// Packets checked per candidate start (all of them must be in sync).
    static let maxSyncPackets = 20
    /// Share of printable ASCII above which a head counts as text, never as video.
    static let textShareLimit = 0.9

    /// MPEG transport stream video: a 0x47 sync byte every 188 bytes (192 for Blu-ray M2TS, where
    /// each packet has a 4-byte prefix). A recording may start mid-packet, so the first sync byte
    /// can be at any of the first 188 (192) positions (review 2, H8).
    ///
    /// Guards against text: at least `minSyncPackets` packets, every packet in the head up to
    /// `maxSyncPackets` must be in sync, and a head that is almost all printable ASCII (TypeScript
    /// with many `G`s) never counts. Not based on `classify`: streams that open with null packets
    /// full of 0xFF can look like legacy 8-bit text to it.
    public static func isMPEGTransportStream(_ head: Data) -> Bool {
        let b = [UInt8](head.prefix(defaultLimit))
        func synced(start: Int, step: Int) -> Bool {
            let positions = Array(stride(from: start, to: b.count, by: step).prefix(maxSyncPackets))
            return positions.count >= minSyncPackets && positions.allSatisfy { b[$0] == 0x47 }
        }
        var found = false
        search: for step in [188, 192] {
            for start in 0..<min(step, b.count) where synced(start: start, step: step) {
                found = true
                break search
            }
        }
        return found && !isMostlyPrintableASCII(b)
    }

    /// Printable ASCII share, ignoring zero bytes (UTF-16) and 0x47 (`G`, also the sync byte).
    /// A head with almost nothing else (only `G`s and zeros) counts as text too.
    static func isMostlyPrintableASCII(_ b: [UInt8]) -> Bool {
        var counted = 0, printable = 0
        for byte in b where byte != 0 && byte != 0x47 {
            counted += 1
            if (0x20...0x7E).contains(byte) || byte == 0x09 || byte == 0x0A || byte == 0x0D { printable += 1 }
        }
        guard counted >= 32 else { return true }
        return Double(printable) / Double(counted) >= textShareLimit
    }

    /// Formats that are binary even when their first bytes happen to be readable text.
    static func hasBinarySignature(_ b: [UInt8]) -> Bool {
        let prefixes: [[UInt8]] = [
            Array("%PDF-".utf8),
            [0x89, 0x50, 0x4E, 0x47],  // PNG
            [0xFF, 0xD8, 0xFF],  // JPEG
            Array("GIF8".utf8),
            [0x50, 0x4B, 0x03, 0x04],  // ZIP, and Office/EPUB files built on it
            [0x1F, 0x8B],  // gzip
            Array("BZh".utf8),
            [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C],  // 7z
            [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00],  // xz
            Array("Rar!".utf8),
            [0x7F, 0x45, 0x4C, 0x46],  // ELF
            [0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE], [0xCA, 0xFE, 0xBA, 0xBE],  // Mach-O
            Array("SQLite format 3".utf8),
            Array("RIFF".utf8), Array("OggS".utf8), Array("fLaC".utf8), Array("ID3".utf8),
            Array("bplist".utf8),
            [0xD0, 0xCF, 0x11, 0xE0],  // old Office files
        ]
        if prefixes.contains(where: { b.starts(with: $0) }) { return true }
        // MP4, MOV, HEIC: "ftyp" at offset 4.
        return b.count >= 8 && Array(b[4..<8]) == Array("ftyp".utf8)
    }

    static func hasTextBOM(_ b: [UInt8]) -> Bool {
        b.starts(with: [0xEF, 0xBB, 0xBF])                // UTF-8
            || b.starts(with: [0x00, 0x00, 0xFE, 0xFF])   // UTF-32 BE
            || b.starts(with: [0xFF, 0xFE])               // UTF-16 LE and UTF-32 LE
            || b.starts(with: [0xFE, 0xFF])               // UTF-16 BE
    }

    /// Mostly-ASCII UTF-16 has a zero in every other byte, all on the same side.
    static func looksLikeUTF16WithoutBOM(_ b: [UInt8]) -> Bool {
        guard b.count >= 8 else { return false }
        let pairs = b.count / 2
        var zeroEven = 0, zeroOdd = 0, printable = 0
        for i in 0..<pairs {
            let lo = b[2 * i], hi = b[2 * i + 1]
            if lo == 0 { zeroEven += 1 }
            if hi == 0 { zeroOdd += 1 }
            let ch = lo == 0 ? hi : lo
            if (0x20...0x7E).contains(ch) || ch == 0x09 || ch == 0x0A || ch == 0x0D { printable += 1 }
        }
        let mostlyOneSide = (zeroOdd >= pairs * 7 / 10 && zeroEven == 0) || (zeroEven >= pairs * 7 / 10 && zeroOdd == 0)
        return mostlyOneSide && printable >= pairs * 9 / 10
    }

    /// C0 controls and DEL, except tab, LF, FF, CR and ESC (ANSI colour codes in logs). Zero bytes
    /// are counted separately.
    static func isControl(_ b: UInt8) -> Bool {
        switch b {
        case 0x00, 0x09, 0x0A, 0x0C, 0x0D, 0x1B: false
        case 0x01...0x1F, 0x7F: true
        default: false
        }
    }
}
