@testable import XKit
import Foundation
import Testing

@Suite struct AppSummaryTests {
    private func write(_ plist: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: url)
    }

    private func withPayload(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("summary-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = directory.appendingPathComponent("Payload/Hello.app")
        try write([
            "CFBundleIdentifier": "com.example.Hello",
            "CFBundleName": "Hello",
            "CFBundleDisplayName": "Hello World",
            "CFBundleShortVersionString": "2.1",
            "CFBundleVersion": "45",
            "MinimumOSVersion": "17.0",
            "CFBundleIcons": ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["AppIcon60x60"]]],
        ], to: app.appendingPathComponent("Info.plist"))
        try Data(count: 10).write(to: app.appendingPathComponent("AppIcon60x60@2x.png"))
        try Data(count: 30).write(to: app.appendingPathComponent("AppIcon60x60@3x.png"))
        try Data(count: 90).write(to: app.appendingPathComponent("AppIcon600x600.png"))
        for (id, path) in [("Hello.Widget", "PlugIns/Widget.appex"), ("Kit", "Frameworks/Kit.framework")] {
            try write(["CFBundleIdentifier": "com.example.\(id)"], to: app.appendingPathComponent("\(path)/Info.plist"))
        }
        try body(directory.appendingPathComponent("Payload"))
    }

    private func check(_ summary: AppSummary) {
        #expect(summary.name == "Hello World")
        #expect(summary.bundleID == "com.example.Hello")
        #expect(summary.version == "2.1")
        #expect(summary.build == "45")
        #expect(summary.minimumOS == "17.0")
        #expect(summary.icon == Data(count: 30))
        #expect(summary.extensions == ["com.example.Hello.Widget"])
        #expect(summary.size > 130)
    }

    @Test func readsAnArchive() throws {
        try withPayload { payload in
            let archive = payload.deletingLastPathComponent().appendingPathComponent("app.ipa")
            try ZIPArchive.pack(directory: payload, to: archive)
            check(try AppSummary(of: archive))
        }
    }

    @Test func readsAFolder() throws {
        try withPayload { payload in
            check(try AppSummary(of: payload.appendingPathComponent("Hello.app")))
        }
    }

    @Test func refusesOtherArchives() throws {
        try withPayload { payload in
            let archive = payload.deletingLastPathComponent().appendingPathComponent("other.zip")
            try ZIPArchive.pack(directory: payload.appendingPathComponent("Hello.app/PlugIns"), to: archive)
            #expect(throws: AppSummary.Error.self) { try AppSummary(of: archive) }
        }
    }
}
