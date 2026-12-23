import Foundation

/// Which lines of source an object file's instructions come from: DWARF's `.debug_line`, versions 2 to 5.
struct LineTable {
    struct Row: Hashable {
        /// In the object file
        var address: UInt64
        var file: String
        var line: Int
    }

    /// By address, for each piece of code. A row lasts until the next one.
    private var sequences: [[Row]] = []

    init(_ object: MachOFile) {
        guard let section = object.section("__debug_line") else { return }
        var parser = Parser(object: object, section: section)
        while parser.offset < section.range.upperBound, parser.readUnit(into: &sequences) {}
    }

    func row(at address: UInt64) -> Row? {
        for rows in sequences {
            guard let first = rows.first, let last = rows.last, first.address <= address, address < last.address else { continue }
            // Line 0 is code that the compiler added.
            return rows.last { $0.address <= address && $0.line != 0 } ?? nil
        }
        return nil
    }

    /// Where the code of a line starts, once for each function it's in.
    func addresses(ofLine line: Int, in file: String) -> [UInt64] {
        sequences.compactMap { rows in
            rows.filter { $0.line == line && $0.file.split(separator: "/").last.map(String.init) == file }.map(\.address).min()
        }
    }
}

extension LineTable {
    private struct Parser {
        let object: MachOFile
        let section: MachOFile.Section
        var offset: Int
        /// The symbols' addresses, for the places in the section that name one
        private var relocations: [Int: UInt64] = [:]
        private var bytes: ByteReader { object.bytes }

        init(object: MachOFile, section: MachOFile.Section) {
            self.object = object
            self.section = section
            offset = section.range.lowerBound
            for entry in stride(from: section.relocations.lowerBound, to: section.relocations.upperBound, by: 8) {
                guard let place = object.bytes.uint32(entry), let info = object.bytes.uint32(entry + 4),
                      info >> 27 & 1 == 1, info >> 28 == 0, object.symbols.indices.contains(Int(info & 0xff_ffff))
                else { continue }
                relocations[section.range.lowerBound + Int(place)] = object.symbols[Int(info & 0xff_ffff)].value
            }
        }

        private mutating func next8() -> UInt8 {
            defer { offset += 1 }
            return bytes.uint8(offset) ?? 0
        }

        private mutating func next16() -> UInt16 {
            defer { offset += 2 }
            return bytes.uint16(offset) ?? 0
        }

        private mutating func next32() -> UInt32 {
            defer { offset += 4 }
            return bytes.uint32(offset) ?? 0
        }

        private mutating func nextString() -> String {
            let string = bytes.string(offset)
            offset += string.utf8.count + 1
            return string
        }

        private mutating func nextUnsigned() -> UInt64 {
            var result: UInt64 = 0, shift: UInt64 = 0
            while offset < section.range.upperBound {
                let byte = next8()
                if shift < 64 { result |= UInt64(byte & 0x7f) << shift }
                shift += 7
                if byte & 0x80 == 0 { break }
            }
            return result
        }

        private mutating func nextSigned() -> Int64 {
            var result: Int64 = 0, shift: Int64 = 0
            while offset < section.range.upperBound {
                let byte = next8()
                if shift < 64 { result |= Int64(byte & 0x7f) << shift }
                shift += 7
                if byte & 0x80 == 0 {
                    if byte & 0x40 != 0, shift < 64 { result |= -1 << shift }
                    break
                }
            }
            return result
        }

        // MARK: - Header

        private struct Header {
            var instructionLength: UInt64 = 1
            var lineBase = 0
            var lineRange = 1
            var opcodeBase: UInt8 = 10
            var operandCounts: [UInt8] = []
            var files: [String] = []
            /// The number of the first file
            var firstFile = 1
        }

        /// Reads the lines of one source file with all that it includes. False if there's nothing more to read.
        mutating func readUnit(into sequences: inout [[Row]]) -> Bool {
            let length = Int(next32())
            let end = offset + length
            guard length > 0, length < 0xffff_fff0, end <= section.range.upperBound else { return false }
            defer { offset = end }
            let version = next16()
            guard (2...5).contains(version) else { return true }
            if version == 5 { offset += 2 }
            let headerLength = Int(next32())
            let program = offset + headerLength
            var header = Header()
            header.instructionLength = UInt64(next8())
            if version >= 4 { offset += 1 }
            offset += 1 // whether a line is a good place to stop, at first
            header.lineBase = Int(Int8(bitPattern: next8()))
            header.lineRange = max(Int(next8()), 1)
            header.opcodeBase = max(next8(), 1)
            header.operandCounts = (1..<header.opcodeBase).map { _ in next8() }
            if version == 5 {
                let folders = readEntries(end: program).map(\.name)
                header.files = readEntries(end: program).map { Self.path($0.name, in: folders, at: $0.folder) }
                header.firstFile = 0
            } else {
                var folders = [""]
                while offset < program, case let folder = nextString(), !folder.isEmpty { folders.append(folder) }
                while offset < program, case let name = nextString(), !name.isEmpty {
                    header.files.append(Self.path(name, in: folders, at: Int(clamping: nextUnsigned())))
                    _ = nextUnsigned()
                    _ = nextUnsigned()
                }
            }
            offset = program
            run(header, until: end, into: &sequences)
            return true
        }

        private static func path(_ name: String, in folders: [String], at index: Int) -> String {
            guard !name.hasPrefix("/"), folders.indices.contains(index), !folders[index].isEmpty else { return name }
            return folders[index] + "/" + name
        }

        /// Version 5's lists of folders and files, which say themselves how they're written.
        private mutating func readEntries(end: Int) -> [(name: String, folder: Int)] {
            let formats = (0..<Int(next8())).map { _ in (content: nextUnsigned(), form: nextUnsigned()) }
            let count = nextUnsigned()
            var entries: [(name: String, folder: Int)] = []
            for _ in 0..<count where offset < end {
                var entry = (name: "", folder: 0)
                for format in formats {
                    let (text, number) = readValue(form: format.form)
                    if format.content == 1 { entry.name = text }
                    if format.content == 2 { entry.folder = Int(clamping: number) }
                }
                entries.append(entry)
            }
            return entries
        }

        private mutating func readValue(form: UInt64) -> (String, UInt64) {
            switch form {
            case 0x08: return (nextString(), 0)
            case 0x0e, 0x1f:
                let start = Int(next32())
                let strings = object.section(form == 0x1f ? "__debug_line_str" : "__debug_str")
                return (strings.map { bytes.string($0.range.lowerBound + start) } ?? "", 0)
            case 0x0b: return ("", UInt64(next8()))
            case 0x05: return ("", UInt64(next16()))
            case 0x06: return ("", UInt64(next32()))
            case 0x07: offset += 8
            case 0x0f: return ("", nextUnsigned())
            case 0x1e: offset += 16 // the file's checksum
            case 0x09: offset += Int(clamping: nextUnsigned())
            default: offset = section.range.upperBound
            }
            return ("", 0)
        }

        // MARK: - Program

        private struct Machine {
            let header: Header
            var rows: [Row] = []
            var address: UInt64 = 0
            var file = 1
            var line = 1

            init(header: Header) { self.header = header }

            mutating func advance(_ count: UInt64) { address &+= count &* header.instructionLength }

            mutating func add() {
                let index = file - header.firstFile
                let name = header.files.indices.contains(index) ? header.files[index] : ""
                rows.append(Row(address: address, file: name, line: line))
            }

            /// Moves on and adds a row, in one byte.
            mutating func runSpecial(_ opcode: UInt8) {
                let step = Int(opcode - header.opcodeBase)
                advance(UInt64(step / header.lineRange))
                line += header.lineBase + step % header.lineRange
                add()
            }
        }

        // swiftlint:disable:next cyclomatic_complexity
        private mutating func run(_ header: Header, until end: Int, into sequences: inout [[Row]]) {
            var machine = Machine(header: header)
            while offset < end {
                let opcode = next8()
                if opcode >= header.opcodeBase {
                    machine.runSpecial(opcode)
                    continue
                }
                switch opcode {
                case 0:
                    guard let isLast = runExtended(&machine, until: end) else { return }
                    guard isLast else { continue }
                    // Code that was left out has no address.
                    if machine.rows.count > 1 { sequences.append(machine.rows) }
                    machine = Machine(header: header)
                case 1: machine.add()
                case 2: machine.advance(nextUnsigned())
                case 3: machine.line += Int(clamping: nextSigned())
                case 4: machine.file = Int(clamping: nextUnsigned())
                case 8: machine.advance(UInt64(Int(255 - header.opcodeBase) / header.lineRange))
                case 9: machine.address &+= UInt64(next16())
                default:
                    for _ in 0..<header.operandCounts[Int(opcode) - 1] { _ = nextUnsigned() }
                }
            }
        }

        /// True at the end of a piece of code, nil if the program is damaged.
        private mutating func runExtended(_ machine: inout Machine, until end: Int) -> Bool? {
            let size = Int(clamping: nextUnsigned())
            guard size > 0, size <= end - offset else { return nil }
            let next = offset + size
            defer { offset = next }
            switch next8() {
            case 1:
                machine.add()
                return true
            case 2: machine.address = (bytes.uint64(offset) ?? 0) &+ (relocations[offset] ?? 0)
            default: break
            }
            return false
        }
    }
}
