import Foundation

/// A property-list value kept losslessly, so entries we don't understand are written back exactly.
public enum PlistValue: Sendable, Hashable {
    case string(String)
    case int(Int)
    /// Unsigned values above Int.max, kept exactly.
    case uint(UInt64)
    case real(Double)
    case bool(Bool)
    case date(Date)
    case data(Data)
    case array([PlistValue])
    case dict([String: PlistValue])

    /// Converts a Foundation property-list object. Returns nil for anything that isn't a plist type.
    public init?(any value: Any) {
        switch value {
        case let s as String:
            self = .string(s)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                self = .bool(n.boolValue)
            } else if CFNumberIsFloatType(n) {
                self = .real(n.doubleValue)
            } else if String(cString: n.objCType) == "Q", n.uint64Value > UInt64(Int.max) {
                self = .uint(n.uint64Value)
            } else {
                self = .int(n.int64Value.clamped)
            }
        case let d as Date:
            self = .date(d)
        case let d as Data:
            self = .data(d)
        case let a as [Any]:
            var items: [PlistValue] = []
            for item in a {
                guard let v = PlistValue(any: item) else { return nil }
                items.append(v)
            }
            self = .array(items)
        case let d as [String: Any]:
            var items: [String: PlistValue] = [:]
            for (k, item) in d {
                guard let v = PlistValue(any: item) else { return nil }
                items[k] = v
            }
            self = .dict(items)
        default:
            return nil
        }
    }

    public var anyValue: Any {
        switch self {
        case .string(let v): v
        case .int(let v): v
        case .uint(let v): NSNumber(value: v)
        case .real(let v): v
        case .bool(let v): v
        case .date(let v): v
        case .data(let v): v
        case .array(let v): v.map(\.anyValue)
        case .dict(let v): v.mapValues(\.anyValue)
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

extension PlistValue: CustomStringConvertible {
    public var description: String {
        switch self {
        case .string(let v): "\"\(v)\""
        case .int(let v): "\(v)"
        case .uint(let v): "\(v)"
        case .real(let v): "\(v)"
        case .bool(let v): "\(v)"
        case .date(let v): "\(v)"
        case .data(let v): "<\(v.count) bytes>"
        case .array(let v): "(" + v.map(\.description).joined(separator: ", ") + ")"
        case .dict(let v):
            "{" + v.keys.sorted().map { "\($0)=\(v[$0]!)" }.joined(separator: "; ") + "}"
        }
    }
}

extension PlistValue: Codable {
    private enum Tag: String, CodingKey { case string, int, uint, real, bool, date, data, array, dict }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Tag.self)
        guard let tag = c.allKeys.first else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "empty PlistValue"))
        }
        switch tag {
        case .string: self = .string(try c.decode(String.self, forKey: tag))
        case .int: self = .int(try c.decode(Int.self, forKey: tag))
        case .uint: self = .uint(try c.decode(UInt64.self, forKey: tag))
        case .real: self = .real(try c.decode(Double.self, forKey: tag))
        case .bool: self = .bool(try c.decode(Bool.self, forKey: tag))
        case .date:
            // Seconds since 2001 keep fractions exact; older records stored a date string.
            if let seconds = try? c.decode(Double.self, forKey: tag) {
                self = .date(Date(timeIntervalSinceReferenceDate: seconds))
            } else {
                self = .date(try c.decode(Date.self, forKey: tag))
            }
        case .data: self = .data(try c.decode(Data.self, forKey: tag))
        case .array: self = .array(try c.decode([PlistValue].self, forKey: tag))
        case .dict: self = .dict(try c.decode([String: PlistValue].self, forKey: tag))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Tag.self)
        switch self {
        case .string(let v): try c.encode(v, forKey: .string)
        case .int(let v): try c.encode(v, forKey: .int)
        case .uint(let v): try c.encode(v, forKey: .uint)
        case .real(let v): try c.encode(v, forKey: .real)
        case .bool(let v): try c.encode(v, forKey: .bool)
        case .date(let v): try c.encode(v.timeIntervalSinceReferenceDate, forKey: .date)
        case .data(let v): try c.encode(v, forKey: .data)
        case .array(let v): try c.encode(v, forKey: .array)
        case .dict(let v): try c.encode(v, forKey: .dict)
        }
    }
}

private extension Int64 {
    var clamped: Int { Int(clamping: self) }
}
