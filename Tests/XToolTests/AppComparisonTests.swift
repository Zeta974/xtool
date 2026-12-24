@testable import AppParity
import Foundation
import Testing
import XKit

@Suite struct AppComparisonTests {
    private func withApps(_ body: (_ reference: URL, _ candidate: URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("parity-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let apps = try ["reference", "candidate"].map { name in
            let app = directory.appendingPathComponent("\(name)/App.app")
            try write(["CFBundleIdentifier": "com.example.app", "Flag": true, "DTXcodeBuild": name], to: app, "Info.plist")
            try write(["hello": "Bonjour"], to: app, "fr.lproj/Localizable.strings")
            try Data("same".utf8).write(to: app.appendingPathComponent("data.bin"))
            return app
        }
        try body(apps[0], apps[1])
    }

    private func write(
        _ plist: [String: Any], to app: URL, _ path: String, format: PropertyListSerialization.PropertyListFormat = .xml
    ) throws {
        let url = app.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0).write(to: url)
    }

    @Test func identicalWhateverThePlistEncoding() throws {
        try withApps { reference, candidate in
            try write(["hello": "Bonjour"], to: candidate, "fr.lproj/Localizable.strings", format: .binary)
            try Data().write(to: candidate.appendingPathComponent("embedded.mobileprovision"))
            let report = try AppComparison(reference: reference, candidate: candidate)
            #expect(report.differences.isEmpty)
            #expect(report.matchingFiles == 3)
            #expect(report.totalFiles == 3)
        }
    }

    @Test func findsDifferences() throws {
        try withApps { reference, candidate in
            // an integer isn't a boolean, though both print as 1 in some tools
            try write(["CFBundleIdentifier": "com.example.app", "Flag": 1, "New": "x"], to: candidate, "Info.plist")
            try write(["hello": "Salut"], to: candidate, "fr.lproj/Localizable.strings")
            try Data("else".utf8).write(to: candidate.appendingPathComponent("data.bin"))
            try Data().write(to: reference.appendingPathComponent("gone"))
            try write([:], to: reference, "PlugIns/Widget.appex/Info.plist")

            let report = try AppComparison(reference: reference, candidate: candidate)
            #expect(report.differences.map { "\($0.area.rawValue)|\($0.subject)|\($0.detail)" } == [
                "Info.plist|Flag|1, Xcode has true",
                "Info.plist|New|only in this build: \"x\"",
                "File contents|data.bin|contents differ (4 bytes, Xcode has 4)",
                "Strings|fr.lproj/Localizable.strings › hello|\"Salut\", Xcode has \"Bonjour\"",
                "Files|gone|missing",
                "Bundles|PlugIns/Widget.appex|missing",
            ])
            #expect(report.matchingFiles == 0)
            #expect(report.totalFiles == 4)
        }
    }

    @Test func namesTheValuesOfNestedPlists() throws {
        try withApps { reference, candidate in
            let path = "Kit.bundle/Info.plist"
            try write(["BuildMachineOSBuild": "1", "DTXcode": "2660", "Same": 1], to: reference, path)
            try write(["DTXcode": "2630", "Same": 1], to: candidate, path)
            let report = try AppComparison(reference: reference, candidate: candidate)
            #expect(report.differences.map { "\($0.subject)|\($0.detail)" } == [
                "Kit.bundle/Info.plist › DTXcode|\"2630\", Xcode has \"2660\"",
            ])
        }
    }

    @Test func readsArchives() throws {
        try withApps { reference, candidate in
            let archive = candidate.deletingLastPathComponent().appendingPathComponent("App.zip")
            try ZIPArchive.pack(directory: candidate, to: archive)
            #expect(try AppComparison(reference: reference, candidate: archive).isIdentical)
        }
    }

    @Test func damagedBinariesDontTrap() throws {
        var data = Data([0xCF, 0xFA, 0xED, 0xFE])
        data += Data(repeating: 0xFF, count: 60)
        let binary = try #require(MachO(data))
        #expect(throws: ByteReader.OutOfBounds.self) { try binary.unsigned() }
        #expect(throws: ByteReader.OutOfBounds.self) { try binary.entitlements() }
    }

    @Test func signaturesDontCountAsSize() throws {
        func words(_ values: UInt32...) -> Data {
            values.reduce(into: Data()) { data, value in withUnsafeBytes(of: value.littleEndian) { data += $0 } }
        }
        var data = words(0xFEED_FACF, 0x0100_000C, 0, 6, 2, 88, 0, 0)
        data += words(0x19, 72) + Data("__LINKEDIT".utf8) + Data(count: 6)
        data += words(0, 0, 0x4000, 0, 0, 0, 500, 0, 1, 1, 0, 0) // 500 bytes in the file, no sections
        data += words(0x1D, 16, 320, 300) // the last 300 are the signature
        let binary = try #require(MachO(data))
        #expect(try binary.signatureSize() == 300)
        #expect(try binary.sectionSizes() == ["__LINKEDIT": 200])
    }

    /// XTL_PARITY_APPS="<reference.app>:<candidate.app>" compares two real builds.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["XTL_PARITY_APPS"] != nil))
    func realApps() throws {
        let paths = ProcessInfo.processInfo.environment["XTL_PARITY_APPS"]!.split(separator: ":").map(String.init)
        let report = try AppComparison(reference: URL(fileURLWithPath: paths[0]), candidate: URL(fileURLWithPath: paths[1]))
        var text = report.text + "\n"
        if let car = try? Data(contentsOf: URL(fileURLWithPath: paths[0]).appendingPathComponent("Assets.car")) {
            for (name, variants) in try AssetCatalogNames.read(car).sorted(by: { $0.key < $1.key }) {
                text += "asset \(name) \(variants.count)\n"
            }
        }
        FileHandle.standardError.write(Data(text.utf8))
    }
}
