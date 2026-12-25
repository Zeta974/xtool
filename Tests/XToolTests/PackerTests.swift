import Foundation
import Testing
@testable import PackLib

@Test func cfBundleSupportedPlatformsFollowsBuildTriple() {
    #expect(Packer.cfBundleSupportedPlatforms(for: "arm64-apple-ios") == ["iPhoneOS"])
    #expect(Packer.cfBundleSupportedPlatforms(for: "arm64-apple-ios-simulator") == ["iPhoneSimulator"])

    #expect(Packer.cfBundleSupportedPlatforms(for: "arm64-apple-ios17.0") == ["iPhoneOS"])
    #expect(Packer.cfBundleSupportedPlatforms(for: "arm64-apple-ios17.0-simulator") == ["iPhoneSimulator"])
    #expect(Packer.cfBundleSupportedPlatforms(for: "x86_64-apple-ios-simulator") == ["iPhoneSimulator"])
    #expect(Packer.cfBundleSupportedPlatforms(for: "arm64-apple-macosx") == ["MacOSX"])
    #expect(Packer.cfBundleSupportedPlatforms(for: "x86_64-apple-macosx") == ["MacOSX"])

    #expect(Packer.cfBundleSupportedPlatforms(for: "unknown-triple") == ["iPhoneOS"])
}

/// The generated package stays in place between builds, so each build writes over the last one's.
@Test func writesTheBuilderPackageAgain() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("xtool-packer-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
        at: root.appendingPathComponent("Packages"), withIntermediateDirectories: true
    )
    let lockfile = root.appendingPathComponent("Package.resolved")
    let package = root.appendingPathComponent("xtool/.xtool-tmp")
    let copy = package.appendingPathComponent("Package.resolved")

    let app = Plan.Product(
        type: .application, product: "Hello", deploymentTarget: "17.0",
        bundleID: "com.example.Hello", infoPlist: [:], resources: []
    )
    var packer = Packer(
        buildSettings: try await BuildSettings(configuration: .debug, triple: "arm64-apple-ios", buildSystem: .swiftPM),
        plan: Plan(app: app, extensions: [])
    )

    for contents in ["1", "1", "2"] {
        try Data(contents.utf8).write(to: lockfile)
        try packer.writeBuilderPackage(of: root, in: package)
        #expect(try String(contentsOf: copy, encoding: .utf8) == contents)
    }
    try FileManager.default.removeItem(at: lockfile)
    try packer.writeBuilderPackage(of: root, in: package)
    #expect(!FileManager.default.fileExists(atPath: copy.path))

    // SwiftPM plans the build again when the manifest changes, so it has to with the files.
    let manifest = package.appendingPathComponent("Package.swift")
    let old = try String(contentsOf: manifest, encoding: .utf8)
    var plan = packer.plan
    plan.files = ["hello/Sources/Hello/New.swift"]
    packer = Packer(buildSettings: packer.buildSettings, plan: plan)
    try packer.writeBuilderPackage(of: root, in: package)
    #expect(try String(contentsOf: manifest, encoding: .utf8) != old)
}
