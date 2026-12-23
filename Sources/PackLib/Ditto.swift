import Foundation

/// A stand-in for macOS's `ditto`, which build scripts use to copy files and folders (XcodeGen
/// adds such a script to every static library with Swift code). Doesn't make or unpack archives.
package struct Ditto {
    package struct Failure: Error, CustomStringConvertible {
        package var description: String
    }

    /// Options without a value that make no difference here: Linux has no resource forks,
    /// quarantine, or HFS+ compression, and the order of copying isn't visible.
    private static let ignoredOptions: Set<String> = [
        "-v", "-V", "-X", "--rsrc", "--norsrc", "--extattr", "--noextattr", "--qtn", "--noqtn",
        "--acl", "--noacl", "--nocache", "--hfsCompression", "--nohfsCompression",
        "--preserveHFSCompression", "--nopreserveHFSCompression", "--persistRootless",
        "--nopersistRootless", "--clone", "--noclone",
    ]

    private let fileManager = FileManager.default

    package init() {}

    /// Copies like `ditto <arguments>`, with paths relative to `directory`.
    package func run(arguments: [String], directory: URL) throws {
        var architectures: [String] = []
        var paths: [String] = []
        var remaining = arguments[...]
        while let argument = remaining.popFirst() {
            if argument == "--arch" {
                guard let value = remaining.popFirst() else { throw Failure(description: "--arch needs a value") }
                architectures.append(value)
            } else if !argument.hasPrefix("-") {
                paths.append(argument)
            } else if !Self.ignoredOptions.contains(argument) {
                throw Failure(description: "xtool's ditto doesn't support \(argument)")
            }
        }
        guard paths.count >= 2, let last = paths.popLast() else {
            throw Failure(description: "expected a source and a destination")
        }

        func resolve(_ path: String) -> URL {
            path.hasPrefix("/") ? URL(fileURLWithPath: path) : directory.appendingPathComponent(path)
        }
        let destination = resolve(last)
        for path in paths {
            // A source that is itself a link stands for what it points to; links inside are kept.
            let source = resolve(path).resolvingSymlinksInPath()
            guard let type = type(of: source) else {
                throw Failure(description: "can't get real path for source '\(path)'")
            }
            if type == .typeDirectory {
                try copyDirectory(source, to: destination, architectures: architectures)
            } else {
                // A file goes into a folder that exists, or gets the destination's name.
                let intoFolder = paths.count > 1 || last.hasSuffix("/") || isDirectory(destination)
                let target = intoFolder ? destination.appendingPathComponent(resolve(path).lastPathComponent) : destination
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try copyFile(source, to: target, architectures: architectures)
            }
        }
    }

    /// Merges the contents of `source` into `destination`.
    private func copyDirectory(_ source: URL, to destination: URL, architectures: [String]) throws {
        // Listed first, in case the destination is inside the source.
        let names = try fileManager.contentsOfDirectory(atPath: source.path).sorted()
        if let existing = type(of: destination), existing != .typeDirectory, !isDirectory(destination) {
            throw Failure(description: "\(destination.path): Not a directory")
        }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        for name in names {
            let item = source.appendingPathComponent(name)
            let target = destination.appendingPathComponent(name)
            if type(of: item) == .typeDirectory {
                try copyDirectory(item, to: target, architectures: architectures)
            } else {
                try copyFile(item, to: target, architectures: architectures)
            }
        }
        try copyAttributes(from: source, to: destination)
    }

    /// Copies a file or a link, replacing what's there.
    private func copyFile(_ source: URL, to destination: URL, architectures: [String]) throws {
        if let existing = type(of: destination) {
            guard existing != .typeDirectory else {
                throw Failure(description: "\(destination.path): Is a directory")
            }
            guard destination.resolvingSymlinksInPath().path != source.resolvingSymlinksInPath().path else { return }
            try fileManager.removeItem(at: destination)
        }
        if type(of: source) == .typeSymbolicLink {
            let target = try fileManager.destinationOfSymbolicLink(atPath: source.path)
            try fileManager.createSymbolicLink(atPath: destination.path, withDestinationPath: target)
            return
        }
        try fileManager.copyItem(at: source, to: destination)
        try thin(destination, to: architectures)
        try copyAttributes(from: source, to: destination)
    }

    /// Leaves only `architectures` in a universal binary, as `--arch` asks.
    private func thin(_ file: URL, to architectures: [String]) throws {
        guard !architectures.isEmpty,
              let contents = try? Lipo.parse(Data(contentsOf: file), path: file.path), contents.isFat else { return }
        let present = contents.slices.map(\.architecture)
        let kept = present.filter(architectures.contains)
        guard !kept.isEmpty, kept.count < present.count else { return }
        let options = kept.count == 1 ? ["-thin", kept[0]] : kept.flatMap { ["-extract", $0] }
        _ = try Lipo().run(
            arguments: options + [file.path, "-output", file.path],
            directory: file.deletingLastPathComponent()
        )
    }

    private func copyAttributes(from source: URL, to destination: URL) throws {
        let attributes = try fileManager.attributesOfItem(atPath: source.path)
        try fileManager.setAttributes(
            attributes.filter { $0.key == .posixPermissions || $0.key == .modificationDate },
            ofItemAtPath: destination.path
        )
    }

    /// The type of the item itself, not of what a link points to.
    private func type(of url: URL) -> FileAttributeType? {
        (try? fileManager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
