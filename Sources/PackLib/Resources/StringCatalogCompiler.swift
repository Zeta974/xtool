import Foundation

/// Compiles Xcode String Catalogs (`.xcstrings`) into the files iOS reads at runtime:
/// `<lang>.lproj/<Table>.strings` for plain strings and `<lang>.lproj/<Table>.stringsdict`
/// for plural, device and substitution variations.
///
/// This mirrors what Xcode's `xcstringstool compile` produces, so `NSLocalizedString`,
/// `String(localized:)`, SwiftUI `Text("key")` and `InfoPlist.xcstrings` all work.
public struct StringCatalogCompiler: Sendable {
    public struct Output: Sendable, Equatable {
        /// Languages that got a `.lproj` directory.
        public var languages: [String]
    }

    public init() {}

    /// Compile the catalog at `catalogURL` into `.lproj` directories inside `directory`.
    /// The table name is the catalog's file name (e.g. `Localizable`).
    @discardableResult
    public func compile(catalog catalogURL: URL, into directory: URL) throws -> Output {
        let data = try Data(contentsOf: catalogURL)
        let table = catalogURL.deletingPathExtension().lastPathComponent
        let compiled = try compile(data: data)

        let fileManager = FileManager.default
        for (language, tables) in compiled.sorted(by: { $0.key < $1.key }) {
            let lproj = directory.appendingPathComponent("\(language).lproj", isDirectory: true)
            try fileManager.createDirectory(at: lproj, withIntermediateDirectories: true)
            if !tables.strings.isEmpty {
                let url = lproj.appendingPathComponent("\(table).strings")
                let merged = Self.existingDictionary(at: url).merging(tables.strings) { $1 }
                try PropertyListSerialization
                    .data(fromPropertyList: merged, format: .binary, options: 0)
                    .write(to: url)
            }
            if !tables.stringsdict.isEmpty {
                let url = lproj.appendingPathComponent("\(table).stringsdict")
                let merged = Self.existingDictionary(at: url).merging(tables.stringsdict) { $1 }
                try PropertyListSerialization
                    .data(fromPropertyList: merged, format: .xml, options: 0)
                    .write(to: url)
            }
        }
        return Output(languages: compiled.keys.sorted())
    }

    struct Tables {
        var strings: [String: Any] = [:]
        var stringsdict: [String: Any] = [:]
    }

    /// Returns, per language, the `.strings` and `.stringsdict` contents.
    func compile(data: Data) throws -> [String: Tables] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw StringCatalogError("expected a JSON object at the top level")
        }
        let sourceLanguage = root["sourceLanguage"] as? String ?? "en"
        let strings = root["strings"] as? [String: Any] ?? [:]

        var result: [String: Tables] = [:]
        for (key, rawEntry) in strings {
            guard let entry = rawEntry as? [String: Any] else { continue }
            if entry["shouldTranslate"] as? Bool == false,
               (entry["localizations"] as? [String: Any])?.isEmpty ?? true {
                continue
            }
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            for (language, rawLocalization) in localizations {
                guard let localization = rawLocalization as? [String: Any] else { continue }
                switch Self.compile(localization: localization) {
                case .none:
                    break
                case .string(let value):
                    result[language, default: Tables()].strings[key] = value
                case .dict(let dict):
                    result[language, default: Tables()].stringsdict[key] = dict
                }
            }
        }
        // Make sure the development language has a directory even if every string
        // uses its key as the source text, so the bundle advertises the language.
        if result[sourceLanguage] == nil, !strings.isEmpty {
            result[sourceLanguage] = Tables()
        }
        return result
    }

    enum Compiled {
        case string(String)
        case dict([String: Any])
    }

    static func compile(localization: [String: Any]) -> Compiled? {
        let substitutions = localization["substitutions"] as? [String: Any] ?? [:]
        var variables = substitutionVariables(substitutions)

        // `%#@name@` -> `%<argNum>$#@name@`, as xcstringstool does, so that mixing
        // substitutions with other arguments keeps argument positions straight.
        let positional = { (format: String) -> String in
            var format = format
            for (name, rawSubstitution) in substitutions {
                guard let argNum = (rawSubstitution as? [String: Any])?["argNum"] as? Int else { continue }
                format = format.replacingOccurrences(of: "%#@\(name)@", with: "%\(argNum)$#@\(name)@")
            }
            return format
        }

        let variations = localization["variations"] as? [String: Any] ?? [:]
        if let plural = variations["plural"] as? [String: Any] {
            guard let rule = pluralRule(plural, positional: positional) else { return nil }
            variables["xtool_plural"] = rule
            variables["NSStringLocalizedFormatKey"] = "%#@xtool_plural@"
            return .dict(variables)
        }
        if let device = variations["device"] as? [String: Any] {
            guard let rule = deviceRule(device, positional: positional) else { return nil }
            return .dict(["NSStringDeviceSpecificRuleType": rule])
        }

        guard let value = stringValue(localization) else { return nil }
        if variables.isEmpty {
            return .string(value)
        }
        variables["NSStringLocalizedFormatKey"] = positional(value)
        return .dict(variables)
    }

    /// stringsdict variables for `%#@name@` substitutions (Xcode writes `%arg` for the argument).
    private static func substitutionVariables(_ substitutions: [String: Any]) -> [String: Any] {
        var variables: [String: Any] = [:]
        for (name, rawSubstitution) in substitutions {
            guard let substitution = rawSubstitution as? [String: Any],
                  let variations = substitution["variations"] as? [String: Any],
                  let plural = variations["plural"] as? [String: Any]
            else { continue }
            let argNum = substitution["argNum"] as? Int
            let specifier = substitution["formatSpecifier"] as? String ?? "lld"
            let argument = argNum.map { "%\($0)$\(specifier)" } ?? "%\(specifier)"
            var rule: [String: Any] = [
                "NSStringFormatSpecTypeKey": "NSStringPluralRuleType",
                "NSStringFormatValueTypeKey": specifier,
            ]
            for (category, variant) in plural {
                guard let value = stringValue(variant) else { continue }
                rule[category] = value.replacingOccurrences(of: "%arg", with: argument)
            }
            variables[name] = rule
        }
        return variables
    }

    private static func pluralRule(_ plural: [String: Any], positional: (String) -> String) -> [String: Any]? {
        var rule: [String: Any] = ["NSStringFormatSpecTypeKey": "NSStringPluralRuleType"]
        var specifier: String?
        for (category, variant) in plural {
            guard let value = stringValue(variant) else { continue }
            rule[category] = positional(value)
            if specifier == nil || category == "other" {
                specifier = firstFormatSpecifier(in: value) ?? specifier
            }
        }
        guard rule["other"] != nil else { return nil }
        rule["NSStringFormatValueTypeKey"] = specifier ?? "lld"
        return rule
    }

    private static func deviceRule(_ device: [String: Any], positional: (String) -> String) -> [String: Any]? {
        var rule: [String: Any] = [:]
        for (name, variant) in device {
            // Nested variations (e.g. device -> plural) use the variant's
            // "other" plural form; stringsdict can't nest a plural in a device rule.
            guard let value = stringValue(variant) ?? nestedOther(variant) else { continue }
            rule[name == "applewatch" ? "watch" : name] = positional(value)
        }
        if let other = rule.removeValue(forKey: "other") {
            for name in ["iphone", "ipad", "ipod", "mac", "appletv", "watch"] where rule[name] == nil {
                rule[name] = other
            }
        }
        return rule.isEmpty ? nil : rule
    }

    private static func stringValue(_ node: Any) -> String? {
        guard let unit = (node as? [String: Any])?["stringUnit"] as? [String: Any],
              let value = unit["value"] as? String
        else { return nil }
        return value
    }

    private static func nestedOther(_ node: Any) -> String? {
        guard let variations = (node as? [String: Any])?["variations"] as? [String: Any],
              let plural = variations["plural"] as? [String: Any],
              let other = plural["other"]
        else { return nil }
        return stringValue(other)
    }

    /// The length modifier and conversion of the first printf-style specifier,
    /// e.g. `lld` for `"%lld items"` or `@` for `"%1$@"`.
    static func firstFormatSpecifier(in format: String) -> String? {
        let scalars = Array(format.unicodeScalars)
        var index = 0
        while index < scalars.count {
            guard scalars[index] == "%" else { index += 1; continue }
            index += 1
            guard index < scalars.count else { return nil }
            if scalars[index] == "%" { index += 1; continue }
            // positional argument: digits followed by '$'
            var lookahead = index
            while lookahead < scalars.count, ("0"..."9").contains(scalars[lookahead]) { lookahead += 1 }
            if lookahead < scalars.count, scalars[lookahead] == "$" { index = lookahead + 1 }
            // `%#@var@` is a stringsdict variable reference, not an argument specifier
            if index + 1 < scalars.count, scalars[index] == "#", scalars[index + 1] == "@" {
                index += 2
                while index < scalars.count, scalars[index] != "@" { index += 1 }
                index += 1
                continue
            }
            // flags, width, precision
            while index < scalars.count, "-+ #0123456789.*'".unicodeScalars.contains(scalars[index]) { index += 1 }
            var specifier = ""
            while index < scalars.count, "hlqLztj".unicodeScalars.contains(scalars[index]) {
                specifier.unicodeScalars.append(scalars[index])
                index += 1
            }
            guard index < scalars.count else { return nil }
            let conversion = scalars[index]
            if "diouxXfFeEgGaAcsSp@".unicodeScalars.contains(conversion) {
                specifier.unicodeScalars.append(conversion)
                return specifier
            }
            // anything unknown: keep scanning
        }
        return nil
    }

    private static func existingDictionary(at url: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = plist as? [String: Any]
        else { return [:] }
        return dict
    }
}

public struct StringCatalogError: Error, CustomStringConvertible {
    public var description: String
    init(_ description: String) { self.description = "Invalid string catalog: \(description)" }
}
