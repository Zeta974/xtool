import Foundation

/// Finds the picture of an app's icon in the files of its target.
struct AppIconFinder {
    var objects: [String: [String: Any]]
    /// The `.xcodeproj`
    var project: URL
    /// The project in `objects`
    var root: [String: Any]

    func icon(_ name: String, of target: [String: Any]) -> URL? {
        let folders = folders(of: target)
        for folder in folders {
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                if file.lastPathComponent == "\(name).appiconset", let icon = largestPicture(in: file) { return icon }
            }
        }
        return nil
    }

    /// The asset catalogs of a target, and the folders whose files are all part of it
    private func folders(of target: [String: Any]) -> [URL] {
        let phases = strings(target["buildPhases"]).compactMap { objects[$0] }
            .filter { $0["isa"] as? String == "PBXResourcesBuildPhase" }
        let files = phases.flatMap { strings($0["files"]) }.compactMap { objects[$0]?["fileRef"] as? String }
        let paths = paths()
        return (files + strings(target["fileSystemSynchronizedGroups"])).compactMap { id in
            guard let path = paths[id] else { return nil }
            let isFolder = objects[id]?["isa"] as? String == "PBXFileSystemSynchronizedRootGroup"
            return isFolder || path.pathExtension == "xcassets" ? path : nil
        }
    }

    /// Where the project's groups and files are
    private func paths() -> [String: URL] {
        var base = project.deletingLastPathComponent()
        if let folder = root["projectDirPath"] as? String, !folder.isEmpty { base.appendPathComponent(folder) }
        var paths: [String: URL] = [:]
        var next = (root["mainGroup"] as? String).map { [($0, base)] } ?? []
        while let (id, parent) = next.popLast() {
            guard paths[id] == nil, let object = objects[id] else { continue }
            let folder = object["sourceTree"] as? String == "SOURCE_ROOT" ? base : parent
            let path = (object["path"] as? String).map { folder.appendingPathComponent($0) } ?? folder
            paths[id] = path
            next += strings(object["children"]).map { ($0, path) }
        }
        return paths
    }

    private func strings(_ value: Any?) -> [String] { value as? [String] ?? [] }

    private func largestPicture(in set: URL) -> URL? {
        func size(_ file: URL) -> Int { (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        struct Contents: Decodable {
            struct Image: Decodable {
                struct Appearance: Decodable {}
                var filename: String?
                var appearances: [Appearance]?
            }
            var images: [Image]?
        }
        let data = try? Data(contentsOf: set.appendingPathComponent("Contents.json"))
        let images = data.flatMap { try? JSONDecoder().decode(Contents.self, from: $0) }?.images ?? []
        // Not the dark or tinted ones
        return images.filter { $0.appearances == nil }.compactMap(\.filename)
            .map { set.appendingPathComponent($0) }
            .max { size($0) < size($1) }
    }
}
