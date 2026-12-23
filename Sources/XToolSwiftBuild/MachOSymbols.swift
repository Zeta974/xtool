import Foundation

/// The symbol table of a 64-bit Mach-O file, for `MergedDebugMap`.
struct MachOSymbols {
    static let object: UInt32 = 1

    private enum Command {
        static let symbolTable: UInt32 = 0x2
        static let dynamicSymbolTable: UInt32 = 0xb
        static let segment: UInt32 = 0x19
        static let codeSignature: UInt32 = 0x1d
    }

    private static let entrySize = 16
    private static let pageSize = 0x4000

    private var bytes: [UInt8]
    private(set) var fileType: UInt32
    /// Offsets of the load commands in the file.
    private var symbolTable: Int
    private var dynamicSymbolTable: Int?
    private var linkEdit: Int?
    private var isSigned = false
    private var sections: [Range<UInt64>] = []

    init?(_ data: Data) {
        bytes = [UInt8](data)
        fileType = 0
        symbolTable = 0
        guard bytes.count >= 32, read(0) == UInt32(0xfeed_facf) else { return nil }
        fileType = read(12)
        var offset = 32
        for _ in 0..<(read(16) as UInt32) {
            guard offset + 8 <= bytes.count else { return nil }
            let size = Int(read(offset + 4) as UInt32)
            guard size >= 8, offset + size <= bytes.count else { return nil }
            switch read(offset) as UInt32 {
            case Command.symbolTable where size >= 24: symbolTable = offset
            case Command.dynamicSymbolTable where size >= 80: dynamicSymbolTable = offset
            case Command.codeSignature: isSigned = true
            case Command.segment where size >= 72:
                if string(at: offset + 8, limit: 16) == "__LINKEDIT" { linkEdit = offset }
                guard let ranges = sections(ofSegmentAt: offset, size: size) else { return nil }
                sections += ranges
            default: break
            }
            offset += size
        }
        guard symbolTable != 0,
              symbolsOffset + symbolCount * Self.entrySize <= bytes.count,
              stringsOffset + stringsSize <= bytes.count
        else { return nil }
    }

    /// The addresses of a segment's sections. `nil` if the load command is malformed.
    private func sections(ofSegmentAt offset: Int, size: Int) -> [Range<UInt64>]? {
        let count = Int(read(offset + 64) as UInt32)
        guard 72 + count * 80 <= size else { return nil }
        var ranges: [Range<UInt64>] = []
        for section in 0..<count {
            let start: UInt64 = read(offset + 72 + section * 80 + 32)
            let (end, overflow) = start.addingReportingOverflow(read(offset + 72 + section * 80 + 40))
            guard !overflow else { return nil }
            ranges.append(start..<end)
        }
        return ranges
    }

    private var symbolsOffset: Int { Int(read(symbolTable + 8) as UInt32) }
    private var symbolCount: Int { Int(read(symbolTable + 12) as UInt32) }
    private var stringsOffset: Int { Int(read(symbolTable + 16) as UInt32) }
    private var stringsSize: Int { Int(read(symbolTable + 20) as UInt32) }

    func symbols() -> [MergedDebugMap.Stab] {
        (0..<symbolCount).map { index in
            let entry = symbolsOffset + index * Self.entrySize
            return MergedDebugMap.Stab(
                name: name(ofEntryAt: entry),
                type: bytes[entry + 4],
                section: bytes[entry + 5],
                description: read(entry + 6),
                value: read(entry + 8)
            )
        }
    }

    /// The number of the section that holds an address, counted from 1.
    func section(at address: UInt64) -> UInt8? {
        // an empty symbol can sit at the end of its section
        let index = sections.firstIndex { $0.contains(address) }
            ?? sections.firstIndex { $0.upperBound == address }
        return index.flatMap { UInt8(exactly: $0 + 1) }
    }

    /// The file with stabs added after the ones it has. `nil` if its layout isn't lld's
    /// (symbols, indirect symbols, names, end of file).
    func inserting(_ stabs: [MergedDebugMap.Stab]) -> Data? {
        guard let dynamicSymbolTable, let linkEdit, !isSigned else { return nil }
        let localStart = Int(read(dynamicSymbolTable + 8) as UInt32)
        let localCount = Int(read(dynamicSymbolTable + 12) as UInt32)
        let indirectOffset = Int(read(dynamicSymbolTable + 56) as UInt32)
        let indirectCount = Int(read(dynamicSymbolTable + 60) as UInt32)
        let symbolsEnd = symbolsOffset + symbolCount * Self.entrySize
        let indirectStart = indirectCount == 0 ? symbolsEnd : indirectOffset
        let indirectEnd = indirectStart + indirectCount * 4
        guard localStart + localCount <= symbolCount,
              symbolsEnd <= indirectStart, indirectEnd <= stringsOffset,
              bytes.count - (stringsOffset + stringsSize) < 16
        else { return nil }

        let locals = localStart..<(localStart + localCount)
        let position = locals.last { isStab($0) }.map { $0 + 1 } ?? localStart
        var strings = Array(bytes[stringsOffset..<(stringsOffset + stringsSize)])
        let entries = encode(stabs, addingNamesTo: &strings)
        while strings.count % 8 != 0 { strings.append(0) }

        let split = symbolsOffset + position * Self.entrySize
        var output = Array(bytes[..<split])
        output += entries
        output += bytes[split..<symbolsEnd]
        let newIndirectOffset = output.count
        for index in 0..<indirectCount {
            var symbol: UInt32 = read(indirectStart + index * 4)
            // the top bits mark entries without a symbol
            if symbol & 0xc000_0000 == 0, symbol >= position { symbol += UInt32(stabs.count) }
            Self.append(symbol, to: &output)
        }
        while output.count % 8 != 0 { output.append(0) }
        let newStringsOffset = output.count
        output += strings

        func update(_ offset: Int, _ value: Int) {
            withUnsafeBytes(of: UInt32(value).littleEndian) { output.replaceSubrange(offset..<(offset + 4), with: $0) }
        }
        func update64(_ offset: Int, _ value: Int) {
            withUnsafeBytes(of: UInt64(value).littleEndian) { output.replaceSubrange(offset..<(offset + 8), with: $0) }
        }
        update(symbolTable + 12, symbolCount + stabs.count)
        update(symbolTable + 16, newStringsOffset)
        update(symbolTable + 20, strings.count)
        update(dynamicSymbolTable + 12, localCount + stabs.count)
        for field in [16, 24] { // first exported, first undefined symbol
            update(dynamicSymbolTable + field, Int(read(dynamicSymbolTable + field) as UInt32) + stabs.count)
        }
        if indirectCount != 0 { update(dynamicSymbolTable + 56, newIndirectOffset) }
        let size = output.count - Int(read(linkEdit + 40) as UInt64)
        update64(linkEdit + 48, size)
        update64(linkEdit + 32, (size + Self.pageSize - 1) / Self.pageSize * Self.pageSize)
        return Data(output)
    }

    private func isStab(_ index: Int) -> Bool {
        bytes[symbolsOffset + index * Self.entrySize + 4] & StabType.mask != 0
    }

    /// Symbol table entries, sharing the names that the file already has.
    private func encode(_ stabs: [MergedDebugMap.Stab], addingNamesTo strings: inout [UInt8]) -> [UInt8] {
        let wanted = Set(stabs.map(\.name))
        var offsets: [String: UInt32] = [:]
        for index in 0..<symbolCount {
            let entry = symbolsOffset + index * Self.entrySize
            let name = name(ofEntryAt: entry)
            if wanted.contains(name) { offsets[name] = read(entry) }
        }
        var output: [UInt8] = []
        output.reserveCapacity(stabs.count * Self.entrySize)
        for stab in stabs {
            let offset: UInt32
            if let known = offsets[stab.name] {
                offset = known
            } else {
                offset = UInt32(strings.count)
                strings += Array(stab.name.utf8) + [0]
                offsets[stab.name] = offset
            }
            Self.append(offset, to: &output)
            output += [stab.type, stab.section]
            Self.append(stab.description, to: &output)
            Self.append(stab.value, to: &output)
        }
        return output
    }

    private func name(ofEntryAt entry: Int) -> String {
        let offset = Int(read(entry) as UInt32)
        guard offset < stringsSize else { return "" }
        return string(at: stringsOffset + offset, limit: stringsSize - offset)
    }

    private func string(at offset: Int, limit: Int) -> String {
        String(decoding: bytes[offset..<(offset + limit)].prefix { $0 != 0 }, as: UTF8.self)
    }

    private func read<T: FixedWidthInteger>(_ offset: Int) -> T {
        bytes.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to output: inout [UInt8]) {
        withUnsafeBytes(of: value.littleEndian) { output += $0 }
    }
}
