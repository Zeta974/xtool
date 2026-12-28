import Foundation

/// Finds the functions and lines of source behind addresses in an app that was built here.
///
/// The app's files list the object files they were linked from, which have the lines.
public final class AppSymbols {
    public struct Place: Hashable, Sendable {
        public var function: String
        public var file: String?
        public var line: Int?
    }

    private struct Function {
        var name: String
        var range: Range<UInt64>
        var object: String?
    }

    private struct Binary {
        var textAddress: UInt64
        /// By address
        var functions: [Function]
    }

    private struct Object {
        var addresses: [String: UInt64]
        var lines: LineTable
    }

    private let app: URL
    private var binaries: [String: Binary?] = [:]
    private var objects: [String: Object?] = [:]

    /// - Parameter app: The .app that was built, or a folder that holds its files
    public init(app: URL) { self.app = app }

    /// - Parameter offset: How far after the start of the file's code the address is
    public func place(in image: String, offset: UInt64) -> Place? {
        guard let binary = binary(image) else { return nil }
        let address = binary.textAddress + offset
        let next = binary.functions.partitioningIndex { $0.range.lowerBound > address }
        guard next > 0, case let function = binary.functions[next - 1], function.range.contains(address) else { return nil }
        var place = Place(function: Self.demangle(function.name))
        if let object = function.object.flatMap(object), let start = object.addresses[function.name],
           let row = object.lines.row(at: start + address - function.range.lowerBound) {
            place.file = row.file
            place.line = row.line
        }
        return place
    }

    /// Where a line's code is in one of the app's files, as offsets from the start of its code.
    public func offsets(ofLine line: Int, in file: String, image: String) -> [UInt64] {
        guard let binary = binary(image) else { return [] }
        let paths = Set(binary.functions.compactMap(\.object))
        var offsets: Set<UInt64> = []
        for path in paths {
            guard let object = object(path) else { continue }
            let addresses = object.lines.addresses(ofLine: line, in: file)
            guard !addresses.isEmpty else { continue }
            for function in binary.functions where function.object == path {
                guard let start = object.addresses[function.name] else { continue }
                for address in addresses where address >= start && address - start < UInt64(function.range.count) {
                    offsets.insert(function.range.lowerBound + address - start - binary.textAddress)
                }
            }
        }
        return offsets.sorted()
    }

    /// Like Xcode: "EventsView.body.getter" rather than the name that the linker sees.
    static func demangle(_ name: String) -> String {
        // Mach-O puts an underscore before each name.
        let name = name.hasPrefix("_") ? String(name.dropFirst()) : name
        guard name.hasPrefix("$s") || name.hasPrefix("$S") else { return name }
        guard let result = swiftDemangle(name, name.utf8.count, nil, nil, 0) else { return name }
        defer { free(result) }
        return String(cString: result)
    }

    // MARK: - Files

    private func binary(_ image: String) -> Binary? {
        if let known = binaries[image] { return known }
        let binary = MachOFile(contentsOf: app.appendingPathComponent(image)).map(Self.read)
        binaries[image] = .some(binary)
        return binary
    }

    private static func read(_ file: MachOFile) -> Binary {
        var functions: [Function] = []
        var known: Set<UInt64> = []
        var object: String?
        var start: MachOFile.Symbol?
        for symbol in file.symbols where symbol.isStab {
            switch symbol.type {
            case 0x64: object = nil
            case 0x66: object = symbol.name
            case 0x24:
                if symbol.name.isEmpty, let function = start {
                    let range = function.value..<(function.value + symbol.value)
                    functions.append(Function(name: function.name, range: range, object: object))
                    known.insert(function.value)
                    start = nil
                } else {
                    start = symbol
                }
            default: break
            }
        }
        // Without debug information only the name is known, and the function lasts until the next one.
        let others = file.symbols.filter { $0.isDefined && !known.contains($0.value) }.sorted { $0.value < $1.value }
        let starts = (known + others.map(\.value)).sorted()
        for symbol in others {
            let next = starts.partitioningIndex { $0 > symbol.value }
            let end = next < starts.count ? starts[next] : symbol.value + 4096
            functions.append(Function(name: symbol.name, range: symbol.value..<end))
        }
        return Binary(textAddress: file.textAddress, functions: functions.sorted { $0.range.lowerBound < $1.range.lowerBound })
    }

    private func object(_ path: String) -> Object? {
        if let known = objects[path] { return known }
        let object = MachOFile(contentsOf: Self.current(path)).map { file in
            Object(
                addresses: Dictionary(
                    file.symbols.lazy.filter(\.isDefined).map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first }
                ),
                lines: LineTable(file)
            )
        }
        objects[path] = .some(object)
        return object
    }
}

extension AppSymbols {
    /// iOS moves an app's data to a new folder when the app is updated, but the paths in the build stay.
    private static func current(_ path: String) -> URL {
        let url = URL(fileURLWithPath: path)
        guard !FileManager.default.fileExists(atPath: path),
              let match = path.firstMatch(of: #/^.*/Containers/Data/Application/[^/]+//#)
        else { return url }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(String(path[match.range.upperBound...]))
    }
}

/// In Swift's runtime, which uses it for its own messages.
@_silgen_name("swift_demangle")
private func swiftDemangle(
    _ name: UnsafePointer<CChar>, _ length: Int, _ output: UnsafeMutablePointer<CChar>?,
    _ outputSize: UnsafeMutablePointer<Int>?, _ flags: UInt32
) -> UnsafeMutablePointer<CChar>?

extension Array {
    /// The first index whose element matches, when all that match come last.
    fileprivate func partitioningIndex(where matches: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if matches(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
