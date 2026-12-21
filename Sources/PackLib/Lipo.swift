import Foundation

/// A stand-in for macOS's `lipo`, which build scripts (CocoaPods, Carthage) use to list and
/// remove the architectures of universal binaries.
package struct Lipo {
    package struct Failure: Error, CustomStringConvertible {
        package var description: String
    }

    struct Slice {
        var cpuType: UInt32
        var cpuSubtype: UInt32
        var alignment: UInt32
        var data: Data

        var architecture: String {
            Lipo.architectures.first {
                $0.cpuType == cpuType && $0.cpuSubtype == cpuSubtype & 0x00FF_FFFF
            }?.name ?? "(cputype \(cpuType) cpusubtype \(cpuSubtype & 0x00FF_FFFF))"
        }
    }

    private static let architectures: [(name: String, cpuType: UInt32, cpuSubtype: UInt32)] = [
        ("i386", 7, 3),
        ("x86_64", 0x0100_0007, 3),
        ("x86_64h", 0x0100_0007, 8),
        ("armv6", 12, 6),
        ("armv7", 12, 9),
        ("armv7s", 12, 11),
        ("armv7k", 12, 12),
        ("arm64", 0x0100_000C, 0),
        ("arm64e", 0x0100_000C, 2),
        ("arm64_32", 0x0200_000C, 1),
    ]

    package init() {}

    // swiftlint:disable cyclomatic_complexity function_body_length
    /// Runs lipo's command line (without the program name) and returns what it prints.
    package func run(arguments: [String], directory: URL) throws -> String {
        var inputs: [String] = []
        var output: String?
        var extracted: [String] = []
        var removed: [String] = []
        var thinned: String?
        var verified: [String]?
        var command: String?
        var remaining = arguments[...]

        func value(of option: String) throws -> String {
            guard let value = remaining.popFirst() else { throw Failure(description: "\(option) needs a value") }
            return value
        }
        func resolve(_ path: String) -> URL {
            path.hasPrefix("/") ? URL(fileURLWithPath: path) : directory.appendingPathComponent(path)
        }
        while let argument = remaining.popFirst() {
            // lipo takes its options with one or two dashes
            switch argument.hasPrefix("--") ? String(argument.dropFirst()) : argument {
            case "-info", "-archs", "-create":
                command = String(argument.drop { $0 == "-" })
            case "-output", "-o":
                output = try value(of: argument)
            case "-thin":
                thinned = try value(of: argument)
            case "-extract", "-extract_family":
                extracted.append(try value(of: argument))
            case "-remove":
                removed.append(try value(of: argument))
            case "-verify_arch":
                verified = Array(remaining)
                remaining = []
            default:
                guard !argument.hasPrefix("-") else {
                    throw Failure(description: "unsupported option \(argument)")
                }
                inputs.append(argument)
            }
        }

        let files = try inputs.map { path in
            let data = try Data(contentsOf: resolve(path))
            return (path: path, contents: try Self.parse(data, path: path))
        }
        guard let first = files.first else { throw Failure(description: "no input files specified") }
        let slices = files.flatMap(\.contents.slices)

        switch command {
        case "info":
            return files.map { file in
                let names = file.contents.slices.map(\.architecture).joined(separator: " ")
                return file.contents.isFat
                    ? "Architectures in the fat file: \(file.path) are: \(names) \n"
                    : "Non-fat file: \(file.path) is architecture: \(names)\n"
            }.joined()
        case "archs":
            return first.contents.slices.map(\.architecture).joined(separator: " ") + "\n"
        default:
            break
        }
        let present = Set(slices.map(\.architecture))
        if let verified {
            guard present.isSuperset(of: verified) else { throw Failure(description: "") }
            return ""
        }

        guard let output else { throw Failure(description: "no output file specified") }
        let result: Data
        if let thinned {
            guard first.contents.isFat else {
                throw Failure(description: "input file (\(first.path)) must be a fat file when the -thin option is specified")
            }
            guard let slice = slices.first(where: { $0.architecture == thinned }) else {
                throw Failure(
                    description: "fat input file (\(first.path)) does not contain the specified architecture (\(thinned))"
                )
            }
            result = slice.data
        } else if command == "create" {
            guard present.count == slices.count else {
                throw Failure(description: "the inputs have the same architectures and can't be in the same fat output file")
            }
            result = Self.fatFile(slices)
        } else if !removed.isEmpty || !extracted.isEmpty {
            guard first.contents.isFat else {
                throw Failure(
                    description: "input file (\(first.path)) must be a fat file for -remove and -extract"
                )
            }
            if let missing = (removed + extracted).first(where: { !present.contains($0) }) {
                throw Failure(description: "fat input file (\(first.path)) does not contain the specified architecture (\(missing))")
            }
            let kept = slices.filter {
                !removed.contains($0.architecture) && (extracted.isEmpty || extracted.contains($0.architecture))
            }
            guard !kept.isEmpty else { throw Failure(description: "-remove's specified would result in an empty fat file") }
            result = Self.fatFile(kept)
        } else {
            throw Failure(description: "one of -create, -thin, -extract, -remove, -info, -archs or -verify_arch must be specified")
        }

        // Keep the input's permissions (executables), as lipo does. The output can be the input.
        let mode = try? FileManager.default.attributesOfItem(
            atPath: resolve(first.path).path
        )[.posixPermissions]
        let destination = resolve(output)
        try result.write(to: destination, options: .atomic)
        if let mode {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: destination.path)
        }
        return ""
    }

    // swiftlint:enable cyclomatic_complexity function_body_length

    // MARK: - File format

    static func parse(_ data: Data, path: String) throws -> (isFat: Bool, slices: [Slice]) {
        let data = Data(data)
        func word(_ offset: Int, bigEndian: Bool) throws -> UInt32 {
            guard offset + 4 <= data.count else { throw Failure(description: "truncated file: \(path)") }
            let bytes = data[offset..<offset + 4]
            return (bigEndian ? Array(bytes) : bytes.reversed()).reduce(0) { $0 << 8 | UInt32($1) }
        }
        switch try word(0, bigEndian: true) {
        case 0xCAFE_BABE:
            let count = Int(try word(4, bigEndian: true))
            guard count <= 64 else { throw Failure(description: "not a fat file: \(path)") }
            return (true, try (0..<count).map { index in
                let entry = 8 + index * 20
                let offset = Int(try word(entry + 8, bigEndian: true))
                let size = Int(try word(entry + 12, bigEndian: true))
                guard offset + size <= data.count else { throw Failure(description: "truncated file: \(path)") }
                return Slice(
                    cpuType: try word(entry, bigEndian: true),
                    cpuSubtype: try word(entry + 4, bigEndian: true),
                    alignment: try word(entry + 16, bigEndian: true),
                    data: data.subdata(in: offset..<offset + size)
                )
            })
        case 0xCFFA_EDFE, 0xCEFA_EDFE:
            let cpuType = try word(4, bigEndian: false)
            return (false, [Slice(
                cpuType: cpuType,
                cpuSubtype: try word(8, bigEndian: false),
                // 16 KB pages on ARM, 4 KB on Intel
                alignment: cpuType & 0xFF == 12 ? 14 : 12,
                data: data
            )])
        case 0x213C_6172: // "!<arch>\n"
            // A static library has the architecture of its object files.
            let member = [Data([0xCF, 0xFA, 0xED, 0xFE]), Data([0xCE, 0xFA, 0xED, 0xFE])]
                .compactMap { data.range(of: $0)?.lowerBound }.min()
            guard let member else { throw Failure(description: "can't figure out the architecture type of: \(path)") }
            return (false, [Slice(
                cpuType: try word(member + 4, bigEndian: false),
                cpuSubtype: try word(member + 8, bigEndian: false),
                alignment: 3,
                data: data
            )])
        default:
            throw Failure(description: "can't figure out the architecture type of: \(path)")
        }
    }

    static func fatFile(_ slices: [Slice]) -> Data {
        func bytes(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        var header = bytes(0xCAFE_BABE) + bytes(UInt32(slices.count))
        var body = Data()
        let headerSize = 8 + slices.count * 20
        for slice in slices {
            let unit = 1 << Int(slice.alignment)
            let offset = (headerSize + body.count + unit - 1) / unit * unit
            body.append(Data(count: offset - headerSize - body.count))
            body.append(slice.data)
            for value in [slice.cpuType, slice.cpuSubtype, UInt32(offset), UInt32(slice.data.count), slice.alignment] {
                header.append(bytes(value))
            }
        }
        return header + body
    }
}
