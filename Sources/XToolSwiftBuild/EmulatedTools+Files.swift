#if !canImport(Subprocess)
import Foundation
import XEmulatedTools

// The small Unix tools that SwiftBuild uses, for iOS, where programs can't be started.

/// `mkdir -p <folder>...`
struct MakeDirectoryTool: EmulatedTool {
    var name: String { "mkdir" }

    func execute(
        commandLine: [String], workingDirectory: String?, environment: [String: String]
    ) async throws -> EmulatedToolResult {
        for path in commandLine.operands(in: workingDirectory) {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        }
        return .success
    }
}

/// `touch -c <file>...`
struct TouchTool: EmulatedTool {
    var name: String { "touch" }

    func execute(
        commandLine: [String], workingDirectory: String?, environment: [String: String]
    ) async throws -> EmulatedToolResult {
        let onlyExisting = commandLine.contains("-c")
        for path in commandLine.operands(in: workingDirectory) {
            if FileManager.default.fileExists(atPath: path.path) {
                try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path)
            } else if !onlyExisting {
                try Data().write(to: path)
            }
        }
        return .success
    }
}

/// `ln -sfh <target> <link>`
struct LinkFileTool: EmulatedTool {
    var name: String { "ln" }

    func execute(
        commandLine: [String], workingDirectory: String?, environment: [String: String]
    ) async throws -> EmulatedToolResult {
        let operands = commandLine.dropFirst().filter { !$0.hasPrefix("-") }
        guard operands.count == 2, commandLine.contains(where: { $0.hasPrefix("-") && $0.contains("s") }) else {
            return .failure("ln: xtool can't do \(commandLine.dropFirst().joined(separator: " "))")
        }
        let link = [operands[1]].paths(in: workingDirectory)[0]
        // unlike fileExists, this doesn't follow the link
        if (try? FileManager.default.attributesOfItem(atPath: link.path)) != nil {
            try FileManager.default.removeItem(at: link)
        }
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: operands[0])
        return .success
    }
}

/// `chmod`: apps on iOS own all of their files, and can't run any, so there's nothing to change.
struct IgnoredPermissionsTool: EmulatedTool {
    var name: String { "chmod" }

    func execute(
        commandLine: [String], workingDirectory: String?, environment: [String: String]
    ) async throws -> EmulatedToolResult {
        .success
    }
}

extension [String] {
    /// The paths in a command line without options that take a value
    fileprivate func operands(in directory: String?) -> [URL] {
        dropFirst().filter { !$0.hasPrefix("-") }.paths(in: directory)
    }

    fileprivate func paths(in directory: String?) -> [URL] {
        let base = directory.map { URL(fileURLWithPath: $0, isDirectory: true) }
        return map { URL(fileURLWithPath: $0, relativeTo: base).absoluteURL }
    }
}
#endif
