import Foundation

/// A stand-in for macOS's `xcrun`, which build scripts use to find SDKs and developer tools
/// (e.g. `xcrun --sdk iphoneos --show-sdk-path`, `xcrun swift run ...`).
///
/// SDKs are looked up in the xtool Darwin SDK (`DEVELOPER_DIR`, which xtool sets for build
/// scripts); tools in the SDK's toolset and then in `PATH`.
public struct Xcrun: Sendable {
    public enum Action: Equatable, Sendable {
        /// Print this text and exit successfully.
        case output(String)
        /// Run the tool with these arguments, adding these environment variables.
        case run(tool: String, arguments: [String], environment: [String: String])
        case fail(String, status: Int32)
    }

    public var environment: [String: String]
    /// Where to look for a tool before `PATH`.
    public var toolDirectories: [URL]

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        toolDirectories: [URL]? = nil
    ) {
        self.environment = environment
        if let toolDirectories {
            self.toolDirectories = toolDirectories
        } else if let developer = Self.developerDirectory(environment: environment) {
            self.toolDirectories = [
                developer.appendingPathComponent("Toolchains/XcodeDefault.xctoolchain/usr/bin"),
                developer.appendingPathComponent("usr/bin"),
                developer.deletingLastPathComponent().appendingPathComponent("toolset/bin"),
            ]
        } else {
            self.toolDirectories = []
        }
    }

    static func developerDirectory(environment: [String: String]) -> URL? {
        let configured = environment["DEVELOPER_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        // SwiftBuild sets it to the Swift toolchain's folder off macOS, which has no SDKs.
        if let configured, configured.appendingPathComponent("Platforms").dirExists {
            return configured
        }
        return (try? DarwinSDK.current())?.developerDirectory ?? configured
    }

    static let platforms: [String: String] = [
        "iphoneos": "iPhoneOS",
        "iphonesimulator": "iPhoneSimulator",
        "macosx": "MacOSX",
        "appletvos": "AppleTVOS",
        "appletvsimulator": "AppleTVSimulator",
        "watchos": "WatchOS",
        "watchsimulator": "WatchSimulator",
        "xros": "XROS",
        "xrsimulator": "XRSimulator",
    ]

    /// Tools whose LLVM equivalent works on Mach-O files, when the Apple tool isn't there.
    static let llvmEquivalents: [String: String] = [
        "ld": "ld64.lld",
        "lipo": "llvm-lipo",
        "nm": "llvm-nm",
        "otool": "llvm-otool",
        "strip": "llvm-strip",
        "size": "llvm-size",
        "objdump": "llvm-objdump",
        "dwarfdump": "llvm-dwarfdump",
        "libtool": "llvm-libtool-darwin",
        "ar": "llvm-ar",
        "ranlib": "llvm-ranlib",
    ]

    /// The SDK directory for a name such as `iphoneos`, `iphoneos26.2` or a path.
    func sdkPath(_ name: String) -> URL? {
        if name.hasPrefix("/") { return URL(fileURLWithPath: name) }
        let lowered = name.lowercased()
        guard let key = Self.platforms.keys.sorted(by: { $0.count > $1.count }).first(where: { lowered.hasPrefix($0) }),
              let platform = Self.platforms[key],
              let developer = Self.developerDirectory(environment: environment)
        else { return nil }
        let version = String(lowered.dropFirst(key.count))
        let sdks = developer.appendingPathComponent("Platforms/\(platform).platform/Developer/SDKs")
        let candidates = version.isEmpty
            ? ["\(platform).sdk"] + ((try? FileManager.default.contentsOfDirectory(atPath: sdks.path)) ?? [])
                .filter { $0.hasPrefix(platform) && $0.hasSuffix(".sdk") }
                .sorted(by: >)
            : ["\(platform)\(version).sdk"]
        return candidates
            .map { sdks.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func sdkVersion(_ sdk: URL) -> String? {
        let settings = sdk.appendingPathComponent("SDKSettings.json")
        if let data = try? Data(contentsOf: settings),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let version = json["Version"] as? String {
            return version
        }
        let plist = sdk.appendingPathComponent("SDKSettings.plist")
        if let data = try? Data(contentsOf: plist),
           let dictionary = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            return dictionary["Version"] as? String
        }
        return nil
    }

    private func sdkBuildVersion(_ sdk: URL) -> String? {
        let url = sdk.appendingPathComponent("System/Library/CoreServices/SystemVersion.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return plist["ProductBuildVersion"] as? String
    }

    /// The full path of a tool, as `xcrun --find` prints it.
    public func find(_ tool: String) -> String? {
        let pathDirectories = (environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0)) }
        // Don't find this stand-in itself.
        let ownDirectory = environment["XTOOL_SCRIPT_TOOLS_DIR"]
        let directories = (toolDirectories + pathDirectories).filter { $0.path != ownDirectory }
        for name in [tool] + (Self.llvmEquivalents[tool].map { [$0] } ?? []) {
            for directory in directories {
                let candidate = directory.appendingPathComponent(name)
                if FileManager.default.isExecutableFile(atPath: candidate.path) {
                    return candidate.path
                }
            }
        }
        return nil
    }

    // swiftlint:disable:next cyclomatic_complexity
    public func action(arguments: [String]) -> Action {
        var sdkName: String?
        var show: String?
        var findOnly = false
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "-sdk", "--sdk", "-toolchain", "--toolchain":
                guard index + 1 < arguments.count else {
                    return .fail("xcrun: error: \(argument) needs a value\n", status: 64)
                }
                if argument.hasSuffix("sdk") { sdkName = arguments[index + 1] }
                index += 2
                continue
            case "-f", "--find", "-find":
                findOnly = true
            case "-r", "--run", "-run", "-v", "--verbose", "-l", "--log", "-n", "--no-cache", "-k", "--kill-cache":
                break
            case "--show-sdk-path", "--show-sdk-version", "--show-sdk-build-version",
                 "--show-sdk-platform-path", "--show-sdk-platform-version", "--show-toolchain-path":
                show = argument
            case "-h", "--help":
                return .output(Self.usage)
            case "--version", "-version":
                return .output("xcrun version 72 (xtool stand-in).\n")
            default:
                if argument.hasPrefix("-") {
                    return .fail("xcrun: error: unrecognized option: \(argument)\n", status: 64)
                }
                return toolAction(
                    tool: argument,
                    arguments: Array(arguments[(index + 1)...]),
                    sdkName: sdkName,
                    findOnly: findOnly
                )
            }
            index += 1
        }

        guard let show else { return .output(Self.usage) }
        if show == "--show-toolchain-path" {
            guard let developer = Self.developerDirectory(environment: environment) else {
                return .fail("xcrun: error: unable to find the toolchain\n", status: 1)
            }
            return .output(developer.appendingPathComponent("Toolchains/XcodeDefault.xctoolchain").path + "\n")
        }
        let name = sdkName ?? environment["SDKROOT"].flatMap { $0.isEmpty ? nil : $0 } ?? "macosx"
        guard let sdk = sdkPath(name) else {
            return .fail("xcrun: error: SDK \"\(name)\" cannot be located\n", status: 1)
        }
        let value: String? = switch show {
        case "--show-sdk-path": sdk.path
        case "--show-sdk-platform-path": sdk.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().path
        case "--show-sdk-build-version": sdkBuildVersion(sdk)
        default: sdkVersion(sdk)
        }
        guard let value else {
            return .fail("xcrun: error: unable to lookup item in SDK \"\(sdk.path)\"\n", status: 1)
        }
        return .output(value + "\n")
    }

    private func toolAction(tool: String, arguments: [String], sdkName: String?, findOnly: Bool) -> Action {
        guard let path = find(tool) else {
            return .fail("""
            xcrun: error: unable to find utility "\(tool)", not a developer tool or in PATH \
            (xtool's xcrun stand-in only finds tools installed on this device)

            """, status: 72)
        }
        if findOnly { return .output(path + "\n") }
        var environment: [String: String] = [:]
        if let sdkName {
            guard let sdk = sdkPath(sdkName) else {
                return .fail("xcrun: error: SDK \"\(sdkName)\" cannot be located\n", status: 1)
            }
            environment["SDKROOT"] = sdk.path
        }
        return .run(tool: path, arguments: arguments, environment: environment)
    }

    static let usage = """
    Usage: xcrun [options] <tool name> ... arguments ...

    Find and execute the named command line tool from the active developer directory.
    (xtool stand-in: SDKs come from xtool's Darwin SDK, tools from the SDK toolset and PATH.)

    Options:
      -h, --help                  show this help message and exit
      -f, --find                  only find and print the tool path
      -r, --run                   find and execute the tool (the default behavior)
      --sdk <sdk name>            find the tool for the given SDK name
      --show-sdk-path             show selected SDK install path
      --show-sdk-version          show selected SDK version
      --show-sdk-build-version    show selected SDK build version
      --show-sdk-platform-path    show selected SDK platform path
      --show-sdk-platform-version show selected SDK platform version

    """
}
