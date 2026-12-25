import Foundation

/// The parts of Xcode that go into an SDK, and what xtool changes in them.
public struct SDKContents: Sendable {
    public var platforms: [String]
    private let wanted: SDKEntry

    /// - Parameter platforms: such as `iPhoneOS`
    public init(platforms: [String] = ["iPhoneOS", "MacOSX", "iPhoneSimulator"]) {
        self.platforms = platforms
        wanted = .E("Contents/Developer", [
            .E("Toolchains/XcodeDefault.xctoolchain/usr/lib", [
                .E("swift"),
                .E("swift_static"),
                .E("clang"),
            ]),
            .E("Platforms", platforms.map {
                .E("\($0).platform", [
                    .E("Info.plist"),
                    .E("Developer", [
                        .E("SDKs"),
                        .E("Library", [
                            .E("Frameworks"),
                            .E("PrivateFrameworks"),
                        ]),
                        .E("usr/lib"),
                    ]),
                ])
            }),
        ])
    }

    /// Whether a file or folder of Xcode.app is needed, by its path inside the app (such as
    /// `Contents/Developer`). Paths may also start with the app, such as `./Xcode.app/Contents`.
    public func includes(_ path: Substring) -> Bool {
        var components = path.split(separator: "/")[...]
        if components.first == "." {
            components.removeFirst()
        }
        if components.first?.hasSuffix(".app") == true {
            components.removeFirst()
        }
        guard wanted.matches(components) else { return false }

        // TODO: see if we can exclude most dylibs. Seems we need the XCTest ones though.

        // These only work with the compiler that made them, Xcode's.
        let library = Self.swiftLibrary
        return !(components.count >= library.count + 2 && components.starts(with: library)
            && components[components.startIndex + library.count + 1] == "prebuilt-modules")
    }

    private static let swiftLibrary =
        "Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift".split(separator: "/")

    /// The parts of Xcode's Info.plist that go into the products it builds.
    public static func xcodeInfo(infoPlist: URL) throws -> Data? {
        guard let data = try? Data(contentsOf: infoPlist),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        let keys = plist.filter { $0.key == "DTXcode" || $0.key == "DTXcodeBuild" }
        guard !keys.isEmpty else { return nil }
        return try PropertyListSerialization.data(fromPropertyList: keys, format: .xml, options: 0)
    }

    /// Changes the unpacked platforms so that they work without Xcode.
    ///
    /// - Parameter developer: The unpacked `Contents/Developer`
    public func prepare(developer: URL) throws {
        for platform in platforms {
            let platformDirectory = developer.appendingPathComponent("Platforms/\(platform).platform")
            try patchPlatformManifest(platformDirectory.appendingPathComponent("Info.plist"))

            /*
             XCTest and Testing.framework are located in *.platform/Developer/{Library/Frameworks,usr/lib} rather than inside
             the SDK. These search paths are explicitly included when building tests, which presumably ensures that normal
             applications don't accidentally link against them in production.

             SwiftPM makes no such affordances outside of macOS, so we add the usr/lib path as include/library search paths
             in the SDK config, and symlink the frameworks into the SDKs (since there's no frameworkSearchPaths option).
             While this drops a safeguard it's better than not having the testing libs at all.
             */
            let frameworks = platformDirectory
                .appendingPathComponent("Developer/SDKs/\(platform).sdk/System/Library/Frameworks").path
            let library = "../../../../../Library"
            for (name, folder) in [
                ("Testing", "Frameworks"),
                ("XCTest", "Frameworks"),
                ("XCUIAutomation", "Frameworks"),
                ("XCTestCore", "PrivateFrameworks"),
            ] {
                try FileManager.default.createSymbolicLink(
                    atPath: "\(frameworks)/\(name).framework",
                    withDestinationPath: "\(library)/\(folder)/\(name).framework"
                )
            }
        }
    }

    private func patchPlatformManifest(_ url: URL) throws {
        let data = try Data(contentsOf: url)
        guard var plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw XcodeArchive.InvalidError(description: "Could not read '\(url.path)'")
        }

        var defaultProperties = (plist["DefaultProperties"] as? [String: Any]) ?? [:]
        defaultProperties["SWIFT_RESOURCE_DIR"] = "$(PLATFORM_DIR)/../../Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
        defaultProperties["CLANG_RESOURCE_DIR"] = "$(SWIFT_RESOURCE_DIR)/clang"
        defaultProperties["ALTERNATE_LINKER"] = "lld"
        // stub out codesign as /bin/true (SwiftBuild often emits CodeSign tasks, e.g. when
        // building for sim). we sign post-build.
        defaultProperties["CODESIGN"] = "true"
        plist["DefaultProperties"] = defaultProperties

        let newData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        // a non-atomic write would modify the shared inode that's hard-linked from Xcode.app
        try newData.write(to: url, options: .atomic)
    }
}

/// Files and folders, by name.
struct SDKEntry: Sendable {
    var names: Set<Substring>
    var values: [SDKEntry] = []

    // empty = wildcard
    init(_ names: Set<Substring>, _ values: [SDKEntry] = []) {
        self.names = names
        self.values = values
    }

    init(_ name: Substring, _ values: [SDKEntry] = []) {
        self.init([name], values)
    }

    func matches(_ path: ArraySlice<Substring>) -> Bool {
        guard let first = path.first else { return true }
        guard names.isEmpty || names.contains(first) else { return false }
        if values.isEmpty { return true } // leaf, everything after is good
        let afterName = path.dropFirst()
        for value in values {
            if value.matches(afterName) {
                return true
            }
        }
        return false
    }

    static func E(_ name: Substring?, _ values: [SDKEntry] = []) -> SDKEntry {
        guard let name else { return SDKEntry([], values) }
        let parts = name.split(separator: "/").reversed()
        return parts.dropFirst().reduce(SDKEntry(parts.first!, values)) { SDKEntry($1, [$0]) }
    }
}
