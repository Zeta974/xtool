import Foundation
import PNG
import Testing
@testable import AssetKit

@Suite("Single-size AppIcon")
struct SingleSizeAppIconTests {
    @Test("A single 1024 universal icon compiles like Xcode 26: master, multi-sized image, two loose PNGs")
    func singleSizeLikeXcode26() async throws {
        let catalog = try makeCatalog(entries: [
            #"{ "filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024" }"#,
        ], master: solidPNG(size: 1024, rgba: (3, 246, 254, 255)))
        defer { try? FileManager.default.removeItem(at: catalog) }

        let result = try await XCAssetCompiler(deploymentTarget: "17.0").compile(catalog: catalog)
        #expect(result.carData.prefix(8) == Data("BOMStore".utf8))

        // In the car: the master alone, as an iPhone icon at scale 1 with icon index 1.
        let appIcon = try loadAppIcon(at: catalog)
        let plist = try AppIconPlistEmitter.emit(appIcon)
        let renditions = try ImageRenderer.appIconRenditions(for: appIcon, files: plist.iconFiles)
        #expect(renditions.count == 1)
        let key = RenditionKey(rendition: renditions[0])
        #expect(key.part == 220 && key.idiom == 1 && key.scale == 1 && key.dimension2 == 1)
        #expect(plist.multiSizes == [.init(width: 1024, height: 1024, index: 1)])

        // Info.plist: Xcode 26.3's keys, no top-level CFBundleIconFiles / CFBundleIconName.
        let bundle = try #require(result.appIconBundle)
        #expect(bundle.primaryIconName == "AppIcon")
        #expect(bundle.infoPlistAdditions["CFBundleIconFiles"] == nil)
        #expect(bundle.infoPlistAdditions["CFBundleIconName"] == nil)
        let icons = bundle.infoPlistAdditions["CFBundleIcons"] as? [String: any Sendable]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: any Sendable]
        #expect(primary?["CFBundleIconFiles"] as? [String] == ["AppIcon60x60"])
        #expect(primary?["CFBundleIconName"] as? String == "AppIcon")
        let ipad = bundle.infoPlistAdditions["CFBundleIcons~ipad"] as? [String: any Sendable]
        let ipadPrimary = ipad?["CFBundlePrimaryIcon"] as? [String: any Sendable]
        #expect(ipadPrimary?["CFBundleIconFiles"] as? [String] == ["AppIcon60x60", "AppIcon76x76"])
        #expect(ipadPrimary?["CFBundleIconName"] == nil)

        // Loose files: exactly Xcode's two, at the sizes their names promise.
        #expect(bundle.looseFiles.map(\.name) == ["AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png"])
        for (file, pixels) in zip(bundle.looseFiles, [120, 152]) {
            let decoded = try PNGResizer.decode(file.data)
            #expect(decoded.width == pixels && decoded.height == pixels, "\(file.name) is \(decoded.width)")
        }
    }

    @Test("Multi-sized image CSI matches actool (Xcode 26.3, Convoy reference)")
    func multiSizedBytes() {
        let data = CSIWriter.multiSized(
            name: "AppIcon",
            body: MultiSizedBody(sizes: [.init(width: 1024, height: 1024, index: 1)])
        )
        var expected = Data("ISTC".utf8) + Data([1, 0, 0, 0]) + Data(count: 28)
        expected += Data([0xF2, 0x03, 0, 0])
        var name = Data("AppIcon".utf8)
        name.append(Data(count: 128 - name.count))
        expected += name
        expected += Data([28, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 24, 0, 0, 0])
        expected += Data([0xEC, 0x03, 0, 0, 8, 0, 0, 0]) + Data(count: 8)
        expected += Data([0xEE, 0x03, 0, 0, 4, 0, 0, 0, 1, 0, 0, 0])
        expected += Data("SISM".utf8) + Data([1, 0, 0, 0, 1, 0, 0, 0, 0, 4, 0, 0, 0, 4, 0, 0, 1, 0, 0, 0])
        #expect(data == expected)
    }

    @Test("Dark and tinted variants are skipped, not compiled as the default icon")
    func appearanceVariantsAreSkipped() throws {
        // the variants point at files that do not exist: they must not even be read
        let catalog = try makeCatalog(entries: [
            #"{ "filename": "icon.png", "idiom": "iphone", "scale": "2x", "size": "60x60" }"#,
            #"""
            { "appearances": [{ "appearance": "luminosity", "value": "dark" }],
              "filename": "dark.png", "idiom": "iphone", "scale": "2x", "size": "60x60" }
            """#,
            #"""
            { "appearances": [{ "appearance": "luminosity", "value": "tinted" }],
              "filename": "tinted.png", "idiom": "iphone", "scale": "2x", "size": "60x60" }
            """#,
        ], master: solidPNG(size: 120, rgba: (1, 2, 3, 255)))
        defer { try? FileManager.default.removeItem(at: catalog) }

        let appIcon = try loadAppIcon(at: catalog)
        #expect(try AppIconPlistEmitter.emit(appIcon).iconFiles.count == 1)
    }

    @Test("A master that is not 1024x1024 is rejected")
    func wrongSizeThrows() throws {
        let catalog = try makeCatalog(entries: [
            #"{ "filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024" }"#,
        ], master: solidPNG(size: 64, rgba: (1, 2, 3, 255)))
        defer { try? FileManager.default.removeItem(at: catalog) }

        let appIcon = try loadAppIcon(at: catalog)
        #expect(throws: XCAssetCompilerError.self) { _ = try AppIconPlistEmitter.emit(appIcon) }
    }

    @Test("A non-iOS platform is rejected")
    func otherPlatformThrows() throws {
        let catalog = try makeCatalog(entries: [
            #"{ "filename": "icon.png", "idiom": "universal", "platform": "watchos", "size": "1024x1024" }"#,
        ], master: solidPNG(size: 16, rgba: (1, 2, 3, 255)))
        defer { try? FileManager.default.removeItem(at: catalog) }

        let appIcon = try loadAppIcon(at: catalog)
        #expect(throws: XCAssetCompilerError.unsupportedAppIconPlatform(asset: "AppIcon", platform: "watchos")) {
            _ = try AppIconPlistEmitter.emit(appIcon)
        }
    }

    @Test("Downscaling averages instead of sampling, and keeps transparency")
    func resizeAverages() throws {
        // left half white, right half black, both opaque; 2x2 blocks average to grey at the seam only
        var rgba = [PNG.RGBA<UInt8>]()
        for _ in 0..<4 { rgba += [PNG.RGBA(255, 255, 255, 255), PNG.RGBA(0, 0, 0, 255), PNG.RGBA(255, 255, 255, 0), PNG.RGBA(0, 0, 0, 0)] }
        let png = try encode(rgba, size: 4)
        let decoded = try PNGResizer.decode(png)
        let small = try PNGResizer.decode(PNGResizer.resize(decoded, width: 2, height: 2))
        // top-left output pixel covers white + black opaque: premultiplied average is 127.5
        #expect(abs(small.pixels[0] - 127.5) < 1)
        #expect(small.pixels[3] == 255)
        // top-right covers fully transparent pixels
        #expect(small.pixels[7] == 0)
    }
}

private func loadAppIcon(at catalog: URL) throws -> LoadedAppIcon {
    let directory = catalog.appendingPathComponent("AppIcon.appiconset")
    let contents = try JSONDecoder().decode(
        AppIconContents.self,
        from: Data(contentsOf: directory.appendingPathComponent("Contents.json"))
    )
    return LoadedAppIcon(name: "AppIcon", directory: directory, contents: contents)
}

private func makeCatalog(entries: [String], master: Data) throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SingleSize-\(UUID().uuidString).xcassets")
    let set = root.appendingPathComponent("AppIcon.appiconset")
    try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    try master.write(to: set.appendingPathComponent("icon.png"))
    let json = #"{ "images": [\#(entries.joined(separator: ","))], "info": { "author": "xcode", "version": 1 } }"#
    try Data(json.utf8).write(to: set.appendingPathComponent("Contents.json"))
    return root
}

private func solidPNG(size: Int, rgba: (UInt8, UInt8, UInt8, UInt8)) -> Data {
    let pixel = PNG.RGBA<UInt8>(rgba.0, rgba.1, rgba.2, rgba.3)
    // swiftlint-free force try: a failure here is a broken test helper
    return try! encode([PNG.RGBA<UInt8>](repeating: pixel, count: size * size), size: size)
}

private func encode(_ rgba: [PNG.RGBA<UInt8>], size: Int) throws -> Data {
    let image = PNG.Image(
        packing: rgba,
        size: (x: size, y: rgba.count / size),
        layout: PNG.Layout(format: .rgba8(palette: [], fill: nil))
    )
    var stream = MemoryBytestreamDestination()
    try image.compress(stream: &stream)
    return Data(stream.bytes)
}
