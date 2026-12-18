import Foundation

/// What Xcode does with a file by default, based on its type: compile it, copy it into the
/// bundle, or leave it alone. Used for folders whose files aren't listed one by one
/// (Xcode 16 synchronized folders, XcodeGen source paths).
enum SourceFileKind: Equatable {
    case source
    case resource
    case header
    case none

    static let sourceExtensions: Set<String> = [
        "swift", "m", "mm", "c", "cc", "cpp", "cxx", "s", "metal",
    ]

    /// Directories that Xcode treats as one file instead of a folder of files.
    static let packageExtensions: Set<String> = [
        "xcassets", "xcstrings", "bundle", "framework", "xcframework", "xcdatamodeld", "xcdatamodel",
        "xcmappingmodel", "mlpackage", "scnassets", "rcproject", "docc", "playground", "app", "appex",
        "storekit", "spritekit", "car", "momd", "storyboardc", "nib", "xcodeproj",
        "xcworkspace", "realitycomposerpro",
    ]

    static func of(_ url: URL) -> SourceFileKind {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent
        // Interface files and models are listed as sources in Xcode (they get compiled),
        // even though they end up as resources.
        switch ext {
        case "storyboard", "xib", "xcdatamodeld", "xcmappingmodel", "intentdefinition", "mlmodel",
             "mlpackage", "rcproject":
            return .resource
        case "docc", "playground", "xcodeproj", "xcworkspace", "md", "markdown", "xcconfig",
             "entitlements", "xcfilelist", "pch", "modulemap", "apns", "gpx", "xctestplan",
             "xcscheme", "swiftpm", "gitignore", "gitkeep", "orig", "rej", "yml", "yaml":
            return .none
        case "h", "hh", "hpp", "hxx", "inc":
            return .header
        default:
            break
        }
        if name == "Info.plist" || name.hasSuffix("-Info.plist") || name == ".DS_Store"
            || name == "Package.swift" || name == "Package.resolved" || name.hasPrefix(".") {
            return .none
        }
        if sourceExtensions.contains(ext) { return .source }
        return .resource
    }

    /// The files in `directory`, as Xcode would see them: package-like directories (asset
    /// catalogs, bundles, ...) are returned whole and not entered. Paths are sorted.
    static func enumerate(_ directory: URL, includeFolders explicitFolders: Set<String> = []) -> [URL] {
        var result: [URL] = []
        var pending = [directory]
        let fileManager = FileManager.default
        while let current = pending.popLast() {
            let children = (try? fileManager.contentsOfDirectory(
                at: current,
                includingPropertiesForKeys: [.isDirectoryKey]
            )) ?? []
            for child in children {
                let isDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if child.lastPathComponent.hasPrefix(".") { continue }
                let relative = relativePath(of: child, in: directory)
                // xtool's own output (built apps, the generated package) isn't part of the project.
                if isDirectory && Self.isXtoolOutput(child) { continue }
                if isDirectory
                    && !packageExtensions.contains(child.pathExtension.lowercased())
                    && !explicitFolders.contains(relative) {
                    pending.append(child)
                } else {
                    result.append(child)
                }
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    private static func isXtoolOutput(_ directory: URL) -> Bool {
        directory.lastPathComponent == "xtool" && [".xtool-xcode", ".xtool-tmp"].contains {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
    }

    static func relativePath(of url: URL, in directory: URL) -> String {
        let base = directory.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base) else { return path }
        return String(path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Where a resource at `relativePath` (inside a folder) lands in the bundle: files in
    /// `xx.lproj` folders keep their localization folder, everything else goes to the root.
    static func bundleDestination(forRelativePath relativePath: String) -> String {
        let components = relativePath.split(separator: "/")
        if components.count >= 2, components[components.count - 2].hasSuffix(".lproj") {
            return components.suffix(2).joined(separator: "/")
        }
        return String(components.last ?? Substring(relativePath))
    }
}
