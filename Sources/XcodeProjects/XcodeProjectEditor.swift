import Foundation
private import XcodeProj

/// Small edits to an `.xcodeproj`, made as text so the rest of the file (formatting,
/// comments, object order) stays exactly as Xcode wrote it.
public enum XcodeProjectEditor {
    /// Sets a build setting on every configuration of a target, like editing it in
    /// Xcode's Build Settings tab. Configurations that already have the setting keep it.
    public static func setBuildSetting(
        _ key: String,
        to value: String,
        target targetName: String,
        in project: URL
    ) throws {
        let pbxprojURL = project.appendingPathComponent("project.pbxproj")
        var text = try String(contentsOf: pbxprojURL, encoding: .utf8)
        let pbxproj = try PBXProj(data: Data(text.utf8))
        guard let target = pbxproj.nativeTargets.first(where: { $0.name == targetName }) else {
            throw XcodeBuildGraphError("\(project.lastPathComponent) has no target named '\(targetName)'.")
        }
        let configurations = target.buildConfigurationList?.buildConfigurations ?? []
        guard !configurations.isEmpty else {
            throw XcodeBuildGraphError("Target '\(targetName)' has no build configurations.")
        }
        for configuration in configurations where configuration.buildSettings[key] == nil {
            text = try insert(key, value: value, intoConfiguration: configuration.uuid, of: text)
        }
        try Data(text.utf8).write(to: pbxprojURL, options: .atomic)
    }

    /// Adds `key = value;` to the `buildSettings` of the object `uuid`, keeping the keys
    /// sorted as Xcode does.
    static func insert(_ key: String, value: String, intoConfiguration uuid: String, of text: String) throws -> String {
        let definition = try Regex("\(uuid)( /\\*[^*]*\\*/)? = \\{")
        guard let object = text.firstRange(of: definition),
              let settings = text.range(of: "buildSettings = {", range: object.upperBound..<text.endIndex),
              var lineEnd = text[settings.upperBound...].firstIndex(of: "\n") else {
            throw XcodeBuildGraphError("Could not find the build settings of configuration \(uuid).")
        }
        // Indent like the line that opens the dictionary, one level deeper.
        let lineStart = text[..<settings.lowerBound].lastIndex(of: "\n").map(text.index(after:)) ?? text.startIndex
        let indent = text[lineStart..<settings.lowerBound].prefix { $0 == "\t" || $0 == " " }
        // Skip the settings that sort before the new one.
        while let next = text[text.index(after: lineEnd)...].firstIndex(of: "\n") {
            let line = text[text.index(after: lineEnd)..<next].trimmingCharacters(in: .whitespaces)
            let existing = line.split(separator: " ", maxSplits: 1).first.map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            } ?? ""
            guard line.contains(" = "), !line.hasPrefix("};"), existing < key else { break }
            lineEnd = next
        }
        var result = text
        result.insert(contentsOf: "\n\(indent)\t\(key) = \(quoted(value));", at: lineEnd)
        return result
    }

    /// Quotes a value the way Xcode does when it isn't a plain word or path.
    static func quoted(_ value: String) -> String {
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_$/:.-"))
        if !value.isEmpty, value.unicodeScalars.allSatisfy(plain.contains) {
            return value
        }
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
