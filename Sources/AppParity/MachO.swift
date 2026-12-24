import Foundation

/// Little- and big-endian reads that fail instead of trapping, for files that may be damaged.
struct ByteReader {
    struct OutOfBounds: Error {}

    let bytes: [UInt8]

    init(_ data: some Sequence<UInt8>) { bytes = Array(data) }

    var count: Int { bytes.count }

    func integer<T: FixedWidthInteger>(_ type: T.Type, at offset: Int, bigEndian: Bool = false) throws -> T {
        let size = MemoryLayout<T>.size
        guard offset >= 0, offset <= bytes.count - size else { throw OutOfBounds() }
        return bytes[offset..<offset + size].enumerated().reduce(0) { value, byte in
            let shift = 8 * (bigEndian ? size - 1 - byte.offset : byte.offset)
            return value | T(truncatingIfNeeded: byte.element) << shift
        }
    }

    func le32(_ offset: Int) throws -> UInt32 { try integer(UInt32.self, at: offset) }
    func be32(_ offset: Int) throws -> UInt32 { try integer(UInt32.self, at: offset, bigEndian: true) }
    func le16(_ offset: Int) throws -> UInt16 { try integer(UInt16.self, at: offset) }
    func be16(_ offset: Int) throws -> UInt16 { try integer(UInt16.self, at: offset, bigEndian: true) }

    func slice(_ offset: Int, _ size: Int) throws -> [UInt8] {
        guard offset >= 0, size >= 0, offset <= bytes.count, size <= bytes.count - offset else { throw OutOfBounds() }
        return Array(bytes[offset..<offset + size])
    }
}

/// The parts of a Mach-O executable that say whether two builds match.
struct MachO {
    struct BuildVersion: Hashable, CustomStringConvertible {
        var cpu: UInt32
        var platform: UInt32
        var minimumOS: UInt32
        var sdk: UInt32

        var description: String {
            "platform \(platform), minimum OS \(Self.version(minimumOS)), SDK \(Self.version(sdk))"
        }

        private static func version(_ value: UInt32) -> String {
            let patch = value & 0xFF
            return "\(value >> 16).\((value >> 8) & 0xFF)" + (patch == 0 ? "" : ".\(patch)")
        }
    }

    private enum Command {
        static let segment64: UInt32 = 0x19
        static let uuid: UInt32 = 0x1B
        static let codeSignature: UInt32 = 0x1D
        static let buildVersion: UInt32 = 0x32
    }

    private static let magic64: UInt32 = 0xFEEDFACF

    /// Each architecture's thin Mach-O.
    private let slices: [ByteReader]

    /// Nil when `data` isn't a 64-bit Mach-O or a fat file of them.
    init?(_ data: Data) {
        guard let head = try? ByteReader(data.prefix(8)).be32(0) else { return nil }
        do {
            switch head {
            case 0xCAFEBABE, 0xCAFEBABF:
                let file = ByteReader(data)
                let is64 = head == 0xCAFEBABF
                slices = try (0..<Int(min(try file.be32(4), 64))).map { index in
                    let entry = 8 + index * (is64 ? 32 : 20)
                    let offset: Int
                    let size: Int
                    if is64 {
                        offset = Int(try file.integer(Int64.self, at: entry + 8, bigEndian: true))
                        size = Int(try file.integer(Int64.self, at: entry + 16, bigEndian: true))
                    } else {
                        offset = Int(try file.be32(entry + 8))
                        size = Int(try file.be32(entry + 12))
                    }
                    return ByteReader(try file.slice(offset, size))
                }
            case Self.magic64.byteSwapped:
                slices = [ByteReader(data)]
            default:
                return nil
            }
            guard !slices.isEmpty, try slices.allSatisfy({ try $0.le32(0) == Self.magic64 }) else { return nil }
        } catch {
            return nil
        }
    }

    private static func loadCommands(of slice: ByteReader) throws -> [(command: UInt32, offset: Int, size: Int)] {
        var offset = 32
        var result: [(UInt32, Int, Int)] = []
        for _ in 0..<(try slice.le32(16)) {
            let size = Int(try slice.le32(offset + 4))
            guard size >= 8 else { throw ByteReader.OutOfBounds() }
            result.append((try slice.le32(offset), offset, size))
            offset += size
        }
        return result
    }

    func buildVersions() throws -> [BuildVersion] {
        try slices.flatMap { slice in
            try Self.loadCommands(of: slice).filter { $0.command == Command.buildVersion }.map {
                BuildVersion(
                    cpu: try slice.le32(4),
                    platform: try slice.le32($0.offset + 8),
                    minimumOS: try slice.le32($0.offset + 12),
                    sdk: try slice.le32($0.offset + 16)
                )
            }
        }
    }

    /// The bytes of all architectures' signatures. Xcode's reference builds have none.
    func signatureSize() throws -> Int {
        try slices.reduce(0) { try $0 + Self.signatureSize(of: $1) }
    }

    private static func signatureSize(of slice: ByteReader) throws -> Int {
        guard let signature = try loadCommands(of: slice).first(where: { $0.command == Command.codeSignature })
        else { return 0 }
        return Int(try slice.le32(signature.offset + 12))
    }

    /// The bytes that each part of the first architecture takes in the file, by section name.
    /// `__LINKEDIT` has the symbols; the signature in it isn't counted.
    func sectionSizes() throws -> [String: Int] {
        var sizes: [String: Int] = [:]
        guard let slice = slices.first else { return sizes }
        func name(at offset: Int) throws -> String {
            String(decoding: try slice.slice(offset, 16).prefix { $0 != 0 }, as: UTF8.self)
        }
        for (command, offset, _) in try Self.loadCommands(of: slice) where command == Command.segment64 {
            let segment = try name(at: offset + 8)
            if segment == "__LINKEDIT" {
                sizes[segment] = Int(clamping: try slice.integer(UInt64.self, at: offset + 48))
                    - (try Self.signatureSize(of: slice))
            }
            for index in 0..<Int(try slice.le32(offset + 64)) {
                let section = offset + 72 + 80 * index
                // Zero-filled ones aren't in the file.
                guard ![0x1, 0xC, 0x12].contains(try slice.le32(section + 64) & 0xFF) else { continue }
                let size = Int(clamping: try slice.integer(UInt64.self, at: section + 40))
                sizes["\(segment),\(try name(at: section))", default: 0] += size
            }
        }
        return sizes
    }

    /// The first architecture's entitlements; nil when it isn't signed.
    func entitlements() throws -> [String: PlistValue]? {
        guard let slice = slices.first,
              let signature = try Self.loadCommands(of: slice).first(where: { $0.command == Command.codeSignature })
        else { return nil }
        let base = Int(try slice.le32(signature.offset + 8))
        guard try slice.be32(base) == 0xFADE0CC0 else { return [:] } // embedded signature
        for index in 0..<Int(try slice.be32(base + 8)) {
            let blob = base + Int(try slice.be32(base + 16 + 8 * index))
            guard try slice.be32(blob) == 0xFADE7171 else { continue } // entitlements, as XML
            let xml = try slice.slice(blob + 8, Int(try slice.be32(blob + 4)) - 8)
            return PlistValue(plist: Data(xml))?.dictionary ?? [:]
        }
        return [:]
    }

    /// The code without what signing and linking make unique: the code signature, its load
    /// command, __LINKEDIT's sizes (they include the signature) and LC_UUID. Two builds of the
    /// same code with the same toolchain then compare equal.
    func unsigned() throws -> [[UInt8]] {
        try slices.map { slice in
            var bytes = slice.bytes
            var end = bytes.count
            var signature: (offset: Int, size: Int)?
            for (command, offset, size) in try Self.loadCommands(of: slice) {
                switch command {
                case Command.codeSignature:
                    end = min(Int(try slice.le32(offset + 8)), bytes.count)
                    signature = (offset, size)
                case Command.uuid:
                    _ = try slice.slice(offset, 24)
                    bytes.replaceSubrange(offset + 8..<offset + 24, with: repeatElement(0, count: 16))
                case Command.segment64:
                    let name = try slice.slice(offset + 8, 16)
                    guard name.starts(with: Array("__LINKEDIT\0".utf8)) else { continue }
                    _ = try slice.slice(offset, 56)
                    bytes.replaceSubrange(offset + 32..<offset + 40, with: repeatElement(0, count: 8)) // vmsize
                    bytes.replaceSubrange(offset + 48..<offset + 56, with: repeatElement(0, count: 8)) // filesize
                default:
                    continue
                }
            }
            if let signature {
                // Signing puts its load command in the padding after the others: take it out
                // again, so a signed binary matches the unsigned one it came from.
                let commandsEnd = 32 + Int(try slice.le32(20))
                _ = try slice.slice(signature.offset, commandsEnd - signature.offset)
                bytes.removeSubrange(signature.offset..<signature.offset + signature.size)
                bytes.insert(contentsOf: repeatElement(0, count: signature.size), at: commandsEnd - signature.size)
                Self.write(try slice.le32(16) - 1, to: &bytes, at: 16)
                Self.write(try slice.le32(20) - UInt32(signature.size), to: &bytes, at: 20)
            }
            bytes.removeSubrange(max(end, 0)...)
            // The signature starts on a 16-byte boundary: don't count the padding before it.
            for _ in 0..<15 where bytes.last == 0 { bytes.removeLast() }
            return bytes
        }
    }

    private static func write(_ value: UInt32, to bytes: inout [UInt8], at offset: Int) {
        for index in 0..<4 { bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (8 * UInt32(index))) }
    }
}
