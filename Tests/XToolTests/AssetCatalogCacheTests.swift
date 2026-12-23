import ConcurrencyExtras
import Foundation
import Testing
@testable import PackLib

struct AssetCatalogCacheTests {
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("xtool-asset-cache-\(UUID().uuidString)")
    private var catalog: URL { root.appendingPathComponent("Assets.xcassets") }

    private func write(_ json: String, to path: String) throws {
        let url = catalog.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
    }

    private func writeCatalog(red: String) throws {
        try write(#"{"info": {"author": "xcode", "version": 1}}"#, to: "Contents.json")
        try write("""
        {"colors": [{"idiom": "universal", "color": {"color-space": "srgb", "components":
        {"red": "\(red)", "green": "0.5", "blue": "0.5", "alpha": "1.0"}}}], "info": {"author": "xcode", "version": 1}}
        """, to: "AccentColor.colorset/Contents.json")
        try write("{}", to: "Game.spriteatlas/Contents.json")
    }

    private func compile(
        into name: String,
        compiler: String = "xtool 1"
    ) async throws -> (car: Data, additions: [String: any Sendable], warnings: [String]) {
        let warnings = LockIsolated<[String]>([])
        let output = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let additions = try await AssetCatalogCache(directory: root.appendingPathComponent("cache"), compiler: compiler)
            .compile(
                [catalog],
                for: "App",
                with: AssetCatalogBuilder(deploymentTarget: "17.0", includeAppIcon: true) { warning in
                    warnings.withValue { $0.append(warning) }
                },
                into: output
            )
        return (try Data(contentsOf: output.appendingPathComponent("Assets.car")), additions, warnings.value)
    }

    /// Replaces the cached file, to tell whether it's used.
    private func markCache() throws -> Data {
        let marker = Data("cached".utf8)
        try marker.write(to: root.appendingPathComponent("cache/App/Files/Assets.car"))
        return marker
    }

    @Test func reusesUnchangedCatalogs() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try writeCatalog(red: "0.1")
        let first = try await compile(into: "first")
        #expect(first.additions["NSAccentColorName"] as? String == "AccentColor")
        #expect(first.warnings.count == 1)

        let marker = try markCache()
        let second = try await compile(into: "second")
        #expect(second.car == marker)
        #expect(second.additions["NSAccentColorName"] as? String == "AccentColor")
        #expect(second.warnings == first.warnings)

        // another version of xtool
        #expect(try await compile(into: "third", compiler: "xtool 2").car == first.car)

        // another color
        _ = try markCache()
        try writeCatalog(red: "0.9")
        let changed = try await compile(into: "fourth", compiler: "xtool 2").car
        #expect(changed != marker && changed != first.car)
    }

    @Test func doesNotKeepACancelledCompilation() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try writeCatalog(red: "0.1")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await compile(into: "cancelled").car
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("cache/App").path))
    }

    @Test func preparedCatalogsAreUsed() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try writeCatalog(red: "0.1")
        let compiler = ResourceCompiler(
            product: Plan.Product(
                type: .application, product: "Demo", deploymentTarget: "17.0", bundleID: "com.example.Hello",
                infoPlist: ["UIDeviceFamily": [1]], resources: [.root(source: catalog.path)],
                iconPath: nil, entitlementsPath: nil
            ),
            assetCache: AssetCatalogCache(directory: root.appendingPathComponent("cache")),
            warn: { _ in }
        )
        await compiler.prepareAssetCatalogs()
        let marker = Data("cached".utf8)
        try marker.write(to: root.appendingPathComponent("cache/Demo-App/Files/Assets.car"))

        let app = root.appendingPathComponent("Demo.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: catalog, to: app.appendingPathComponent("Assets.xcassets"))
        _ = try await compiler.compile(productDir: app)
        #expect(try Data(contentsOf: app.appendingPathComponent("Assets.car")) == marker)
    }
}
