import Foundation

/// The files in a repo that an app can be built from.
enum ProjectFiles {
    private static let skipped: Set = ["Pods", "Carthage", "node_modules", "DerivedData", "build", "xtool"]

    /// Paths of Xcode projects, workspaces, XcodeGen specs and xtool packages, closest to the top first.
    static func find(in folder: URL, depth: Int = 5) -> [String] {
        find(in: folder, path: "", depth: depth).sorted {
            let depths = ($0.split(separator: "/").count, $1.split(separator: "/").count)
            return depths.0 == depths.1 ? $0 < $1 : depths.0 < depths.1
        }
    }

    private static func find(in folder: URL, path: String, depth: Int) -> [String] {
        let files = FileManager.default
        let names = Set((try? files.contentsOfDirectory(atPath: folder.path)) ?? [])
        var found = projects(among: names).map { path + $0 }
        guard depth > 1 else { return found }
        for name in names where !name.hasPrefix(".") && !skipped.contains(name) && !name.contains(".") {
            let child = folder.appendingPathComponent(name, isDirectory: true)
            // Not through links, which can lead back up.
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            found += find(in: child, path: "\(path)\(name)/", depth: depth - 1)
        }
        return found
    }

    /// What to build in one folder.
    private static func projects(among names: Set<String>) -> [String] {
        // An xtool.yml is there for xtool, so it goes before other ways to build the same app.
        if names.isSuperset(of: ["Package.swift", "xtool.yml"]) { return ["Package.swift"] }
        // The .xcodeproj comes from the spec, and a workspace contains its projects.
        for spec in ["project.yml", "project.yaml"] where names.contains(spec) { return [spec] }
        for type in [".xcworkspace", ".xcodeproj"] {
            let matches = names.filter { $0.hasSuffix(type) }.sorted()
            if !matches.isEmpty { return matches }
        }
        return []
    }
}
