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
/// Apple targets; the original compiler is left untouched.
package enum DarwinFrontend {
    package struct Error: Swift.Error, CustomStringConvertible {
        package var description: String
    }

    /// Name of the corrected copy, placed next to the original so that it finds the same
    /// resource directory (`../lib/swift`).
    static let patchedName = "swift-frontend-xtool-darwin"

    /// The frontend to build Apple targets with, or `nil` if the default one is fine.
    package static func frontendForAppleTargets() async throws -> URL? {
        let original = try await ToolRegistry.locate("swift-frontend").resolvingSymlinksInPath()
        let directory = original.deletingLastPathComponent()
        let patched = directory.appendingPathComponent(patchedName)
        let stamp = directory.appendingPathComponent("\(patchedName).stamp")

        // Rebuild the copy whenever the original changes (e.g. `pkg upgrade swift`).
        let attributes = try FileManager.default.attributesOfItem(atPath: original.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(size) \(Int64(mtime))"
        if let saved = try? String(contentsOf: stamp, encoding: .utf8) {
            if saved == "\(key) ok\n" { return nil }
            if saved == "\(key) patched\n", FileManager.default.fileExists(atPath: patched.path) {
                return patched
            }
        }

        if try await probe(frontend: original) {
            try? Data("\(key) ok\n".utf8).write(to: stamp)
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

        let temporary = directory.appendingPathComponent("\(patchedName).tmp")
        try? FileManager.default.removeItem(at: temporary)
        try bytes.write(to: temporary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temporary.path)
        guard try await probe(frontend: temporary) else {
            try? FileManager.default.removeItem(at: temporary)
            throw Error(description: """
            This Swift compiler lays out types for iOS the Android way (wrong pointer spare bits), \
            which makes apps crash on launch, and xtool's corrected copy of it still does \
            (\(original.path), \(count) place(s) patched). \
            Please report this at https://github.com/xtool-org/xtool/issues
            """)
        }
        try? FileManager.default.removeItem(at: patched)
        try FileManager.default.moveItem(at: temporary, to: patched)
        try Data("\(key) patched\n".utf8).write(to: stamp)
        return patched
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
