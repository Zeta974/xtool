import Foundation

/// What SwiftPM remembers about the packages of a Package.swift app: `.build/workspace-state.json`.
enum PackageState {
    /// Corrects the paths in it after iOS moved the app's files, as it does when it updates the app.
    ///
    /// SwiftPM saves where each downloaded library is as a whole path, and doesn't check that
    /// it's still there.
    ///
    /// - Parameters:
    ///   - source: the repo's folder. Its last `depth` components are the same wherever the app's files are.
    ///   - project: the folder in it that has the project
    static func correctPaths(in source: URL, project: URL, depth: Int = 4) throws {
        let file = project.appendingPathComponent(".build/workspace-state.json")
        guard let old = try? Data(contentsOf: file) else { return }
        let source = source.standardizedFileURL
        let end = "/" + source.pathComponents.suffix(depth).joined(separator: "/")
        let state = corrected(try JSONSerialization.jsonObject(with: old), end: end, folder: source.path)
        let new = try JSONSerialization.data(
            withJSONObject: state, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        if new != old { try new.write(to: file, options: .atomic) }
    }

    private static func corrected(_ value: Any, end: String, folder: String) -> Any {
        switch value {
        case let values as [String: Any]:
            return values.mapValues { corrected($0, end: end, folder: folder) }
        case let values as [Any]:
            return values.map { corrected($0, end: end, folder: folder) }
        case let path as String where path.hasPrefix("/"):
            guard let place = (path + "/").range(of: end + "/") else { return path }
            return folder + path.dropFirst(path.distance(from: path.startIndex, to: place.upperBound) - 1)
        default:
            return value
        }
    }
}
