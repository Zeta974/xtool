import Foundation
import Testing
@testable import AssetKit

/// `Fixtures/AppIcon` holds the AppIconProbe master and the two PNGs Xcode 26.6 made of it.
@Suite("Loose app icon PNGs like Xcode's")
struct AppleIconPNGTests {
    private static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.resourceURL).appendingPathComponent("Fixtures/AppIcon/\(name)")
        return try Data(contentsOf: url)
    }

    @Test("The same pixels give Xcode's file, byte for byte", arguments: [
        "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png",
    ])
    func bytes(file: String) throws {
        let xcode = try Self.fixture(file)
        #expect(AppleIconPNG.encode(try PNGResizer.decode(xcode)) == xcode)
    }

    @Test("Downscaled samples are Xcode's or one off, and nearly all exact", arguments: [
        ("AppIcon60x60@2x.png", 120), ("AppIcon76x76@2x~ipad.png", 152),
    ])
    func downscaling(file: String, size: Int) throws {
        let xcode = try PNGResizer.decode(Self.fixture(file))
        let master = try PNGResizer.decode(Self.fixture("AppIcon.png"))
        let ours = PNGResizer.resize(master, width: size, height: size)
        #expect(ours.width == xcode.width && ours.height == xcode.height)
        let differences = zip(ours.pixels, xcode.pixels).map { abs(Int($0) - Int($1)) }
        #expect(differences.max() == 1)
        #expect(Double(differences.filter { $0 > 0 }.count) < 0.03 * Double(differences.count))
    }

    @Test("Flat colors and transparency survive downscaling")
    func flat() {
        let pixels = [[UInt8]](repeating: [10, 20, 30, 255], count: 64 * 32).flatMap { $0 }
            + [UInt8](repeating: 0, count: 64 * 32 * 4)
        let small = PNGResizer.resize(.init(width: 64, height: 64, pixels: pixels), width: 16, height: 16)
        #expect(Array(small.pixels.prefix(4)) == [10, 20, 30, 255])
        #expect(Array(small.pixels.suffix(4)) == [0, 0, 0, 0])
    }
}
