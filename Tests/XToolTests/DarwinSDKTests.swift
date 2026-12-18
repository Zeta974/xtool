import Foundation
import Testing
@testable import PackLib

@Test func swiftPMDirectoryUsesXDGConfigHome() throws {
    let directory = try DarwinSDK.swiftPMDirectory(
        environment: ["XDG_CONFIG_HOME": "/xdg/config"],
        homeDirectory: URL(fileURLWithPath: "/home/test")
    )

    #expect(directory.path == "/xdg/config/swiftpm")
}

@Test func swiftPMDirectoryFallsBackToHomeDirectory() throws {
    let directory = try DarwinSDK.swiftPMDirectory(
        environment: [:],
        homeDirectory: URL(fileURLWithPath: "/home/test")
    )

    #expect(directory.path == "/home/test/.swiftpm")
}

@Test func swiftPMDirectoryRejectsRelativeXDGConfigHome() {
    #expect(throws: StringError.self) {
        try DarwinSDK.swiftPMDirectory(
            environment: ["XDG_CONFIG_HOME": "relative/config"],
            homeDirectory: URL(fileURLWithPath: "/home/test")
        )
    }
}

@Test func temporaryDarwinSDKBundleUsesSwiftSDKsDirectory() throws {
    let configDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("DarwinSDKTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: configDirectory) }

    let environment = ["XDG_CONFIG_HOME": configDirectory.path]
    let sdksDirectory = configDirectory.appending(path: "swiftpm/swift-sdks")
    let temporaryURL = sdksDirectory.appendingPathComponent("darwin.artifactbundle.tmp", isDirectory: true)
    let installedBundle = sdksDirectory.appending(path: "darwin.artifactbundle")
    try FileManager.default.createDirectory(at: installedBundle, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: temporaryURL, withIntermediateDirectories: false)

    do {
        let temporaryBundle = try DarwinSDK.prepareTemporaryBundle(environment: environment)
        #expect(temporaryBundle.url == temporaryURL)
        #expect(!FileManager.default.fileExists(atPath: temporaryURL.path))

        try FileManager.default.createDirectory(at: temporaryBundle.url, withIntermediateDirectories: false)
        #expect(DarwinSDK(bundle: temporaryBundle.url)?.version == "develop")
    }

    #expect(!FileManager.default.fileExists(atPath: temporaryURL.path))
    #expect(FileManager.default.fileExists(atPath: installedBundle.path))
}

@Test func infoPlistKeysNameTheSDK() throws {
    let bundle = FileManager.default.temporaryDirectory
        .appendingPathComponent("xtool-sdk-\(UUID().uuidString)/darwin.artifactbundle")
    defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
    let sdk = bundle.appendingPathComponent("Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS27.2.sdk")
    let core = sdk.appendingPathComponent("System/Library/CoreServices")
    try FileManager.default.createDirectory(at: core, withIntermediateDirectories: true)
    try Data(#"{"Version": "27.2"}"#.utf8).write(to: sdk.appendingPathComponent("SDKSettings.json"))
    try PropertyListSerialization.data(fromPropertyList: ["ProductBuildVersion": "24C5089c"], format: .xml, options: 0)
        .write(to: core.appendingPathComponent("SystemVersion.plist"))

    let keys = try #require(DarwinSDK(bundle: bundle)).infoPlistKeys(platform: "iPhoneOS")
    #expect(keys == [
        "DTPlatformName": "iphoneos",
        "DTPlatformVersion": "27.2",
        "DTSDKName": "iphoneos27.2",
        "DTSDKBuild": "24C5089c",
        "DTPlatformBuild": "24C5089c",
    ])

    // The Xcode version, kept by `xtool sdk install` next to the SDK.
    try PropertyListSerialization.data(
        fromPropertyList: ["DTXcode": "2720", "DTXcodeBuild": "17G5040b"], format: .xml, options: 0
    ).write(to: bundle.appendingPathComponent(DarwinSDK.xcodeInfoFileName))
    let withXcode = try #require(DarwinSDK(bundle: bundle)).infoPlistKeys(platform: "iPhoneOS")
    #expect(withXcode["DTXcode"] == "2720")
    #expect(withXcode["DTXcodeBuild"] == "17G5040b")
}
