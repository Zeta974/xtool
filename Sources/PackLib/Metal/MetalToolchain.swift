#if canImport(Subprocess)
import Foundation
import Dependencies
import Subprocess
import XUtils

/// Apple's Metal compiler (`metal`), which turns `.metal` shaders into `.air` files and links
/// them into a `.metallib`.
///
/// On macOS it's the toolchain Xcode installs (found with `xcrun`). Elsewhere it's Apple's
/// "Metal Developer Tools for Windows", run with Wine. On ARM64 (Android/Termux, ARM64 Linux)
/// Wine needs Hangover's emulator DLLs to run these x86_64 tools, see ``HangoverEmulators``.
///
/// Everything lives in `<xtool config>/metal`:
/// - `wine`: the Wine prefix; the tools are in `drive_c/Program Files/Metal Developer Tools`.
/// - `emulators`: Hangover's emulator DLLs, if xtool had to download them.
/// - `installed`: written once the toolchain works.
public struct MetalToolchain: Sendable {
    public var directory: URL

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            @Dependency(\.persistentDirectory) var persistentDirectory
            self.directory = persistentDirectory.appendingPathComponent("metal", isDirectory: true)
        }
    }

    var installMarker: URL { directory.appendingPathComponent("installed") }
    var winePrefix: URL { directory.appendingPathComponent("wine", isDirectory: true) }
    var emulatorsDirectory: URL { directory.appendingPathComponent("emulators", isDirectory: true) }
    var system32: URL { winePrefix.appendingPathComponent("drive_c/windows/system32", isDirectory: true) }

    public var toolsDirectory: URL {
        winePrefix.appendingPathComponent("drive_c/Program Files/Metal Developer Tools", isDirectory: true)
    }

    var metalExecutable: URL { toolsDirectory.appendingPathComponent("bin/metal.exe") }

    public var isInstalled: Bool {
        #if os(macOS)
        true
        #else
        FileManager.default.fileExists(atPath: installMarker.path)
            && FileManager.default.fileExists(atPath: metalExecutable.path)
        #endif
    }

    public static let notInstalledMessage = """
    Apple's Metal toolchain isn't installed. Download "Metal Developer Tools for Windows" from \
    https://developer.apple.com/download/all/?q=metal%20developer%20tools%20for%20windows \
    (free Apple Account), then run:
      xtool metal-toolchain install <path to the installer .exe>
    """

    // MARK: - Running metal

    /// A `metal` invocation with these arguments. On Wine, paths in the arguments must already
    /// be Windows paths (see ``windowsPath(_:)``).
    public func metalCommand(
        _ arguments: [String],
        workingDirectory: URL? = nil,
        skipInstallCheck: Bool = false
    ) async throws -> Subprocess.Configuration {
        #if os(macOS)
        return Subprocess.Configuration(
            executable: .path("/usr/bin/xcrun"),
            arguments: Arguments(["-sdk", "iphoneos", "metal"] + arguments),
            workingDirectory: workingDirectory.map { FilePath($0.path) },
            platformOptions: .withGracefulShutDown
        )
        #else
        guard skipInstallCheck || isInstalled else {
            throw StringError(Self.notInstalledMessage)
        }
        return try await wineCommand([metalExecutable.path] + arguments, workingDirectory: workingDirectory)
        #endif
    }

    /// The path Windows tools see for a Unix path: Wine maps `/` to drive `Z:`.
    public func windowsPath(_ url: URL) -> String {
        #if os(macOS)
        url.path
        #else
        "Z:" + url.standardizedFileURL.path.replacingOccurrences(of: "/", with: "\\")
        #endif
    }

    /// The first line of `metal --version`, e.g. `Apple metal version 32023.850 (metalfe-custom-windows)`.
    public func version(skipInstallCheck: Bool = false) async throws -> String {
        let config = try await metalCommand(["--version"], skipInstallCheck: skipInstallCheck)
        let result = try await Subprocess.run(config, output: .string(limit: .max), error: .data(limit: .max))
        let output = result.standardOutput
        guard result.terminationStatus.isSuccess, let line = output.split(separator: "\n").first,
              line.hasPrefix("Apple metal version") else {
            let error = String(decoding: result.standardError, as: UTF8.self)
            throw StringError("Couldn't run Apple's Metal compiler (\(result.terminationStatus)):\n\(output)\(error)")
        }
        return String(line).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Wine

    /// The Wine to use: `$XTOOL_WINE`, else Termux's `hangover-wine`, else `wine`.
    func wineExecutable() async throws -> FilePath {
        let environment = ProcessInfo.processInfo.environment
        if let custom = environment["XTOOL_WINE"], !custom.isEmpty {
            return FilePath(custom)
        }
        for name in ["hangover-wine", "wine"] {
            if let path = try? await Executable.name(name).resolveExecutablePath(in: .inherit) {
                return path
            }
        }
        throw StringError("""
        xtool needs Wine to run Apple's Metal compiler. On Termux: pkg install x11-repo && pkg install hangover-wine. \
        Elsewhere, install Wine (on ARM64 Linux, Hangover: https://github.com/AndreRH/hangover).
        """)
    }

    func wineCommand(_ arguments: [String], workingDirectory: URL? = nil) async throws -> Subprocess.Configuration {
        Subprocess.Configuration(
            executable: .path(try await wineExecutable()),
            arguments: Arguments(arguments),
            environment: .inherit.updating([
                "WINEPREFIX": winePrefix.path,
                // Wine's own messages are noise here; real errors come from metal itself.
                "WINEDEBUG": ProcessInfo.processInfo.environment["WINEDEBUG"] ?? "-all",
                // No desktop integration, .NET or browser engine needed for command line tools.
                "WINEDLLOVERRIDES": "winemenubuilder.exe=d;mscoree=d;mshtml=d",
                "DISPLAY": nil,
                "WAYLAND_DISPLAY": nil,
            ]),
            workingDirectory: workingDirectory.map { FilePath($0.path) },
            platformOptions: .withGracefulShutDown
        )
    }

    func runWine(_ arguments: [String], workingDirectory: URL? = nil) async throws {
        let config = try await wineCommand(arguments, workingDirectory: workingDirectory)
        let result = try await Subprocess.run(config, output: .discarded, error: .data(limit: .max))
        guard result.terminationStatus.isSuccess else {
            throw StringError("""
            wine \(arguments.joined(separator: " ")) failed (\(result.terminationStatus)):
            \(String(decoding: result.standardError, as: UTF8.self))
            """)
        }
    }

    // MARK: - Install

    /// Installs the tools from Apple's "Metal Developer Tools for Windows" installer.
    ///
    /// The installer is unpacked with 7-Zip rather than run: it's a 32-bit x86 program, and
    /// 32-bit emulation doesn't work with Hangover on Android. Without 7-Zip it's run silently
    /// under Wine instead, as upstream xtool does.
    public func install(installer: URL, log: @Sendable (String) -> Void) async throws {
        #if os(macOS)
        log("On macOS xtool uses Xcode's Metal toolchain: xcodebuild -downloadComponent metalToolchain")
        #else
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: installer.path) else {
            throw StringError("Installer not found at '\(installer.path)'")
        }
        try uninstall()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        try await ProgressLine(label: "Setting up Wine").timed {
            try await runWine([#"C:\windows\system32\cmd.exe"#, "/c", "exit", "0"])
        }
        try await HangoverEmulators(toolchain: self).ensureInstalled(log: log)

        if let sevenZip = Self.sevenZip() {
            try await unpack(installer: installer, with: sevenZip)
        } else {
            log("7-Zip not found (on Termux: pkg install 7zip); running the Metal installer under Wine instead")
            try await ProgressLine(label: "Running the Metal installer").timed {
                try await runWine([windowsPath(installer), "/S"])
            }
        }
        guard fileManager.fileExists(atPath: metalExecutable.path) else {
            throw StringError("The installer didn't contain bin/metal.exe. Is it \"Metal Developer Tools for Windows\"?")
        }
        let version = try await version(skipInstallCheck: true)
        try Data().write(to: installMarker)
        log("Installed \(version)")
        #endif
    }

    /// Removes the toolchain. Returns whether there was anything to remove.
    @discardableResult
    public func uninstall() throws -> Bool {
        do {
            try FileManager.default.removeItem(at: directory)
            return true
        } catch CocoaError.fileNoSuchFile {
            return false
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
            return false
        }
    }

    /// The tools' root is the folder whose bin/ holds metal.exe (the shallowest one).
    /// (Synchronous: directory enumerators can't be iterated from async code on macOS.)
    static func findMetalExecutable(in directory: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else {
            return nil
        }
        var candidates: [URL] = []
        for case let url as URL in enumerator
        where url.lastPathComponent.lowercased() == "metal.exe"
            && url.deletingLastPathComponent().lastPathComponent.lowercased() == "bin" {
            candidates.append(url)
        }
        return candidates.min { $0.pathComponents.count < $1.pathComponents.count }
    }

    static func sevenZip() -> String? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        for name in ["7z", "7zz", "7za"] {
            for directory in path.split(separator: ":") {
                let candidate = "\(directory)/\(name)"
                if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
            }
        }
        return nil
    }

    private func unpack(installer: URL, with sevenZip: String) async throws {
        let fileManager = FileManager.default
        let staging = directory.appendingPathComponent("unpacked", isDirectory: true)
        try? fileManager.removeItem(at: staging)
        defer { try? fileManager.removeItem(at: staging) }
        // 7-Zip draws its own percentage on a terminal (-bsp2: progress to stderr).
        let progress = ProgressLine(label: "Unpacking the Metal installer")
        if ProgressLine.isInteractive { stderrPrint("[\(progress.label)] ", terminator: "") }
        let start = ContinuousClock.now
        try await Subprocess.run(
            .path(FilePath(sevenZip)),
            arguments: ["x", "-y", "-bso0", ProgressLine.isInteractive ? "-bsp2" : "-bsp0", "-o\(staging.path)", installer.path],
            output: .discarded,
            error: .currentStandardError
        ).checkSuccess()
        progress.finish("done in \(ProgressLine.format(ContinuousClock.now - start))")

        guard let metal = Self.findMetalExecutable(in: staging) else {
            throw StringError("The installer didn't contain bin/metal.exe. Is it \"Metal Developer Tools for Windows\"?")
        }
        let root = metal.deletingLastPathComponent().deletingLastPathComponent()
        try fileManager.createDirectory(at: toolsDirectory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fileManager.removeItem(at: toolsDirectory)
        try fileManager.moveItem(at: root, to: toolsDirectory)
    }
}
#endif
