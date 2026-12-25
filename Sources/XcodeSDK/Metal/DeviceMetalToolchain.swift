import Foundation

/// The parts of Apple's Metal toolchain that compile shaders, for the iPhone app.
///
/// The toolchain comes as a disk image that iOS can't open, with 2 GB of tools for a Mac. This
/// takes the compiler, the linker and Metal's headers from it: about 140 MB.
public enum DeviceMetalToolchain {
    /// The programs, in `bin`: the compiler and the linker that it starts
    public static let programs = ["metal", "air-lld"]

    /// - Parameters:
    ///   - image: Apple's `.dmg`
    ///   - folder: Gets `bin` and `lib`. Only the programs' signatures are missing then.
    ///   - progress: The part that is done, from 0 to 1.
    public static func install(
        image: URL,
        folder: URL,
        target: DeviceProgram.Target = .iPhone,
        decompressor: XcodeArchive.Decompressor,
        progress: (Double) -> Void = { _ in }
    ) throws {
        let files = FileManager.default
        let volume = try APFSVolume(image: DiskImage(url: image, decompressor: decompressor))
        let toolchain = try find(in: volume)

        guard let bin = try volume.item("bin", in: toolchain), let lib = try volume.item("lib", in: toolchain),
              let clang = try volume.item("clang", in: lib) else { throw missing }
        let binaries = folder.appendingPathComponent("bin", isDirectory: true)
        try files.createDirectory(at: binaries, withIntermediateDirectories: true)
        for (index, name) in programs.enumerated() {
            guard let item = try volume.item(name, in: bin), item.kind == .file else { throw missing }
            let file = try volume.open(item)
            let slice = try DeviceProgram.slice(
                for: target, in: file.read(at: 0, count: Int(min(file.size, 4096))), size: file.size
            )
            let program = binaries.appendingPathComponent(name)
            try copy(slice, of: file, to: program) { done in
                progress((Double(index) + done) / Double(programs.count) * 0.9)
            }
            try DeviceProgram.convert(program, for: target)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        }
        for name in ["metallib", "metal-lld"] where try volume.item(name, in: bin)?.kind == .link {
            try files.createSymbolicLink(
                atPath: binaries.appendingPathComponent(name).path, withDestinationPath: "air-lld"
            )
        }
        try copy(clang, of: volume, to: folder.appendingPathComponent("lib/clang", isDirectory: true))
        progress(1)
    }

    private static var missing: XcodeArchive.InvalidError {
        XcodeArchive.InvalidError(description: "Apple's download has no Metal compiler.")
    }

    /// `Metal.xctoolchain/usr/metal/current`, where `current` is a link to the version's folder
    private static func find(in volume: APFSVolume) throws -> APFSVolume.Item {
        func search(_ folder: APFSVolume.Item, depth: Int) throws -> APFSVolume.Item? {
            for item in try volume.items(in: folder) where item.kind == .folder {
                if item.name == "Metal.xctoolchain" { return item }
                if depth > 0, let found = try search(item, depth: depth - 1) { return found }
            }
            return nil
        }
        guard let toolchain = try search(APFSVolume.rootFolder, depth: 3),
              let usr = try volume.item("usr", in: toolchain), let metal = try volume.item("metal", in: usr),
              var current = try volume.item("current", in: metal) else { throw missing }
        if current.kind == .link {
            guard let version = try volume.item(try volume.target(of: current), in: metal) else { throw missing }
            current = version
        }
        return current
    }

    private static func copy(_ folder: APFSVolume.Item, of volume: APFSVolume, to destination: URL) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for item in try volume.items(in: folder) {
            try Task.checkCancellation()
            let target = destination.appendingPathComponent(item.name)
            switch item.kind {
            case .folder:
                try copy(item, of: volume, to: target)
            case .file:
                let file = try volume.open(item)
                try copy(0..<file.size, of: file, to: target)
            case .link:
                let path = try volume.target(of: item)
                // Nothing in Apple's image leads out of its folder.
                guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { throw missing }
                try FileManager.default.createSymbolicLink(atPath: target.path, withDestinationPath: path)
            }
        }
    }

    private static func copy(
        _ range: Range<UInt64>, of file: APFSVolume.File, to destination: URL, progress: (Double) -> Void = { _ in }
    ) throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var position = range.lowerBound
        while position < range.upperBound {
            try Task.checkCancellation()
            let count = Int(min(range.upperBound - position, 1 << 22))
            try output.write(contentsOf: file.read(at: position, count: count))
            position += UInt64(count)
            progress(Double(position - range.lowerBound) / Double(range.count))
        }
    }
}
