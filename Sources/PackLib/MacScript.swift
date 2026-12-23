import Foundation

/// Adapts macOS shell scripts (Run Script phases, CocoaPods' generated scripts) to hosts that
/// don't have macOS's shells and tools at their usual paths.
package enum MacScript {
    /// Runs a script file adapted by this type; stands in for its `#!` line.
    package static let runnerName = "xtool-run-script"

    /// macOS paths of tools that xtool stands in for, found through `PATH` here.
    static let toolPaths = [
        "/usr/libexec/PlistBuddy",
        "/usr/bin/xcrun",
        "/usr/bin/codesign",
        "/usr/bin/lipo",
        "/usr/bin/ditto",
        "/usr/local/bin/carthage",
        "/opt/homebrew/bin/carthage",
    ]

    /// The script with macOS tool paths replaced by names to look up in `PATH`, and with the
    /// `.sh` files it runs directly (like CocoaPods' phases do) started through `runnerName`.
    package static func adapt(_ script: String) -> String {
        var result = script
        for path in toolPaths {
            // Not when it's the end of a longer path, like "$DEVELOPER_DIR/usr/bin/xcrun".
            let pattern = #"(?<![\w}~.\-/])"# + NSRegularExpression.escapedPattern(for: path) + #"(?![\w/.\-])"#
            result = replace(pattern, in: result, with: (path as NSString).lastPathComponent)
        }
        let file = #""[^"\n]+\.sh"|'[^'\n]+\.sh'|(?:\$\{?\w+\}?|[~.\w\-]*)/[^\s"'=;|&()<>#]*\.sh"#
        return replace(#"(?m)^([ \t]*)("# + file + #")(?=\s|;|$)"#, in: result, with: "$1\(runnerName) $2")
    }

    private static func replace(_ pattern: String, in string: String, with template: String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return string }
        return expression.stringByReplacingMatches(
            in: string,
            range: NSRange(string.startIndex..., in: string),
            withTemplate: template
        )
    }

    /// The command that runs scripts whose `#!` line (or shell path) is `shebang`.
    ///
    /// macOS's `/bin/sh` is bash, and build scripts rely on that (`set -o pipefail`, arrays),
    /// so `sh` becomes bash wherever it's installed. A shell that isn't at its path is looked
    /// up by name in `PATH`. `nil` when there is no such program.
    package static func interpreter(shebang: String, path: String) -> [String]? {
        var words = shebang.split(separator: " ").map(String.init)
        if words.isEmpty { words = ["/bin/sh"] }
        var program = words.removeFirst()
        if (program as NSString).lastPathComponent == "env" {
            if words.first == "-S" { words.removeFirst() }
            guard !words.isEmpty else { return nil }
            program = words.removeFirst()
        }
        func find(_ name: String) -> String? {
            path.split(separator: ":")
                .map { URL(fileURLWithPath: String($0)).appendingPathComponent(name).path }
                .first { FileManager.default.isExecutableFile(atPath: $0) }
        }
        let name = (program as NSString).lastPathComponent
        if name == "sh", let bash = find("bash") {
            return [bash] + words
        }
        if program.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: program) {
            return [program] + words
        }
        return find(name).map { [$0] + words }
    }

    /// Whether `interpreter` runs shell scripts, which `adapt` understands.
    package static func isShell(_ interpreter: String) -> Bool {
        ["sh", "bash", "zsh", "dash", "ksh"].contains((interpreter as NSString).lastPathComponent)
    }

    /// The command that runs the script file `path`, adapted. `$0` stays the file's own path.
    package static func command(
        file path: String,
        arguments: [String],
        searchPath: String
    ) throws -> [String] {
        let contents = try String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8)
        let firstLine = contents.prefix { !$0.isNewline }
        let shebang = firstLine.hasPrefix("#!") ? String(firstLine.dropFirst(2)) : "/bin/sh"
        guard let interpreter = interpreter(shebang: shebang, path: searchPath) else {
            throw StringError("\(path) needs \(shebang.trimmingCharacters(in: .whitespaces)), which isn't installed")
        }
        let script = adapt(contents)
        // Linux limits one argument to 128 KB. Run longer scripts from their file.
        guard isShell(interpreter[0]), script.utf8.count < 100_000 else {
            return interpreter + [path] + arguments
        }
        return interpreter + ["-c", script, path] + arguments
    }
}
