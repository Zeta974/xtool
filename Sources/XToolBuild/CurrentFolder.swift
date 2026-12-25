import Foundation

/// Finds out whether a tool needs its folder to be the process's current one, which only one folder can be.
///
/// Xcode's command lines name all files by their whole path. What's left is the folder itself, which
/// compilers write into debug information. An option gives it to them as well.
enum CurrentFolder {
    /// Options that name the folder already
    private static let clangOptions = ["-fdebug-compilation-dir", "-ffile-compilation-dir"]

    /// - Returns: The arguments for a tool that can run in any folder, or nil if it can't
    static func independent(_ arguments: [String], tool: String, folder: String) -> [String]? {
        guard folder.hasPrefix("/"), !arguments.contains(where: { $0.hasPrefix("-working-directory") }),
              !writesRelative(arguments),
              !arguments.contains(where: { isRelative($0, in: folder) || listsRelative($0, in: folder) }),
              !lists(in: arguments).contains(where: { hasRelativeLine($0, in: folder) })
        else { return nil }
        if tool == "swift-frontend" {
            // swift-driver adds it whenever there's debug information.
            let hasDebugInfo = arguments.contains { $0 == "-g" || $0.hasPrefix("-gline") || $0.hasPrefix("-gdwarf") }
            return !hasDebugInfo || arguments.contains("-file-compilation-dir") ? arguments : nil
        }
        guard tool.hasPrefix("clang"), arguments.first != "-cc1", arguments.contains("-c") else { return arguments }
        // These have more options of their own for this.
        guard !arguments.contains(where: { $0.hasPrefix("-fprofile") || $0.hasPrefix("-fcoverage") }) else { return nil }
        if arguments.contains(where: { argument in clangOptions.contains { argument.hasPrefix($0) } }) { return arguments }
        return arguments + ["-fdebug-compilation-dir=\(folder)"]
    }

    /// Whether a new file goes to the current folder
    private static func writesRelative(_ arguments: [String]) -> Bool {
        zip(arguments, arguments.dropFirst()).contains { option, value in
            (["-o", "-MF", "--serialize-diagnostics"].contains(option) || option.hasPrefix("-emit-") && option.hasSuffix("-path"))
                && !value.hasPrefix("/") && value != "-"
        }
    }

    /// Whether an argument may name a file without its whole path. Any part that exists in the folder counts.
    private static func isRelative(_ argument: String, in folder: String) -> Bool {
        guard !argument.hasPrefix("/") else { return false }
        var candidates = [Substring(argument)]
        // -Iinclude, and --option=file
        if argument.hasPrefix("-") { candidates = [argument.dropFirst(2)] }
        if let equals = argument.firstIndex(of: "=") { candidates.append(argument[argument.index(after: equals)...]) }
        return candidates.contains { name in
            !name.isEmpty && !name.hasPrefix("/") && !name.hasPrefix("-")
                && FileManager.default.fileExists(atPath: "\(folder)/\(name)")
        }
    }

    /// Whether an argument is a response file with such arguments
    private static func listsRelative(_ argument: String, in folder: String) -> Bool {
        guard argument.hasPrefix("@/") else { return false }
        guard let text = try? String(contentsOfFile: String(argument.dropFirst()), encoding: .utf8) else { return true }
        return text.split(whereSeparator: \.isWhitespace).contains {
            let word = $0.trimmingCharacters(in: ["\"", "'"])
            return word.hasPrefix("-working-directory") || isRelative(word, in: folder)
        }
    }

    /// Files with one path per line
    private static func lists(in arguments: [String]) -> [String] {
        zip(arguments, arguments.dropFirst()).compactMap { option, value in
            option.hasSuffix("filelist") ? value : nil
        }
    }

    private static func hasRelativeLine(_ list: String, in folder: String) -> Bool {
        guard let text = try? String(contentsOfFile: list, encoding: .utf8) else { return true }
        return text.split(whereSeparator: \.isNewline).contains { !$0.hasPrefix("/") }
    }
}
