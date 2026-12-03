import Foundation

/// Expands Xcode build-setting references such as `$(PRODUCT_BUNDLE_IDENTIFIER)`,
/// `${PRODUCT_NAME}` or `$(PRODUCT_NAME:rfc1034identifier)` in Info.plist values, so that
/// Info.plist files taken from Xcode projects work unchanged.
///
/// Unknown settings are left as they are.
enum InfoPlistVariables {
    static func expand(_ plist: [String: any Sendable], settings: [String: String]) -> [String: any Sendable] {
        plist.mapValues { expand(value: $0, settings: settings) }
    }

    private static func expand(value: any Sendable, settings: [String: String]) -> any Sendable {
        switch value {
        case let string as String:
            expand(string: string, settings: settings)
        case let array as [any Sendable]:
            array.map { expand(value: $0, settings: settings) }
        case let dict as [String: any Sendable]:
            expand(dict, settings: settings)
        default:
            value
        }
    }

    static func expand(string: String, settings: [String: String]) -> String {
        guard string.contains("$") else { return string }
        var result = ""
        var rest = Substring(string)
        while let dollar = rest.firstIndex(of: "$") {
            result += rest[..<dollar]
            let afterDollar = rest.index(after: dollar)
            guard afterDollar < rest.endIndex,
                  let close: Character = ["(": ")", "{": "}"][rest[afterDollar]],
                  let end = rest[afterDollar...].firstIndex(of: close)
            else {
                result.append("$")
                rest = rest[afterDollar...]
                continue
            }
            let reference = rest[rest.index(after: afterDollar)..<end]
            let parts = reference.split(separator: ":", maxSplits: 1)
            let name = String(parts.first ?? "")
            if var value = settings[name] {
                for modifier in parts.dropFirst().first?.split(separator: ",") ?? [] {
                    value = apply(modifier: String(modifier), to: value)
                }
                result += value
            } else {
                result += rest[dollar...end]
            }
            rest = rest[rest.index(after: end)...]
        }
        result += rest
        return result
    }

    private static func apply(modifier: String, to value: String) -> String {
        func replacingDisallowed(with replacement: Character, allowed: (Character) -> Bool) -> String {
            String(value.map { allowed($0) ? $0 : replacement })
        }
        switch modifier {
        case "rfc1034identifier":
            return replacingDisallowed(with: "-") { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }
        case "c99extidentifier", "identifier":
            return replacingDisallowed(with: "_") { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
        case "lower":
            return value.lowercased()
        case "upper":
            return value.uppercased()
        default:
            return value
        }
    }
}
