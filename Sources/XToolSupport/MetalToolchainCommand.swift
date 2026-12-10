import Foundation
import ArgumentParser
import Dependencies
import PackLib
import XUtils

struct MetalToolchainCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "metal-toolchain",
        abstract: "Manage Apple's Metal shader compiler on Linux and Android",
        discussion: """
        xtool compiles Metal shaders (.metal) with Apple's "Metal Developer Tools for Windows", \
        run with Wine. On Android (Termux), install Wine with: pkg install x11-repo && pkg install hangover-wine 7zip
        """,
        subcommands: [
            MetalToolchainInstallCommand.self,
            MetalToolchainUninstallCommand.self,
            MetalToolchainStatusCommand.self,
        ]
    )
}

struct MetalToolchainInstallCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "install",
        abstract: "Install the Metal toolchain"
    )

    @Argument(
        help: """
        Path to Apple's Metal Developer Tools for Windows installer (.exe). Without it, xtool \
        downloads it: with your xtool Apple ID login if Apple accepts it, else through your browser.
        """,
        completion: .file(extensions: ["exe"])
    )
    var installerPath: String?

    @Flag(help: "Download the installer through the browser, without trying the Apple ID login.")
    var browser = false

    func run() async throws {
        #if os(macOS)
        d.out.print("On macOS xtool uses Xcode's Metal toolchain: xcodebuild -downloadComponent metalToolchain")
        #else
        let installer: URL
        if let installerPath {
            installer = URL(fileURLWithPath: installerPath)
        } else {
            installer = try await MetalInstallerDownload(log: { d.out.print($0) }).fetch(
                into: d.persistentDirectory.appendingPathComponent("metal-installer", isDirectory: true),
                useAppleID: !browser
            )
        }
        try await MetalToolchain().install(installer: installer, log: { d.out.print($0) })
        #endif
    }
}

struct MetalToolchainUninstallCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "uninstall",
        abstract: "Uninstall the Metal toolchain"
    )

    func run() async throws {
        #if os(macOS)
        d.out.print("On macOS xtool uses Xcode's Metal toolchain: xcodebuild -deleteComponent metalToolchain")
        #else
        if try MetalToolchain().uninstall() {
            d.out.print("Uninstalled Metal toolchain")
        } else {
            d.out.print("Metal toolchain is not installed")
        }
        #endif
    }
}

struct MetalToolchainStatusCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Show whether the Metal toolchain is installed",
        discussion: "Exits with status 1 if it isn't installed or doesn't run."
    )

    func run() async throws {
        let toolchain = MetalToolchain()
        guard toolchain.isInstalled else {
            d.out.print("Metal toolchain status: not installed")
            throw ExitCode(1)
        }
        d.out.print("Metal toolchain status: installed")
        #if !os(macOS)
        d.out.print("Path: \(toolchain.toolsDirectory.path)")
        #endif
        let version = try await toolchain.version()
        let number = version.firstMatch(of: /version ([0-9.]+)/).map { String($0.1) } ?? version
        d.out.print("Version: \(number)")
        d.out.print("Compiler: \(version)")
    }
}
