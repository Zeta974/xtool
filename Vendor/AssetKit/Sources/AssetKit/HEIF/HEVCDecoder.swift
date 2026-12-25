import Foundation

/// Decodes the pictures of HEIC photos. Like `PDFRasterizer`, AssetKit doesn't ship one; the
/// default shells out to libde265's `dec265`.
public protocol HEVCDecoder: Sendable {
    /// Decodes an HEVC stream (each part after a start code, 00 00 00 01) of pictures that
    /// don't depend on each other. Returns their planes one after another: all of the first
    /// picture's Y values, its Cb, its Cr, then those of the next picture. Values of more than
    /// 8 bits take two bytes, the low one first.
    func decode(stream: Data) throws -> Data
}

/// The decoder `XCAssetCompiler` uses when none is given: `dec265` where it's installed and
/// processes can be started (not in iOS apps), otherwise none.
public func defaultHEVCDecoder() -> (any HEVCDecoder)? {
    #if os(macOS) || os(Linux) || os(Android)
    Dec265Decoder()
    #else
    nil
    #endif
}

#if os(macOS) || os(Linux) || os(Android)
/// Default `HEVCDecoder`: libde265's `dec265`. HEVC says exactly what a decoder has to give, so
/// its values are Apple's.
public struct Dec265Decoder: HEVCDecoder {
    /// Absolute path to `dec265`.
    public var executablePath: String

    /// Nil when `dec265` isn't in PATH. Debian and Ubuntu put their library's name before it.
    public init?() {
        guard let path = FilterProcess.find("dec265") ?? FilterProcess.find("libde265-dec265") else { return nil }
        executablePath = path
    }

    public func decode(stream: Data) throws -> Data {
        try FilterProcess.run(
            executablePath: executablePath,
            tool: "dec265",
            arguments: ["-q", "-o", "/dev/stdout", "-"],
            input: stream,
            installHint: "install libde265 or supply an alternative HEVCDecoder"
        )
    }
}
#endif
