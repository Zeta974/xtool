import Foundation

/// Reads a file that comes with this package.
public func readNote() -> String? {
    guard let file = Bundle.module.url(forResource: "note", withExtension: "txt") else { return nil }
    return try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
}
