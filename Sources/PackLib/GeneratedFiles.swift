import Foundation

/// Regenerates folders of generated files without touching the ones that come out the same.
///
/// xtool writes the Swift packages it builds (their manifests, stubs and links to sources) from
/// scratch each time. The build system recognizes changed files by their inode and modification
/// date, so a rewritten file is compiled, and the app linked, again even if its contents are the same.
enum GeneratedFiles {
    private static let previousName = ".xtool-previous"

    /// Runs `generate`, which writes `names` (files or folders) into `directory` from scratch.
    /// Whatever comes out exactly as it was before keeps its original file.
    static func regenerate<T>(_ names: [String], in directory: URL, _ generate: () throws -> T) throws -> T {
        let fileManager = FileManager.default
        let previous = directory.appendingPathComponent(previousName, isDirectory: true)
        // left behind if xtool was interrupted
        try? fileManager.removeItem(at: previous)
        try fileManager.createDirectory(at: previous, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: previous) }
        for name in names where type(of: directory.appendingPathComponent(name)) != nil {
            try fileManager.moveItem(
                at: directory.appendingPathComponent(name),
                to: previous.appendingPathComponent(name)
            )
        }

        let result = try generate()
        for name in names {
            try keepUnchanged(directory.appendingPathComponent(name), previous: previous.appendingPathComponent(name))
        }
        return result
    }

    /// Puts `previous` back in place of `current` if they are the same, or else as many of
    /// their contents as possible.
    private static func keepUnchanged(_ current: URL, previous: URL) throws {
        let fileManager = FileManager.default
        if isSame(current, previous) {
            try fileManager.removeItem(at: current)
            try fileManager.moveItem(at: previous, to: current)
        } else if type(of: current) == .typeDirectory, type(of: previous) == .typeDirectory {
            for name in try fileManager.contentsOfDirectory(atPath: current.path) {
                try keepUnchanged(current.appendingPathComponent(name), previous: previous.appendingPathComponent(name))
            }
        }
    }

    private static func isSame(_ lhs: URL, _ rhs: URL) -> Bool {
        let fileManager = FileManager.default
        guard let type = type(of: lhs), type == self.type(of: rhs) else { return false }
        switch type {
        case .typeSymbolicLink:
            let destination = try? fileManager.destinationOfSymbolicLink(atPath: lhs.path)
            return destination != nil && destination == (try? fileManager.destinationOfSymbolicLink(atPath: rhs.path))
        case .typeRegular:
            return permissions(of: lhs) == permissions(of: rhs)
                && fileManager.contentsEqual(atPath: lhs.path, andPath: rhs.path)
        case .typeDirectory:
            guard let names = try? fileManager.contentsOfDirectory(atPath: lhs.path),
                  let otherNames = try? fileManager.contentsOfDirectory(atPath: rhs.path),
                  Set(names) == Set(otherNames) else { return false }
            return names.allSatisfy { isSame(lhs.appendingPathComponent($0), rhs.appendingPathComponent($0)) }
        default:
            return false
        }
    }

    /// The type of the item itself (links aren't followed); `nil` if there is none.
    private static func type(of url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    private static func permissions(of url: URL) -> NSNumber? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber
    }
}
