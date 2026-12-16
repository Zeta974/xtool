#if canImport(Subprocess)
import Foundation
import Crypto
import Subprocess
import XUtils

/// Hangover's emulator DLLs, which let ARM64 Wine run x86 Windows programs:
/// `libarm64ecfex.dll` (x86_64, FEX: what `metal.exe` needs), `libwow64fex.dll` and
/// `wowbox64.dll` (32-bit x86).
///
/// Termux's `hangover-wine` 11.16 is meant to ship them but only has the `xtajit64.dll` stub,
/// so Wine fails to start x86 programs with `c0000135` (DLL not found). xtool then copies them
/// into the Wine prefix: from the Wine install if they are there, else from Hangover's release
/// on GitHub. Only the three small packages are fetched from that 300 MB release (it's an
/// uncompressed tar, so HTTP range requests can pick them out): about 2.3 MB.
struct HangoverEmulators: Sendable {
    var toolchain: MetalToolchain

    static let dlls = ["libarm64ecfex.dll", "libwow64fex.dll", "wowbox64.dll"]

    /// SHA-256 of the DLLs in Hangover's release, for the versions xtool knows.
    static let knownHashes: [String: [String: String]] = [
        "11.16": [
            "libarm64ecfex.dll": "45522fdea5edaf58066d0f265c0b42a4eac361393718625caf4a3639bf9246bf",
            "libwow64fex.dll": "e1d58bbda509f080518b9910a33209e26a49c7050b97612793c8c2aa18f74ea8",
            "wowbox64.dll": "58d036888d638f05a72193702f97071aabc9baf7959e7736d48d9c450acc3440",
        ],
    ]

    static var isARM64Host: Bool {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }

    func ensureInstalled(log: @Sendable (String) -> Void) async throws {
        guard Self.isARM64Host else { return }
        let fileManager = FileManager.default
        let system32 = toolchain.system32
        let missing = Self.dlls.filter { !fileManager.fileExists(atPath: system32.appendingPathComponent($0).path) }
        guard !missing.isEmpty else { return }

        let wine = try await toolchain.wineExecutable()
        // Wine itself may ship them (a complete Hangover install does).
        for directory in Self.wineDLLDirectories(wine: wine) {
            for dll in missing where fileManager.fileExists(atPath: directory.appendingPathComponent(dll).path) {
                try Self.copy(directory.appendingPathComponent(dll), to: system32.appendingPathComponent(dll))
            }
        }
        let stillMissing = Self.dlls.filter { !fileManager.fileExists(atPath: system32.appendingPathComponent($0).path) }
        guard !stillMissing.isEmpty else { return }

        let cache = toolchain.emulatorsDirectory
        if !stillMissing.allSatisfy({ fileManager.fileExists(atPath: cache.appendingPathComponent($0).path) }) {
            let version = await Self.hangoverVersion(wine: wine)
            log("Your Wine lacks Hangover's x86 emulators; downloading them from Hangover \(version) (about 2.3 MB)")
            try await download(version: version, into: cache)
        }
        for dll in stillMissing {
            try Self.copy(cache.appendingPathComponent(dll), to: system32.appendingPathComponent(dll))
        }
    }

    private static func copy(_ source: URL, to destination: URL) throws {
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: destination)
    }

    /// Where a Wine install keeps its ARM64 PE DLLs, e.g. `$PREFIX/opt/hangover-wine/lib/wine/aarch64-windows`.
    static func wineDLLDirectories(wine: FilePath) -> [URL] {
        var roots: [URL] = []
        let wineURL = URL(fileURLWithPath: wine.string).resolvingSymlinksInPath()
        roots.append(wineURL.deletingLastPathComponent().deletingLastPathComponent())
        // Termux's hangover-wine is a wrapper script in $PREFIX/bin.
        if let prefix = ProcessInfo.processInfo.environment["PREFIX"] {
            roots.append(URL(fileURLWithPath: prefix).appendingPathComponent("opt/hangover-wine"))
        }
        return roots.flatMap { root in
            ["lib/wine/aarch64-windows", "lib64/wine/aarch64-windows"].map { root.appendingPathComponent($0) }
        }
    }

    /// Hangover's version from `wine --version` (`wine-11.16`), else the one Termux packages.
    static func hangoverVersion(wine: FilePath) async -> String {
        let output = try? await Subprocess.run(
            .path(wine), arguments: ["--version"], output: .string(limit: 4096), error: .discarded
        ).standardOutput
        if let output, let match = output.firstMatch(of: /(\d+\.\d+)/) {
            return String(match.1)
        }
        return "11.16"
    }

    // MARK: - Download

    func download(version: String, into cache: URL) async throws {
        let url = "https://github.com/AndreRH/hangover/releases/download/hangover-\(version)/"
            + "hangover_\(version)_ubuntu2204_jammy_arm64.tar"
        let fileManager = FileManager.default
        let staging = cache.appendingPathComponent("download", isDirectory: true)
        try? fileManager.removeItem(at: staging)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        // Walk the tar's headers to find the packages we need, then fetch only those.
        let progress = ProgressLine(label: "Downloading x86 emulators")
        progress.update("finding packages")
        let wanted = Self.dlls.map { "hangover-\($0.dropLast(".dll".count))_" }
        var entries: [(prefix: String, name: String, range: Range<Int>)] = []
        var offset = 0
        while entries.count < wanted.count {
            let header = try await Self.fetch(url, range: offset..<(offset + 512))
            guard header.count == 512, header.contains(where: { $0 != 0 }) else { break }
            let name = String(decoding: header[0..<100].prefix { $0 != 0 }, as: UTF8.self)
            let sizeField = String(decoding: header[124..<136].prefix { $0 != 0 && $0 != 0x20 }, as: UTF8.self)
            guard let size = Int(sizeField, radix: 8) else {
                throw StringError("Unexpected data in Hangover's release archive")
            }
            if let prefix = wanted.first(where: { name.hasPrefix($0) && name.hasSuffix(".deb") }), size > 0 {
                entries.append((prefix, name, (offset + 512)..<(offset + 512 + size)))
            }
            offset += 512 + (size + 511) / 512 * 512
        }

        let total = entries.reduce(0) { $0 + $1.range.count }
        let chunk = 256 * 1024
        var done = 0
        var found: [String: URL] = [:]
        for entry in entries {
            var data = Data()
            var start = entry.range.lowerBound
            while start < entry.range.upperBound {
                let end = min(start + chunk, entry.range.upperBound)
                data += try await Self.fetch(url, range: start..<end)
                done += end - start
                start = end
                progress.update(ProgressLine.percent(done, of: total))
            }
            let deb = staging.appendingPathComponent(entry.name)
            try data.write(to: deb)
            found[entry.prefix] = deb
        }
        progress.finish(ProgressLine.percent(done, of: total))

        try fileManager.createDirectory(at: cache, withIntermediateDirectories: true)
        for dll in Self.dlls {
            let prefix = "hangover-\(dll.dropLast(".dll".count))_"
            guard let deb = found[prefix] else {
                throw StringError("Hangover \(version)'s release has no package for \(dll)")
            }
            let data = try await Self.extract(file: "usr/lib/wine/aarch64-windows/\(dll)", fromDeb: deb, staging: staging)
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if let expected = Self.knownHashes[version]?[dll], hash != expected {
                throw StringError("\(dll) from Hangover \(version) doesn't match its known checksum")
            }
            try data.write(to: cache.appendingPathComponent(dll))
        }
    }

    private static func fetch(_ url: String, range: Range<Int>) async throws -> Data {
        try await Subprocess.run(
            .name("curl"),
            arguments: ["-fsSL", "--retry", "3", "-r", "\(range.lowerBound)-\(range.upperBound - 1)", url],
            output: .data(limit: .max),
            error: .currentStandardError
        ).checkSuccess().standardOutput
    }

    /// Extracts one file from a .deb (an `ar` archive holding `data.tar.*`).
    private static func extract(file: String, fromDeb deb: URL, staging: URL) async throws -> Data {
        let archive = try Data(contentsOf: deb)
        guard archive.starts(with: Data("!<arch>\n".utf8)) else {
            throw StringError("\(deb.lastPathComponent) isn't a Debian package")
        }
        var offset = 8
        while offset + 60 <= archive.count {
            let header = archive[archive.startIndex + offset ..< archive.startIndex + offset + 60]
            let name = String(decoding: header.prefix(16), as: UTF8.self)
                .trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let size = Int(String(decoding: header.dropFirst(48).prefix(10), as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)) ?? 0
            let start = archive.startIndex + offset + 60
            if name.hasPrefix("data.tar") {
                let tarball = staging.appendingPathComponent(name)
                try archive[start ..< start + size].write(to: tarball)
                let result = try await Subprocess.run(
                    .name("tar"),
                    arguments: ["-xOf", tarball.path, "./\(file)"],
                    output: .data(limit: .max),
                    error: .currentStandardError
                )
                guard result.terminationStatus.isSuccess else {
                    throw StringError("Couldn't unpack \(name) from \(deb.lastPathComponent) (needs xz: pkg install xz-utils)")
                }
                return result.standardOutput
            }
            offset += 60 + size + (size % 2)
        }
        throw StringError("\(deb.lastPathComponent) has no data archive")
    }
}
#endif
