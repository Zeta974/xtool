import Foundation

/// The parts of a 64-bit Mach-O file that tell which source its code comes from.
struct MachOFile {
    struct Symbol {
        var name: String
        var type: UInt8
        var value: UInt64

        /// Marks debugging entries, which also have names and addresses
        var isStab: Bool { type & 0xe0 != 0 }
        /// Has an address in this file
        var isDefined: Bool { !isStab && type & 0x0e == 0x0e }
    }

    struct Section {
        var name: String
        var range: Range<Int>
        var relocations: Range<Int>
    }

    /// What the program was linked to run at, before the system moved it
    private(set) var textAddress: UInt64 = 0
    private(set) var sections: [Section] = []
    private(set) var symbols: [Symbol] = []
    private(set) var codeSignature: Range<Int>?
    let bytes: ByteReader

    init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        self.init(data)
    }

    init?(_ data: Data) {
        bytes = ByteReader(data)
        guard bytes.uint32(0) == 0xfeed_facf, let count = bytes.uint32(16) else { return nil }
        var offset = 32
        for _ in 0..<count {
            guard let command = bytes.uint32(offset), let size = bytes.uint32(offset + 4), size >= 8 else { return nil }
            switch command {
            case 0x19: readSegment(at: offset)
            case 0x2: readSymbols(at: offset)
            case 0x1d:
                guard let start = bytes.uint32(offset + 8), let size = bytes.uint32(offset + 12) else { return nil }
                codeSignature = Int(start)..<(Int(start) + Int(size))
            default: break
            }
            offset += Int(size)
        }
    }

    func section(_ name: String) -> Section? { sections.first { $0.name == name } }

    private mutating func readSegment(at offset: Int) {
        if bytes.string(offset + 8, limit: 16) == "__TEXT" { textAddress = bytes.uint64(offset + 24) ?? 0 }
        for index in 0..<Int(bytes.uint32(offset + 64) ?? 0) {
            let section = offset + 72 + index * 80
            guard let size = bytes.uint64(section + 40).flatMap(Int.init(exactly:)), let start = bytes.uint32(section + 48),
                  let relocations = bytes.uint32(section + 56), let count = bytes.uint32(section + 60)
            else { return }
            sections.append(Section(
                name: bytes.string(section, limit: 16),
                range: Int(start)..<(Int(start) + size),
                relocations: Int(relocations)..<(Int(relocations) + Int(count) * 8)
            ))
        }
    }

    private mutating func readSymbols(at offset: Int) {
        guard let table = bytes.uint32(offset + 8), let count = bytes.uint32(offset + 12),
              let strings = bytes.uint32(offset + 16)
        else { return }
        symbols.reserveCapacity(Int(count))
        for index in 0..<Int(count) {
            let entry = Int(table) + index * 16
            guard let name = bytes.uint32(entry), let type = bytes.uint8(entry + 4), let value = bytes.uint64(entry + 8)
            else { return }
            symbols.append(Symbol(name: bytes.string(Int(strings) + Int(name)), type: type, value: value))
        }
    }
}

/// Reads numbers and strings, and gives nil past the end.
struct ByteReader {
    let data: Data

    init(_ data: Data) { self.data = data }

    func uint8(_ offset: Int) -> UInt8? { number(offset) }
    func uint16(_ offset: Int) -> UInt16? { number(offset) }
    func uint32(_ offset: Int) -> UInt32? { number(offset) }
    func uint64(_ offset: Int) -> UInt64? { number(offset) }

    private func number<Number: FixedWidthInteger>(_ offset: Int) -> Number? {
        guard offset >= 0, offset <= data.count - MemoryLayout<Number>.size else { return nil }
        return data.withUnsafeBytes { Number(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: Number.self)) }
    }

    func string(_ offset: Int, limit: Int = .max) -> String {
        guard offset >= 0, offset < data.count else { return "" }
        return data.withUnsafeBytes { bytes in
            let part = bytes[offset..<(offset + min(limit, data.count - offset))]
            return String(decoding: part.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
