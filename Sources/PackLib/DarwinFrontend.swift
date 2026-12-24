#if canImport(Subprocess)
import Foundation
import Subprocess
import XUtils

/// A Swift compiler that lays out types for Apple platforms the way Apple's binaries expect.
///
/// A Swift compiler built to run on Android AArch64 (e.g. Termux's) gets the spare bits of heap
/// object pointers wrong for *every* arm64 target, iOS included: `SwiftTargetInfo` takes the
/// non-Android mask from `SWIFT_ABI_ARM64_SWIFT_SPARE_BITS_MASK`, which `shims/System.h` redefines
/// to the Android mask (`0x00F0000000000007`) whenever the compiler itself is built for Android.
/// Apple's arm64 mask is `0xF000000000000007`.
///
/// With the wrong mask, enums that rely on those spare bits grow an extra tag byte. Foundation's
/// `Data` becomes 17 bytes instead of 16, so every call into the SDK that takes a `Data` passes its
/// arguments in the wrong registers. The app links fine and then crashes at runtime (for instance,
/// `JSONDecoder.decode(_:from:)` receives the type metadata where it expects the `Decodable`
/// witness table and jumps into the type descriptor: SIGILL).
///
/// No flag changes this, so on such hosts xtool makes a copy of `swift-frontend` with the mask
/// corrected (the constant is materialized as `mov xN, #7; movk xN, #0xf0, lsl #48`) and builds
/// Apple targets with it. The copy is checked with a probe before use, and is only used for
/// Apple targets (manifests and host tools keep the original, which is left untouched).
package enum DarwinFrontend {
    package struct Error: Swift.Error, CustomStringConvertible {
        package var description: String
    }

    /// The corrected compiler goes in `<toolchain>/libexec/xtool-darwin-swift/bin/swiftc`.
    ///
    /// It has to be named `swiftc` and be the compiler SwiftPM picks: SwiftPM appends its own
    /// `-driver-use-frontend-path <swiftc>` after any `-Xswiftc` flags, so that flag can't select it.
    /// Instead it goes first in the toolset's root paths (see ``toolsetForAppleTargets()``), which
    /// SwiftPM searches for `swiftc` for the target only (not for manifests or host tools).
    /// `lib/swift` and the other tools are linked so it finds the same resources as the original.
    static let directoryName = "libexec/xtool-darwin-swift"

    /// A toolset whose `swiftc` builds Apple targets correctly, or `nil` if the default one does.
    package static func toolsetForAppleTargets() async throws -> URL? {
        let original = try await ToolRegistry.locate("swift-frontend").resolvingSymlinksInPath()
        let binDirectory = original.deletingLastPathComponent()
        let root = binDirectory.deletingLastPathComponent()
        let directory = root.appendingPathComponent(directoryName)
        let compiler = directory.appendingPathComponent("bin/swiftc")
        let stamp = directory.appendingPathComponent("stamp")
        let toolset = directory.appendingPathComponent("toolset.json")

        // A copy from the first version of this fix, which SwiftPM ignored.
        for name in ["swift-frontend-xtool-darwin", "swift-frontend-xtool-darwin.stamp"] {
            try? FileManager.default.removeItem(at: binDirectory.appendingPathComponent(name))
        }

        // Rebuild the copy whenever the original changes (e.g. `pkg upgrade swift`).
        let attributes = try FileManager.default.attributesOfItem(atPath: original.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        // v4: earlier versions patched too many sites (breaking the compiler) or too few.
        let key = "v4 \(size) \(Int64(mtime))"
        if let saved = try? String(contentsOf: stamp, encoding: .utf8) {
            if saved == "\(key) ok\n" { return nil }
            if saved == "\(key) patched\n",
               FileManager.default.fileExists(atPath: compiler.path) {
                // Always written, so a toolset from an older xtool gets the current options.
                try toolsetContents(binDirectory: compiler.deletingLastPathComponent()).write(to: toolset)
                return toolset
            }
        }

        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("bin"),
            withIntermediateDirectories: true
        )

        if try await probe(frontend: original) {
            try Data("\(key) ok\n".utf8).write(to: stamp)
            return nil
        }

        FileHandle.standardError.write(Data("""
        Preparing a Swift compiler that lays out types for iOS correctly (once per Swift version)...

        """.utf8))
        let bytes = try Data(contentsOf: original)
        let sites = spareBitsMaskSites(in: bytes)
        guard !sites.isEmpty else {
            throw Error(description: """
            This Swift compiler lays out types for iOS the Android way (wrong pointer spare bits), \
            which makes apps crash on launch, and xtool could not correct a copy of it \
            (\(original.path)). Please report this at https://github.com/xtool-org/xtool/issues
            """)
        }
        try bytes.write(to: compiler)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: compiler.path)

        try linkCompanions(of: directory, root: root, binDirectory: binDirectory)

        let fixed = try await correctMask(in: compiler, original: bytes, sites: sites)
        guard fixed else {
            try? FileManager.default.removeItem(at: directory)
            throw Error(description: """
            This Swift compiler lays out types for iOS the Android way (wrong pointer spare bits), \
            which makes apps crash on launch, and xtool could not find where to correct it \
            (\(original.path), \(sites.count) candidate site(s)). \
            Please report this at https://github.com/xtool-org/xtool/issues
            """)
        }

        try toolsetContents(binDirectory: compiler.deletingLastPathComponent()).write(to: toolset)
        try Data("\(key) patched\n".utf8).write(to: stamp)
        return toolset
    }

    /// The toolset for the corrected compiler in `binDirectory`.
    ///
    /// Clang prefers the C++ library headers next to it (`../include/c++/v1`) over the SDK's.
    /// Termux ships Android's there, whose symbols (`std::__ndk1`) don't exist on Apple platforms,
    /// so C++ code compiles but doesn't link. Xcode's clang has none and uses the SDK's.
    static func toolsetContents(binDirectory: URL) throws -> Data {
        struct Toolset: Encodable {
            struct Tool: Encodable { var extraCLIOptions: [String] }
            var schemaVersion = "1.0"
            var rootPath: String
            var cxxCompiler = Tool(extraCLIOptions: ["-nostdinc++", "-iwithsysroot/usr/include/c++/v1"])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Toolset(rootPath: binDirectory.path))
    }

    /// Same resources and companion tools as the original toolchain at `root`.
    private static func linkCompanions(of directory: URL, root: URL, binDirectory: URL) throws {
        let libDirectory = directory.appendingPathComponent("lib")
        try FileManager.default.createDirectory(at: libDirectory, withIntermediateDirectories: true)
        // All of lib/, in case the copied tools find their libraries through $ORIGIN/../lib.
        for name in try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("lib").path) {
            try? FileManager.default.createSymbolicLink(
                at: libDirectory.appendingPathComponent(name),
                withDestinationURL: root.appendingPathComponent("lib/\(name)")
            )
        }
        try FileManager.default.createSymbolicLink(
            atPath: directory.appendingPathComponent("bin/swift-frontend").path, withDestinationPath: "swiftc"
        )
        // swift-driver looks for swift-frontend next to its own (resolved) path, so it must be a
        // real copy rather than a symlink to the original.
        let driver = binDirectory.appendingPathComponent("swift-driver")
        if FileManager.default.fileExists(atPath: driver.path) {
            try FileManager.default.copyItem(
                at: driver.resolvingSymlinksInPath(),
                to: directory.appendingPathComponent("bin/swift-driver")
            )
        }
        for name in try FileManager.default.contentsOfDirectory(atPath: binDirectory.path)
        where ["swift", "clang", "ld", "lld", "llvm-"].contains(where: name.hasPrefix)
            && !["swiftc", "swift-frontend", "swift-driver"].contains(name) {
            try? FileManager.default.createSymbolicLink(
                at: directory.appendingPathComponent("bin/\(name)"),
                withDestinationURL: binDirectory.appendingPathComponent(name)
            )
        }
    }

    /// Whether `frontend` uses Apple's arm64 spare bits for an iOS target.
    ///
    /// `Probe` fits in 8 bytes only if the top byte of a heap pointer has spare bits.
    static func probe(frontend: URL) async throws -> Bool {
        let directory = try TemporaryDirectory(name: "xtool-frontend-probe")
        let source = directory.url.appendingPathComponent("probe.swift")
        try Data("""
        enum Probe {
          case bytes(Builtin.Int56)
          case object(Builtin.NativeObject)
        }
        public func probeSize() -> Builtin.Word { return Builtin.sizeof(Probe.self) }

        """.utf8).write(to: source)
        let result = try await Subprocess.run(
            .path(FilePath(frontend.path)),
            arguments: [
                "-frontend", "-emit-ir", "-parse-stdlib", "-O",
                "-module-name", "probe", "-target", "arm64-apple-ios17.0",
                source.path, "-o", "-",
            ],
            output: .string(limit: 1 << 20),
            error: .string(limit: 1 << 20),
        )
        guard result.terminationStatus.isSuccess else {
            throw Error(description: """
            Could not check the Swift compiler at \(frontend.path): \(result.standardError)
            """)
        }
        return probeSize(fromIR: result.standardOutput) == 8
    }

    /// The size the probe function returns, from its LLVM IR.
    static func probeSize(fromIR ir: String) -> Int? {
        for line in ir.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("ret i64 ") {
                return Int(trimmed.dropFirst("ret i64 ".count))
            }
        }
        return nil
    }

    // movk xN, #0xf0, lsl #48 (Android mask) and movk xN, #0xf000, lsl #48 (Apple mask)
    static let androidMovk: UInt32 = 0xF2E0_1E00
    static let appleMovk: UInt32 = 0xF2FE_0000
    // mov xN, #7 as either movz or orr (bitmask immediate)
    static let movz7: UInt32 = 0xD280_00E0
    static let orr7: UInt32 = 0xB240_0BE0

    /// Applies the Apple mask at the fewest `sites` that make `compiler` pass the probe.
    ///
    /// The same constant also shows up in the compiler's own Swift code (which runs on Android and
    /// must keep Android's mask), so changing every site breaks the compiler.
    private static func correctMask(in compiler: URL, original bytes: Data, sites: [Int]) async throws -> Bool {
        var applied: Set<Int> = []
        func apply(_ wanted: Set<Int>) throws {
            // Closed before every probe: exec fails with ETXTBSY while the file is open for writing.
            let handle = try FileHandle(forUpdating: compiler)
            defer { try? handle.close() }
            for site in applied.symmetricDifference(wanted) {
                let word = wanted.contains(site) ? correctedWord(at: site, in: bytes) : bytes[site..<site + 4]
                try handle.seek(toOffset: UInt64(site))
                try handle.write(contentsOf: word)
            }
            try handle.synchronize()
            applied = wanted
        }
        let found = try await minimalSubset(of: sites) { subset in
            try apply(Set(subset))
            return (try? await probe(frontend: compiler)) == true
        }
        guard let found else { return false }
        try apply(Set(found))
        return true
    }

    /// A 1-minimal subset of `all` for which `passes` holds (removing any one element breaks it),
    /// found by delta debugging; `nil` if `passes` doesn't hold for `all` itself.
    static func minimalSubset<T: Hashable>(
        of all: [T],
        passes: ([T]) async throws -> Bool
    ) async throws -> [T]? {
        guard try await passes(all) else { return nil }
        var kept = all
        var granularity = 2
        while kept.count > 1 {
            let size = (kept.count + granularity - 1) / granularity
            var reduced = false
            for start in stride(from: 0, to: kept.count, by: size) {
                let chunk = Set(kept[start..<min(start + size, kept.count)])
                let candidate = kept.filter { !chunk.contains($0) }
                if !candidate.isEmpty, try await passes(candidate) {
                    kept = candidate
                    granularity = max(granularity - 1, 2)
                    reduced = true
                    break
                }
            }
            if !reduced {
                if granularity >= kept.count { break }
                granularity = min(kept.count, granularity * 2)
            }
        }
        return kept
    }

    /// Byte offsets of every `movk xN, #0xf0, lsl #48` that follows a `mov xN, #7` (building
    /// `0x00F0000000000007`) in AArch64 code.
    static func spareBitsMaskSites(in data: Data) -> [Int] {
        let window = 16
        var sites: [Int] = []
        data.withUnsafeBytes { raw in
            let words = raw.bindMemory(to: UInt32.self)
            for index in words.indices {
                let word = UInt32(littleEndian: words[index])
                guard word & ~0x1F == androidMovk else { continue }
                let register = word & 0x1F
                let start = max(words.startIndex, index - window)
                let materializesSeven = words[start..<index].contains { previous in
                    let instruction = UInt32(littleEndian: previous)
                    return instruction == movz7 | register || instruction == orr7 | register
                }
                if materializesSeven { sites.append(index * 4) }
            }
        }
        return sites
    }

    /// The instruction at `site` rewritten to build Apple's `0xF000000000000007` instead.
    static func correctedWord(at site: Int, in data: Data) -> Data {
        let word = data[site..<site + 4].enumerated().reduce(UInt32(0)) {
            $0 | UInt32($1.element) << (8 * $1.offset)
        }
        return withUnsafeBytes(of: (appleMovk | (word & 0x1F)).littleEndian) { Data($0) }
    }
}
#endif
