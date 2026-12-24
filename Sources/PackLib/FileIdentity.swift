import Foundation

extension URL {
    /// The file's path, size and date: changes whenever the file is replaced.
    var fileIdentity: String {
        let file = resolvingSymlinksInPath()
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(file.path) \(size) \(date)"
    }
}
