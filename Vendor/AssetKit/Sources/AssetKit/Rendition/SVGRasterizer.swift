import Foundation

/// Produces PNG bytes from an SVG source at a requested pixel size.
///
/// xcasset-compiler does not ship its own SVG renderer. SVG is a large spec
/// (gradients, masks, filters, CSS, embedded raster images, text) and any
/// vendored renderer would either re-implement a substantial chunk of it or
/// drop support for constructs real asset catalogs use. Pushing the choice
/// to the caller via this protocol keeps the library dependency-light and
/// lets sophisticated consumers (xtool, app-specific tooling) supply
/// whichever rasteriser fits their platform footprint.
///
/// The default implementation is `RsvgConvertRasterizer`, which shells out
/// to `rsvg-convert` from the `librsvg2-tools` package. It works on every
/// host that ships librsvg (essentially every Linux distro and macOS via
/// Homebrew). Replace it by passing a different `SVGRasterizer` to
/// `XCAssetCompiler.init`.
public protocol SVGRasterizer: Sendable {
    /// Rasterises `svgData` to a PNG image of exactly `pixelWidth × pixelHeight`
    /// pixels. Throws if rasterisation fails for any reason; the caller wraps
    /// the underlying error into `XCAssetCompilerError.svgRasterizationFailed`
    /// before surfacing it to the user.
    func rasterize(svgData: Data, pixelWidth: UInt32, pixelHeight: UInt32) throws -> Data
}

/// The rasterizer `XCAssetCompiler` uses when none is given: `rsvg-convert` where
/// processes can be started, otherwise one that reports SVG as unsupported.
public func defaultSVGRasterizer() -> any SVGRasterizer {
    #if os(macOS) || os(Linux) || os(Android)
    RsvgConvertRasterizer()
    #else
    UnsupportedSVGRasterizer()
    #endif
}

/// Used where no external rasterizer can run (iOS apps can't start processes).
public struct UnsupportedSVGRasterizer: SVGRasterizer {
    public init() {}

    public func rasterize(svgData: Data, pixelWidth: UInt32, pixelHeight: UInt32) throws -> Data {
        throw Unsupported()
    }

    private struct Unsupported: Error, CustomStringConvertible {
        var description: String {
            "Rasterizing SVG images needs rsvg-convert, which can't run on this platform"
        }
    }
}

#if os(macOS) || os(Linux) || os(Android)
/// Default `SVGRasterizer` implementation: shells out to `rsvg-convert`.
///
/// `rsvg-convert` ships with librsvg, which is available on essentially
/// every mainstream platform (`apt install librsvg2-tools`, `dnf install
/// librsvg2-tools`, `brew install librsvg`). librsvg has full SVG support
/// including gradients, masks, filters, and CSS, so the rasterised output
/// is faithful to what designers produce in tools like Sketch or Figma.
///
/// Output bytes are deterministic per librsvg version on a given host. The
/// resulting compiled `Assets.car` is NOT byte-equal across hosts running
/// different librsvg versions for SVG-bearing catalogs; the vector
/// rendition (DWAR-wrapped XML) remains byte-equal regardless.
public struct RsvgConvertRasterizer: SVGRasterizer {
    /// Absolute path to the `rsvg-convert` binary. Defaults to letting
    /// `/usr/bin/env` resolve it from `PATH`; override if your install
    /// puts the binary somewhere `PATH` does not cover.
    public var executablePath: String

    public init(executablePath: String = "/usr/bin/env") {
        self.executablePath = executablePath
    }

    public func rasterize(svgData: Data, pixelWidth: UInt32, pixelHeight: UInt32) throws -> Data {
        // We always pass both --width and --height matching the SVG's
        // intrinsic aspect ratio (pixel dims = intrinsic × scale factor),
        // so rsvg-convert produces exactly the requested pixel grid. No
        // aspect-ratio flag is needed; passing one would also be version-
        // sensitive across librsvg releases.
        try FilterProcess.run(
            executablePath: executablePath,
            tool: "rsvg-convert",
            arguments: ["--format=png", "--width=\(pixelWidth)", "--height=\(pixelHeight)"],
            input: svgData,
            installHint: "install librsvg2-tools (Linux), `pkg install librsvg` (Termux) or `brew install librsvg` (macOS), "
                + "or supply an alternative SVGRasterizer"
        )
    }
}
#endif
