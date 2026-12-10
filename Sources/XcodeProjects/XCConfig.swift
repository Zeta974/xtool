import Foundation

/// Reads `.xcconfig` files and merges build-setting levels the way Xcode does.
public enum XCConfig {
    /// Reads the settings in an `.xcconfig` file, following `#include`s.
    ///
    /// Conditional assignments (`KEY[sdk=iphoneos*] = ...`) are kept when they apply to an
    /// iOS device build in `configuration`, and dropped otherwise.
    public static func read(_ url: URL, configuration: String) throws -> [String: String] {
        var settings: [String: String] = [:]
        var visiting: Set<URL> = []
        try read(url, configuration: configuration, into: &settings, visiting: &visiting, optional: false)
        return settings
    }

    public static func parse(_ contents: String, relativeTo base: URL, configuration: String) throws -> [String: String] {
        var settings: [String: String] = [:]
        var visiting: Set<URL> = []
        try parse(contents, base: base, configuration: configuration, into: &settings, visiting: &visiting)
        return settings
    }

    private static func read(
        _ url: URL,
        configuration: String,
        into settings: inout [String: String],
        visiting: inout Set<URL>,
        optional: Bool
    ) throws {
        let url = url.standardizedFileURL
        guard visiting.insert(url).inserted else { return }
        defer { visiting.remove(url) }
        let contents: String
        do {
            contents = try String(contentsOf: url, encoding: .utf8)
        } catch {
            if optional { return }
            throw XcodeBuildGraphError("Could not read the build settings file \(url.path): \(error)")
        }
        try parse(
            contents,
            base: url.deletingLastPathComponent(),
            configuration: configuration,
            into: &settings,
            visiting: &visiting
        )
    }

    private static func parse(
        _ contents: String,
        base: URL,
        configuration: String,
        into settings: inout [String: String],
        visiting: inout Set<URL>
    ) throws {
        for rawLine in contents.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var line = Substring(rawLine).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#include") {
                let optional = line.hasPrefix("#include?")
                guard let open = line.firstIndex(of: "\""),
                      let close = line[line.index(after: open)...].firstIndex(of: "\"")
                else { continue }
                let path = String(line[line.index(after: open)..<close])
                let included = path.hasPrefix("/")
                    ? URL(fileURLWithPath: path)
                    : base.appendingPathComponent(path)
                try read(included, configuration: configuration, into: &settings, visiting: &visiting, optional: optional)
                continue
            }
            // Like Xcode, `//` always starts a comment (URLs are written `https:/$()/host`).
            if let comment = line.range(of: "//") {
                line = line[..<comment.lowerBound].trimmingCharacters(in: .whitespaces)
            }
            if line.hasSuffix(";") { line.removeLast() }
            guard let (key, value) = assignment(in: line, configuration: configuration) else { continue }
            settings[key] = inherit(value, from: settings[key])
        }
    }

    /// Splits `KEY[cond=value] = value` into the key and value, or returns nil if the line
    /// isn't an assignment or its conditions don't hold.
    private static func assignment(in line: String, configuration: String) -> (String, String)? {
        let key = line.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        guard !key.isEmpty else { return nil }
        var rest = line[key.endIndex...]
        var conditions = ""
        while rest.first == "[", let close = rest.firstIndex(of: "]") {
            conditions += rest[...close]
            rest = rest[rest.index(after: close)...]
        }
        rest = rest.drop { $0 == " " || $0 == "\t" }
        guard rest.first == "=" else { return nil }
        if !conditions.isEmpty && !conditionsApply(conditions, configuration: configuration) {
            return nil
        }
        return (String(key), rest.dropFirst().trimmingCharacters(in: .whitespaces))
    }

    /// Whether conditions like `[sdk=iphoneos*][arch=*]` hold for an iOS device build.
    static func conditionsApply(_ conditions: String, configuration: String) -> Bool {
        var rest = Substring(conditions)
        while let open = rest.firstIndex(of: "["), let close = rest.firstIndex(of: "]"), open < close {
            let condition = rest[rest.index(after: open)..<close]
            rest = rest[rest.index(after: close)...]
            let parts = condition.split(separator: "=", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 2 else { continue }
            let candidates: [String] = switch parts[0] {
            case "sdk": ["iphoneos", "iphoneos26.0"]
            case "arch": ["arm64"]
            case "config": [configuration]
            case "variant": ["normal"]
            default: []
            }
            guard candidates.contains(where: { glob(parts[1], matches: $0) }) else { return false }
        }
        return true
    }

    private static func glob(_ pattern: String, matches value: String) -> Bool {
        if pattern == "*" { return true }
        if pattern.hasSuffix("*") { return value.hasPrefix(pattern.dropLast()) }
        return pattern == value
    }

    /// Replaces `$(inherited)` in `value` with the setting's value from the level below.
    public static func inherit(_ value: String, from inherited: String?) -> String {
        guard value.contains("inherited") else { return value }
        let base = inherited ?? ""
        let replaced = value
            .replacingOccurrences(of: "$(inherited)", with: base)
            .replacingOccurrences(of: "${inherited}", with: base)
            .replacingOccurrences(of: "$inherited", with: base)
        return replaced.trimmingCharacters(in: .whitespaces)
    }

    /// Stacks build-setting levels, lowest first, resolving `$(inherited)` at each level.
    ///
    /// Conditional keys such as `OTHER_LDFLAGS[sdk=iphoneos*]` apply over the plain key of the
    /// same level when their conditions hold for an iOS device build in `configuration`.
    public static func merge(_ levels: [[String: String]], configuration: String) -> [String: String] {
        var result: [String: String] = [:]
        for level in levels {
            let plain = level.filter { !$0.key.contains("[") }
            for (key, value) in plain {
                result[key] = inherit(value, from: result[key])
            }
            for (key, value) in level.sorted(by: { $0.key < $1.key }) {
                guard let bracket = key.firstIndex(of: "["),
                      conditionsApply(String(key[bracket...]), configuration: configuration)
                else { continue }
                let base = key[..<bracket].trimmingCharacters(in: .whitespaces)
                result[base] = inherit(value, from: result[base])
            }
        }
        return result
    }
}
