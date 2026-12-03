import Foundation
import Testing
@testable import PackLib
@testable import XcodeProjects

@Test func xcodeVersionsMapToTheirIOSSDK() {
    #expect(SDKVersionOverride.iOSSDKVersion(forXcode: "26.3") == "26.2")
    #expect(SDKVersionOverride.iOSSDKVersion(forXcode: "26.6") == "26.5")
    #expect(SDKVersionOverride.iOSSDKVersion(forXcode: "16.4") == "18.5")
    #expect(SDKVersionOverride.iOSSDKVersion(forXcode: "26.4.1") == "26.4")
    // Not in the table: assumed from the version number.
    #expect(SDKVersionOverride.iOSSDKVersion(forXcode: "27.1") == "27.1")
    #expect(SDKVersionOverride.iOSSDKVersion(forXcode: "14.3") == "16.3")
}

@Test func overriddenSDKInfoPlistKeys() {
    let keys = SDKVersionOverride(xcodeVersion: "26.3").infoPlistKeys(platform: "iPhoneOS")
    #expect(keys == [
        "DTPlatformName": "iphoneos",
        "DTPlatformVersion": "26.2",
        "DTSDKName": "iphoneos26.2",
        "DTXcode": "2630",
    ])
}

@Test func overriddenSDKVersionIsLinked() {
    let flags = Packer.platformVersionFlags(triple: "arm64-apple-ios", deploymentTarget: "17.0", sdkVersion: "26.2")
    #expect(flags == ["-Xlinker", "-platform_version", "-Xlinker", "ios", "-Xlinker", "17.0", "-Xlinker", "26.2"])
}

@Test func upgradeCheckNamesTheXcodeVersion() {
    #expect(XcodeBuildGraph.xcodeVersion(fromUpgradeCheck: "2630") == "26.3")
    #expect(XcodeBuildGraph.xcodeVersion(fromUpgradeCheck: "1600") == "16.0")
    #expect(XcodeBuildGraph.xcodeVersion(fromUpgradeCheck: "2641") == "26.4.1")
    #expect(XcodeBuildGraph.xcodeVersion(fromUpgradeCheck: "26.3") == "26.3")
    #expect(XcodeBuildGraph.xcodeVersion(fromUpgradeCheck: "abc") == nil)
}

@Test func xcodeVersionFile() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("xtool-xv-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    #expect(ProjectXcodeVersion.fromFile(in: directory) == nil)
    try "26.3\n".write(to: directory.appendingPathComponent(".xcode-version"), atomically: true, encoding: .utf8)
    #expect(ProjectXcodeVersion.fromFile(in: directory) == "26.3")
}

@Test func storedSDKVersions() {
    #expect(DarwinSDK.xcodeVersion(fromDTXcode: "2630") == "26.3")
    #expect(DarwinSDK.xcodeVersion(fromDTXcode: "2641") == "26.4.1")
    #expect(DarwinSDK.isOlder("26.2", than: "27.2"))
    #expect(DarwinSDK.isOlder("26.9", than: "26.10"))
    #expect(!DarwinSDK.isOlder("27.2", than: "26.5"))
}
