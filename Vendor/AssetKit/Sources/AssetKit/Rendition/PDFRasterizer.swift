import Foundation

/// Produces PNG bytes from the first page of a PDF at a requested pixel size.
/// Like `SVGRasterizer`, AssetKit doesn't ship a PDF renderer; the default
/// shells out to poppler's `pdftocairo`.
public protocol PDFRasterizer: Sendable {
    /// Rasterises the first page of `pdfData` to a PNG image of exactly
    /// `pixelWidth × pixelHeight` pixels, with a transparent background.
    func rasterize(pdfData: Data, pixelWidth: UInt32, pixelHeight: UInt32) throws -> Data
}

/// The rasterizer `XCAssetCompiler` uses when none is given: `pdftocairo` where
/// processes can be started, otherwise one that reports PDF as unsupported.
public func defaultPDFRasterizer() -> any PDFRasterizer {
    #if os(macOS) || os(Linux) || os(Android)
    PdftocairoRasterizer()
    #else
    UnsupportedPDFRasterizer()
    #endif
}

/// Used where no external rasterizer can run (iOS apps can't start processes).
public struct UnsupportedPDFRasterizer: PDFRasterizer {
    public init() {}

    public func rasterize(pdfData: Data, pixelWidth: UInt32, pixelHeight: UInt32) throws -> Data {
        throw Unsupported()
    }

    private struct Unsupported: Error, CustomStringConvertible {
        var description: String {
            "Rasterizing PDF images needs pdftocairo, which can't run on this platform"
        }
    }
}

#if os(macOS) || os(Linux) || os(Android)
/// Default `PDFRasterizer`: poppler's `pdftocairo` (`apt install poppler-utils`,
/// `pkg install poppler` on Termux, `brew install poppler`). For the
/// AssetKindsProbe PDFs its pixels match actool's (Xcode 26.6) exactly.
public struct PdftocairoRasterizer: PDFRasterizer {
    /// Absolute path to `pdftocairo`, or `/usr/bin/env` to look it up in PATH.
    public var executablePath: String

    public init(executablePath: String = "/usr/bin/env") {
        self.executablePath = executablePath
    }

    public func rasterize(pdfData: Data, pixelWidth: UInt32, pixelHeight: UInt32) throws -> Data {
        try FilterProcess.run(
            executablePath: executablePath,
            tool: "pdftocairo",
            arguments: [
                "-png", "-singlefile", "-transp", "-f", "1", "-l", "1",
                "-scale-to-x", "\(pixelWidth)", "-scale-to-y", "\(pixelHeight)",
                "-", "-",
            ],
            input: pdfData,
            installHint: "install poppler-utils (Linux), `pkg install poppler` (Termux) or `brew install poppler` (macOS), "
                + "or supply an alternative PDFRasterizer"
        )
    }
}
#endif
