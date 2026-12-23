import Foundation

/// The debug map of an object made with `ld -r`: for each source file, the object that holds its
/// debug info and the functions and variables that came from it.
///
/// `ld -r` leaves the debug info in the original objects and notes where it is ("stabs" in the
/// symbol table). Apple's linker copies those notes when it links the merged object into the
/// final binary; lld ignores them, so debuggers and `dsymutil` would find no line numbers for
/// that code. `restore` adds them the way Apple's linker does.
struct MergedDebugMap {
    /// Symbol table entries with a type in `N_STAB`.
    struct Stab {
        var name: String
        var type: UInt8
        var section: UInt8
        var description: UInt16
        var value: UInt64
    }

    var stabs: [Stab]
    /// The addresses of each name in the merged object, in order (local names can repeat).
    var addresses: [String: [UInt64]]

    /// `nil` unless the file is an object with a debug map.
    init?(object data: Data) {
        guard let file = MachOSymbols(data), file.fileType == MachOSymbols.object else { return nil }
        var stabs: [Stab] = []
        var addresses: [String: [UInt64]] = [:]
        for symbol in file.symbols() {
            if symbol.type & StabType.mask != 0 {
                stabs.append(symbol)
            } else if symbol.section != 0 {
                addresses[symbol.name, default: []].append(symbol.value)
            }
        }
        guard stabs.contains(where: { $0.type == StabType.object }) else { return nil }
        self.stabs = stabs
        self.addresses = addresses.mapValues { $0.sorted() }
    }

    /// The notes with the addresses that the symbols have in the final binary.
    ///
    /// Leaves out symbols that the linker dropped, for example because another object has the same.
    func relocated(to final: [String: [UInt64]], section: (UInt64) -> UInt8?) -> [Stab] {
        func locate(_ name: String, _ address: UInt64) -> (address: UInt64, section: UInt8)? {
            guard let old = addresses[name], let new = final[name], old.count == new.count,
                  let index = old.firstIndex(of: address), let section = section(new[index])
            else { return nil }
            return (new[index], section)
        }

        var result: [Stab] = []
        var index = stabs.startIndex
        while index < stabs.endIndex {
            var stab = stabs[index]
            switch stab.type {
            case StabType.functionStart:
                // start, name + address, size, end
                let end = stabs[index...].firstIndex { $0.type == StabType.functionEnd } ?? stabs.endIndex - 1
                let group = stabs[index...end]
                index = end + 1
                guard let function = group.first(where: { $0.type == StabType.function && !$0.name.isEmpty }),
                      let new = locate(function.name, function.value)
                else { continue }
                result += group.map { entry in
                    guard entry.section != 0 else { return entry }
                    var entry = entry
                    entry.value = new.address
                    entry.section = new.section
                    return entry
                }
                continue
            case StabType.staticSymbol:
                guard let new = locate(stab.name, stab.value) else { break }
                stab.value = new.address
                stab.section = new.section
                result.append(stab)
            case StabType.globalSymbol:
                if final[stab.name] != nil { result.append(stab) }
            case StabType.source where stab.section != 0:
                // ends a source file; Apple's linker gives it no address either
                stab.value = 0
                result.append(stab)
            default:
                result.append(stab)
            }
            index += 1
        }
        return result
    }

    /// Adds the debug maps of merged objects to the binary linked from them.
    ///
    /// - Parameter linkMap: what the linker wrote for `-map`.
    /// - Returns: `nil` if there is nothing to add.
    static func restore(
        in binary: Data,
        linkMap: LinkMap,
        objects: [String: MergedDebugMap]
    ) -> Data? {
        guard let file = MachOSymbols(binary) else { return nil }
        let stabs = linkMap.files.sorted { $0.key < $1.key }.flatMap { index, path in
            objects[path]?.relocated(to: linkMap.symbols[index] ?? [:], section: file.section(at:)) ?? []
        }
        guard !stabs.isEmpty else { return nil }
        return file.inserting(stabs)
    }
}

enum StabType {
    static let mask: UInt8 = 0xe0
    static let globalSymbol: UInt8 = 0x20
    static let function: UInt8 = 0x24
    static let staticSymbol: UInt8 = 0x26
    static let functionStart: UInt8 = 0x2e
    static let functionEnd: UInt8 = 0x4e
    static let source: UInt8 = 0x64
    static let object: UInt8 = 0x66
}

/// The part of the linker's `-map` output that says where each input's symbols went.
struct LinkMap {
    var files: [Int: String] = [:]
    /// By file, the addresses of each name, in order.
    var symbols: [Int: [String: [UInt64]]] = [:]

    /// - Parameter wanted: the inputs to read symbols for.
    init(_ data: Data, wanted: Set<String>) {
        enum Part: String {
            case files = "# Object files:"
            case sections = "# Sections:"
            case symbols = "# Symbols:"
            case other
        }
        var part = Part.other
        // lld also lists a function's stub, under the function's name and file
        var stubs: Range<UInt64> = 0..<0
        for line in [UInt8](data).split(separator: UInt8(ascii: "\n")) {
            if line.first == UInt8(ascii: "#") {
                let title = String(decoding: line, as: UTF8.self)
                // the "# Address" lines name the columns
                if !title.hasPrefix("# Address") { part = Part(rawValue: title) ?? .other }
                continue
            }
            if part == .sections {
                if let range = Self.stubs(line) { stubs = range }
                continue
            }
            guard part != .other, let entry = Self.entry(line) else { continue }
            if part == .files {
                if wanted.contains(entry.name) { files[entry.file] = entry.name }
            } else if files[entry.file] != nil, let address = entry.address, !stubs.contains(address) {
                symbols[entry.file, default: [:]][entry.name, default: []].append(address)
            }
        }
        symbols = symbols.mapValues { $0.mapValues { $0.sorted() } }
    }

    /// The parts of `[  3] path` and `0x00004020<tab>0x0000002C<tab>[  3] _name`.
    private static func entry(_ line: ArraySlice<UInt8>) -> (file: Int, name: String, address: UInt64?)? {
        guard let open = line.firstIndex(of: UInt8(ascii: "[")),
              let close = line[open...].firstIndex(of: UInt8(ascii: "]")),
              let file = Int(String(decoding: line[(open + 1)..<close], as: UTF8.self)
                .trimmingCharacters(in: .whitespaces))
        else { return nil }
        let address = line[..<open].firstIndex(of: UInt8(ascii: "\t")).flatMap {
            UInt64(String(decoding: line[..<$0].dropFirst(2), as: UTF8.self), radix: 16)
        }
        return (file, String(decoding: line[close...].dropFirst(2), as: UTF8.self), address)
    }

    /// The range in a line such as `0x00004094<tab>0x0000000C<tab>__TEXT<tab>__stubs`.
    private static func stubs(_ line: ArraySlice<UInt8>) -> Range<UInt64>? {
        let fields = String(decoding: line, as: UTF8.self).split(separator: "\t")
        guard fields.count == 4, fields[3] == "__stubs",
              let start = UInt64(fields[0].dropFirst(2), radix: 16),
              let size = UInt64(fields[1].dropFirst(2), radix: 16)
        else { return nil }
        return start..<(start + size)
    }
}
