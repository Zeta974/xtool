import Foundation

/// A property list value that compares by content, whatever its encoding (binary or XML).
public enum PlistValue: Hashable, Sendable, Decodable, CustomStringConvertible {
    case bool(Bool)
    case integer(Int64)
    case real(Double)
    case string(String)
    case date(Date)
    case data(Data)
    case array([PlistValue])
    case dictionary([String: PlistValue])

    public init(from decoder: any Decoder) throws {
        if let container = try? decoder.container(keyedBy: Key.self) {
            self = .dictionary(try container.allKeys.reduce(into: [:]) {
                $0[$1.stringValue] = try container.decode(PlistValue.self, forKey: $1)
            })
        } else if var container = try? decoder.unkeyedContainer() {
            var values: [PlistValue] = []
            while !container.isAtEnd { values.append(try container.decode(PlistValue.self)) }
            self = .array(values)
        } else {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Int64.self) {
                self = .integer(value)
            } else if let value = try? container.decode(Double.self) {
                self = .real(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode(Date.self) {
                self = .date(value)
            } else {
                self = .data(try container.decode(Data.self))
            }
        }
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// Reads a property list; nil for anything else. Almost any text is a valid old-style
    /// property list, so that format needs asking for (`.strings` files use it).
    init?(plist data: Data, allowingOldStyle: Bool = false) {
        guard allowingOldStyle || data.starts(with: Data("bplist".utf8)) || data.starts(with: Data("<?xml".utf8)) else {
            return nil
        }
        guard let value = try? PropertyListDecoder().decode(PlistValue.self, from: data) else { return nil }
        self = value
    }

    var dictionary: [String: PlistValue]? {
        if case .dictionary(let value) = self { value } else { nil }
    }

    var string: String? {
        if case .string(let value) = self { value } else { nil }
    }

    func replacing(_ text: String, with replacement: String) -> PlistValue {
        switch self {
        case .string(let value):
            .string(value.replacingOccurrences(of: text, with: replacement))
        case .array(let values):
            .array(values.map { $0.replacing(text, with: replacement) })
        case .dictionary(let values):
            .dictionary(values.mapValues { $0.replacing(text, with: replacement) })
        default:
            self
        }
    }

    public var description: String {
        switch self {
        case .bool(let value): value ? "true" : "false"
        case .integer(let value): "\(value)"
        case .real(let value): "\(value)"
        case .string(let value): "\"\(value)\""
        case .date(let value): value.formatted(.iso8601)
        case .data(let value): "<\(value.count) bytes>"
        case .array(let values): "[\(values.map(\.description).joined(separator: ", "))]"
        case .dictionary(let values):
            "{\(values.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", "))}"
        }
    }
}
