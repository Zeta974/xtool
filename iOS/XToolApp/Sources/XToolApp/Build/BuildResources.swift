import Foundation

/// SwiftBuild's descriptions of its tools, which come with the build engine, with a change for iPhones.
enum BuildResources {
    /// Copying a library into an app also removes its bitcode, with a program that iOS can't start.
    /// Xcode hasn't made bitcode since version 14, so there's nothing to remove.
    private static let changedFile = "PBXCp.xcspec"
    private static var removesBitcode: Regex<(Substring, Substring, Substring)> {
        #/("<<otherwise>>" = \()\s*"-bitcode-strip",\s*"\$\(value\)"\s*(\);)/#
    }

    /// Makes a folder like the engine's, with links to what stays the same.
    ///
    /// Again for each build, because updates of xtool move the engine.
    static func prepare(from engine: URL, in folder: URL) throws {
        let files = FileManager.default
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for bundle in try files.contentsOfDirectory(at: engine, includingPropertiesForKeys: nil)
        where ["bundle", "resources"].contains(bundle.pathExtension) {
            let copy = folder.appendingPathComponent(bundle.lastPathComponent, isDirectory: true)
            guard files.fileExists(atPath: bundle.appendingPathComponent(changedFile).path) else {
                try files.createSymbolicLink(at: copy, withDestinationURL: bundle)
                continue
            }
            try files.copyItem(at: bundle, to: copy)
            let file = copy.appendingPathComponent(changedFile)
            let text = try String(contentsOf: file, encoding: .utf8)
            try files.removeItem(at: file)
            try Data(text.replacing(removesBitcode) { "\($0.1)\($0.2)" }.utf8).write(to: file)
        }
    }
}
