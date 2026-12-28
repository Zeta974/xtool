import Foundation

/// Turns a Mac's command line program into a library that an iPhone app can load.
///
/// Xcode's Metal compiler has code for Apple's processors and only uses what iOS has too, so this
/// only changes how the file describes itself. The XMetal framework (iOS/MetalEngine) runs it.
public struct DeviceProgram {
    typealias InvalidError = XcodeArchive.InvalidError

    /// What the program will be loaded by
    public struct Target: Sendable {
        /// The `cputype` of its code
        var processor: UInt32
        /// As in `LC_BUILD_VERSION`
        var platform: UInt32

        public static let iPhone = Target(processor: 0x0100_000C, platform: 2)
        /// For trying it on a Mac that has no Apple processor
        public static let intelMac = Target(processor: 0x0100_0007, platform: 1)
    }

    /// Takes the place of the system's library, whose `exit` would end the app. It has everything else of it.
    static let library = "@rpath/XMetal.framework/XMetal"
    private static let system = "/usr/lib/libSystem.B.dylib"

    private enum Command {
        static let library: Set<UInt32> = [0xC, 0x8000_0018, 0x8000_001F]
        static let segment: UInt32 = 0x19
        static let signature: UInt32 = 0x1D
        static let version: UInt32 = 0x32
    }

    /// Where the code for the target is in a file that may have code for several processors.
    ///
    /// - Parameter start: The first 4 KB of the file
    static func slice(for target: Target, in start: Data, size: UInt64) throws -> Range<UInt64> {
        guard start.count >= 32 else { throw damaged }
        if start.integer(at: 0, as: UInt32.self) == 0xCAFE_BABE {
            for index in 0..<Int(min(start.integer(at: 4, as: UInt32.self), 16)) {
                let entry = 8 + index * 20
                // The three newer kinds of code for Apple's processors have another subtype.
                guard start.count >= entry + 20, start.integer(at: entry, as: UInt32.self) == target.processor,
                      target.processor != Target.iPhone.processor
                        || start.integer(at: entry + 4, as: UInt32.self) & 0xFF_FFFF == 0 else { continue }
                let offset = UInt64(start.integer(at: entry + 8, as: UInt32.self))
                let end = offset + UInt64(start.integer(at: entry + 12, as: UInt32.self))
                guard end <= size else { throw damaged }
                return offset..<end
            }
        } else if start.little(at: 0, as: UInt32.self) == 0xFEED_FACF,
                  start.little(at: 4, as: UInt32.self) == target.processor {
            return 0..<size
        }
        throw InvalidError(description: "Apple's Metal compiler has no code for this device.")
    }

    private static var damaged: InvalidError { InvalidError(description: "Apple's Metal compiler is damaged.") }

    /// Changes a program with code for one processor.
    ///
    /// Its signature is removed, so it has to be signed before it's loaded.
    static func convert(_ program: URL, for target: Target) throws {
        let file = try FileHandle(forUpdating: program)
        defer { try? file.close() }
        let headerSize = 32
        guard var header = try file.read(upToCount: headerSize), header.count == headerSize,
              header.little(at: 0, as: UInt32.self) == 0xFEED_FACF, header.little(at: 12, as: UInt32.self) == 2
        else { throw damaged }
        let commandsSize = Int(header.little(at: 20, as: UInt32.self))
        guard commandsSize < 1 << 20, let commands = try file.read(upToCount: commandsSize),
              commands.count == commandsSize else { throw damaged }

        var result = Data()
        var count: UInt32 = 0
        var position = 0
        var signatureStart: UInt64?
        var replacesSystem = false
        for _ in 0..<header.little(at: 16, as: UInt32.self) {
            guard position + 8 <= commandsSize else { throw damaged }
            let size = Int(commands.little(at: position + 4, as: UInt32.self))
            guard size >= 8, position + size <= commandsSize else { throw damaged }
            var command = Data(commands.dropFirst(position).prefix(size))
            position += size
            let kind = command.little(at: 0, as: UInt32.self)
            if kind == Command.signature, size >= 16 {
                signatureStart = UInt64(command.little(at: 8, as: UInt32.self))
                continue
            } else if kind == Command.segment, size >= 72, name(of: command) == "__PAGEZERO" {
                // It reserves the first 4 GB of a process, which are taken here.
                let pageSize: UInt64 = 0x4000
                command.set(0x1_0000_0000 - pageSize, at: 24)
                command.set(pageSize, at: 32)
            } else if kind == Command.version, size >= 24, target.platform != Target.intelMac.platform {
                command.set(target.platform, at: 8)
                command.set(UInt32(17 << 16), at: 12)
            } else if Command.library.contains(kind), size > 24 {
                let isSystem = try convertLibrary(&command, for: target)
                replacesSystem = replacesSystem || isSystem
            }
            result.append(command)
            count += 1
        }
        guard replacesSystem else { throw InvalidError(description: "Apple's Metal compiler has changed too much.") }

        if let signatureStart { try removeSignature(at: signatureStart, from: &result, in: file) }
        let (bundle, positionIndependent): (UInt32, UInt32) = (8, 0x20_0000)
        header.set(bundle, at: 12)
        header.set(count, at: 16)
        header.set(UInt32(result.count), at: 20)
        header.set(header.little(at: 24, as: UInt32.self) & ~positionIndependent, at: 24)
        result.append(Data(count: commandsSize - result.count))
        try file.seek(toOffset: 0)
        try file.write(contentsOf: header + result)
    }

    private static func name(of segment: Data) -> String {
        String(decoding: segment.dropFirst(8).prefix(16).prefix { $0 != 0 }, as: UTF8.self)
    }

    /// Returns whether it was the system's library.
    private static func convertLibrary(_ command: inout Data, for target: Target) throws -> Bool {
        let start = Int(command.little(at: 8, as: UInt32.self))
        guard start >= 24, start < command.count else { throw damaged }
        let path = String(decoding: command.dropFirst(start).prefix { $0 != 0 }, as: UTF8.self)
        var new = path == system ? library : path
        if target.platform != Target.intelMac.platform {
            // Frameworks have no versions on iOS.
            new = new.replacingOccurrences(of: #"\.framework/Versions/[^/]+/"#, with: ".framework/", options: .regularExpression)
        }
        let space = command.count - start
        guard new.utf8.count < space else { throw InvalidError(description: "Apple's Metal compiler has changed too much.") }
        command = Data(command.prefix(start)) + Data(new.utf8) + Data(count: space - new.utf8.count)
        return path == system
    }

    /// The signature is the last thing in the file, and in the last segment.
    private static func removeSignature(at start: UInt64, from commands: inout Data, in file: FileHandle) throws {
        var position = 0
        while position + 8 <= commands.count {
            let size = Int(commands.little(at: position + 4, as: UInt32.self))
            if commands.little(at: position, as: UInt32.self) == Command.segment,
               name(of: Data(commands.dropFirst(position).prefix(size))) == "__LINKEDIT" {
                let offset = commands.little(at: position + 40, as: UInt64.self)
                guard offset < start else { throw damaged }
                commands.set(start - offset, at: position + 48)
            }
            position += size
        }
        try file.truncate(atOffset: start)
    }
}

extension Data {
    /// Writes a number as Apple's processors store it.
    fileprivate mutating func set<Number: FixedWidthInteger>(_ number: Number, at offset: Int) {
        let start = startIndex + offset
        let bytes = Swift.withUnsafeBytes(of: number.littleEndian) { Data($0) }
        replaceSubrange(start..<(start + bytes.count), with: bytes)
    }
}
