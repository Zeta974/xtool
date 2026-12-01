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
        let key = "\(size) \(Int64(mtime))"
        if let saved = try? String(contentsOf: stamp, encoding: .utf8) {
            if saved == "\(key) ok\n" { return nil }
            if saved == "\(key) patched\n",
               FileManager.default.fileExists(atPath: compiler.path),
               FileManager.default.fileExists(atPath: toolset.path) {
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

        var bytes = try Data(contentsOf: original)
        let count = patchSpareBitsMask(in: &bytes)
        guard count > 0 else {
            throw Error(description: """
            This Swift compiler lays out types for iOS the Android way (wrong pointer spare bits), \
            which makes apps crash on launch, and xtool could not correct a copy of it \
            (\(original.path)). Please report this at https://github.com/xtool-org/xtool/issues
            """)
        }
        try bytes.write(to: compiler)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: compiler.path)

        // Same resources and companion tools as the original.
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

        guard try await probe(frontend: compiler) else {
            try? FileManager.default.removeItem(at: directory)
            throw Error(description: """
            This Swift compiler lays out types for iOS the Android way (wrong pointer spare bits), \
            which makes apps crash on launch, and xtool's corrected copy of it still does \
            (\(original.path), \(count) place(s) patched). \
            Please report this at https://github.com/xtool-org/xtool/issues
            """)
        }

        try Data("""
        {
            "schemaVersion": "1.0",
            "rootPath": "\(directory.appendingPathComponent("bin").path)"
        }

        """.utf8).write(to: toolset)
        try Data("\(key) patched\n".utf8).write(to: stamp)
        return toolset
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

    /// Rewrites every `mov xN, #7 … movk xN, #0xf0, lsl #48` pair in AArch64 code to build
    /// `0xF000000000000007` instead of `0x00F0000000000007`. Returns how many were rewritten.
    static func patchSpareBitsMask(in data: inout Data) -> Int {
        let window = 16
        var patched = 0
        data.withUnsafeMutableBytes { raw in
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
                guard materializesSeven else { continue }
                words[index] = (appleMovk | register).littleEndian
                patched += 1
            }
        }
        return patched
    }
}
