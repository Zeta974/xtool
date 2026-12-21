import XCLIUtils
import Foundation
import XKit
import ArgumentParser
import Dependencies
import PackLib
import XUtils
import Subprocess

struct SDKCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "sdk",
        abstract: "Manage the Darwin Swift SDK",
        subcommands: [
            DevSDKInstallCommand.self,
            DevSDKGetCommand.self,
            DevSDKUpdateCommand.self,
            DevSDKRemoveCommand.self,
            DevSDKListCommand.self,
            DevSDKUseCommand.self,
            DevSDKBuildCommand.self,
            DevSDKStatusCommand.self,
        ],
        defaultSubcommand: DevSDKInstallCommand.self
    )
}

struct DevSDKBuildCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "build",
        abstract: "Build the Darwin SDK from Xcode.xip"
    )

    @Argument(
        help: "Path to Xcode.xip or Xcode.app",
        completion: .file(extensions: ["xip", "app"])
    )
    var path: String

    @Argument(
        help: "Output directory"
    )
    var outputDir: String

    @Option(
        help: ArgumentHelp(
            "The architecture of the Linux host the SDK is being built for.",
            discussion: "Defaults to 'auto', which attempts to match the current host architecture."
        )
    ) var arch: ArchSelection = .auto

    func run() async throws {
        let builderArch = try arch.sdkBuilderArch
        let input = try SDKBuilder.Input(path: path)
        let output = URL(fileURLWithPath: outputDir, isDirectory: true).appending(path: "darwin.xtoolsdk")
        let builder = SDKBuilder(input: input, output: output, arch: builderArch, mode: .buildSlim)
        try await builder.buildSDK()
        d.out.print("Built SDK at \(output.path). You can install it with `xtool sdk install`.")
    }
}

enum ArchSelection: String, ExpressibleByArgument {
    case auto
    case x86_64
    case arm64

    var sdkBuilderArch: SDKBuilder.Arch {
        get throws {
            switch self {
            case .auto:
                #if arch(arm64)
                .aarch64
                #elseif arch(x86_64)
                .x86_64
                #else
                throw Console.Error("Could not auto-detect target architecture. Please specify one with '--arch'.")
                #endif
            case .arm64: .aarch64
            case .x86_64: .x86_64
            }
        }
    }
}

struct DevSDKInstallCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "install",
        abstract: "Install the Darwin Swift SDK"
    )

    @Argument(
        help: "Path to Xcode.xip, Xcode.app, or darwin.xtoolsdk",
        completion: .file(extensions: ["xip", "app", "xtoolsdk"])
    )
    var path: String

    @Flag(
        help: "Install a slim SDK (uses less disk space). Slim SDKs cannot be updated in place."
    )
    var slim = false

    @Flag(
        help: ArgumentHelp(
            "Replace the active SDK instead of keeping it next to the new one",
            discussion: """
            By default, an SDK of another iOS version stays installed, so each project can build \
            with the SDK of its own Xcode version. Each SDK takes several GB.
            """
        )
    )
    var replace = false

    func run() async throws {
        try await InstallSDKOperation(path: path, slim: slim, keepOthers: !replace).run()
    }
}

struct DevSDKUpdateCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "update",
        abstract: "Update the installed Darwin Swift SDK"
    )

    func run() async throws {
        try await UpdateSDKOperation().run()
    }
}

struct DevSDKRemoveCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "remove",
        abstract: "Remove a Darwin Swift SDK"
    )

    @Argument(help: "iOS SDK or Xcode version of the SDK to remove (default: the active SDK)")
    var version: String?

    func run() async throws {
        let sdk: DarwinSDK
        if let version {
            guard let match = try DarwinSDK.installed(matching: version) else {
                throw Console.Error("No installed SDK matches \(version). See `xtool sdk list`.")
            }
            sdk = match
        } else {
            guard let active = try DarwinSDK.current() else {
                throw Console.Error("Cannot remove SDK: no Darwin SDK installed")
            }
            sdk = active
        }
        let name = sdk.displayName
        try sdk.remove()
        d.out.print("Uninstalled the SDK \(name)")
        if sdk.isActive, let next = try DarwinSDK.stored().max(by: {
            DarwinSDK.isOlder($0.iOSVersion ?? "0", than: $1.iOSVersion ?? "0")
        }) {
            let active = try next.activate()
            d.out.print("The SDK \(active.displayName) is now active.")
        }
    }
}

struct DevSDKListCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List the installed Darwin Swift SDKs"
    )

    func run() async throws {
        let sdks = try DarwinSDK.installed()
        guard !sdks.isEmpty else {
            d.out.print("No Darwin SDK installed. Install one with `xtool sdk install`.")
            return
        }
        for sdk in sdks {
            let state = sdk.isActive ? " (active)" : ""
            let outdated = sdk.isUpToDate() ? "" : " (built by an older xtool; install it again to use it)"
            d.out.print("- \(sdk.displayName)\(state)\(outdated)")
        }
        d.out.print("""

        Each build uses the SDK of the project's Xcode version when it's installed (from \
        --xcode-version, xtool.yml, XTOOL_XCODE_VERSION, .xcode-version or the Xcode project).
        """)
    }
}

struct DevSDKUseCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "use",
        abstract: "Make an installed Darwin Swift SDK the active one"
    )

    @Argument(help: "iOS SDK or Xcode version of the SDK, e.g. 26.2 or 26.3")
    var version: String

    func run() async throws {
        guard let sdk = try DarwinSDK.installed(matching: version) else {
            throw Console.Error("No installed SDK matches \(version). See `xtool sdk list`.")
        }
        let active = try sdk.activate()
        d.out.print("The SDK \(active.displayName) is now active.")
    }
}

struct DevSDKStatusCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Get the status of the Darwin Swift SDK"
    )

    func run() async throws {
        if let sdk = try DarwinSDK.current() {
            d.out.print("Darwin SDK is installed")
            d.out.print("  Path: \(sdk.bundle.path)")
            d.out.print("  Flavor: \(sdk.flavor)")
            d.out.print("  Version: \(sdk.version)")
        } else {
            d.out.print("Not installed")
        }
    }
}

extension DarwinSDK {
    func isUpToDate() -> Bool {
        version == SDKBuilder.currentSDKVersion
    }

    /// Whether only the downloaded tools (linker, macros) are from another xtool. Builds
    /// update those in place, without needing Xcode again.
    func hasOutdatedTools() -> Bool {
        guard isUpToDate() else { return false }
        let file = bundle.appending(path: SDKBuilder.toolsVersionFileName)
        let installed = (try? String(contentsOf: file, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return installed != SDKBuilder.currentToolsVersion
    }
}

struct EnsureSDKOperation {
    let quiet: Bool

    func run() async throws {
        #if os(macOS)
        if !quiet {
            d.out.print("Skipping Darwin SDK setup since we're on macOS.")
        }
        #else
        do {
            try await SDKBuilder.updateTools()
        } catch where !(error is CancellationError || Task.isCancelled) {
            // The older tools still work, e.g. when offline.
            d.out.print("warning: Couldn't update the SDK's linker and macros, using the older ones: \(error)")
        }

        let sdk = try DarwinSDK.current()
        switch sdk.map({ ($0.isUpToDate(), $0.flavor) }) {
        case (true, _)?: // swiftlint:disable:this optional_enum_case_matching
            if !quiet {
                d.out.print("Darwin SDK is up to date.")
            }
        case (false, .slim)?: // swiftlint:disable:this optional_enum_case_matching
            throw Console.Error("""
            Darwin SDK is out of date, and was installed in 'slim' mode.

            Slim SDKs take less disk space, but can't be auto-updated.
            Please install a new SDK with
                xtool sdk install [--slim]
            """)
        case (false, .normal)?: // swiftlint:disable:this optional_enum_case_matching
            d.out.print("Darwin SDK is out of date. Rebuilding...")
            try await UpdateSDKOperation().run()
        case (false, .legacy)?: // swiftlint:disable:this optional_enum_case_matching
            d.out.print("""
            Darwin SDK is incompatible: built with an older version of xtool.

            Requesting re-install. This is a one-time rebuild; after this,
            xtool will be able to resolve incompatibilities automatically.

            """)
            try await generateSDK()
        case nil:
            d.out.print("Now generating the Darwin SDK.\n")
            try await generateSDK()
        }

        func generateSDK() async throws {
            let path = try await Console.prompt("""
            Please download Xcode from http://developer.apple.com/download/all/?q=Xcode
            and enter the path to the downloaded Xcode.xip.
            (Or stop here and run `xtool sdk get <Xcode version>`, which shows the link and
            installs the SDK once the download is done.)

            Path to Xcode.xip: \("" /* pacify swiftlint trailing_whitespace */)
            """)

            let expanded = (path as NSString).expandingTildeInPath

            try await InstallSDKOperation(path: expanded).run()
        }
        #endif
    }
}

struct InstallSDKOperation {
    let path: String
    let slim: Bool
    /// Keep an installed SDK of another iOS version next to the new one.
    let keepOthers: Bool

    init(path: String, slim: Bool = false, keepOthers: Bool = true) {
        self.path = path
        self.slim = slim
        self.keepOthers = keepOthers
    }

    func run() async throws {
        #if os(macOS)
        d.out.print("Skipping SDK install; the iOS SDK ships with Xcode on macOS")
        #else

        let temporaryBundle = try DarwinSDK.prepareTemporaryBundle()

        if path.hasSuffix(".xtoolsdk") {
            d.out.print("Installing prebuilt SDK...")
            try await FileManager.default.copyItem(at: URL(filePath: path), to: temporaryBundle.url, preserveOwner: false)
            // It may come from another machine: make it usable here (this was `adopt-sdk` on Android).
            for warning in try SDKBuilder.adoptForThisHost(temporaryBundle.url) {
                d.out.print("Warning: \(warning)")
            }
        } else {
            // validate input before removing existing SDK
            let input = try SDKBuilder.Input(path: path)
            let arch = try ArchSelection.auto.sdkBuilderArch

            let mode: SDKBuilder.Mode = slim ? .buildSlim : .buildNormal
            let builder = SDKBuilder(input: input, output: temporaryBundle.url, arch: arch, mode: mode)
            try await builder.buildSDK()
        }

        let newVersion = DarwinSDK(bundle: temporaryBundle.url)?.iOSVersion
        for stored in try DarwinSDK.stored() where stored.iOSVersion == newVersion {
            try stored.remove()
        }
        if let sdk = try DarwinSDK.current() {
            if keepOthers && sdk.iOSVersion != newVersion && sdk.isUpToDate() {
                try DarwinSDK.storeActive()
                d.out.print("""
                Kept the SDK \(sdk.displayName) installed too. Remove it with \
                `xtool sdk remove \(sdk.iOSVersion ?? "")` if you need the space.
                """)
            } else {
                d.out.print("Removing existing SDK...")
                try sdk.remove()
            }
        }

        try await temporaryBundle.install()
        #endif
    }
}

struct UpdateSDKOperation {
    func run() async throws {
        #if os(macOS)
        d.out.print("Skipping SDK install; the iOS SDK ships with Xcode on macOS")
        #else
        guard let existing = try DarwinSDK.current() else {
            throw Console.Error("Could not locate existing SDK; cannot perform update.")
        }
        if existing.hasOutdatedTools() {
            try await SDKBuilder.updateTools()
            d.out.print("Updated SDK")
            return
        }
        let xcode = existing.bundle.appendingPathComponent("Xcode.app")
        guard xcode.dirExists else {
            // This includes prebuilt .xtoolsdk installs and installs created with --slim.
            throw Console.Error("""
            The installed SDK was built in 'slim' mode and cannot be updated in place. \
            Please install a new copy with `xtool sdk install`.
            """)
        }

        let input = try SDKBuilder.Input(path: xcode.path)
        let arch = try ArchSelection.auto.sdkBuilderArch

        let temporaryBundle = try DarwinSDK.prepareTemporaryBundle()
        let builder = SDKBuilder(input: input, output: temporaryBundle.url, arch: arch, mode: .update)
        try await builder.buildSDK()

        guard DarwinSDK(bundle: temporaryBundle.url) != nil else {
            throw Console.Error("Invalid Darwin SDK at '\(temporaryBundle.url.path)'")
        }

        try FileManager.default.moveItem(
            at: xcode,
            to: temporaryBundle.url.appendingPathComponent("Xcode.app")
        )
        try existing.remove()
        try await temporaryBundle.install()

        d.out.print("Updated SDK")
        #endif
    }
}
