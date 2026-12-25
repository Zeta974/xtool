import Foundation

/// CARHEADER block: 436-byte fixed-size header.
///
/// Field layout, byte offsets, and constants verified by hex-dumping the
/// reference Assets.car produced by actool (Xcode 26.6, CoreUI 975,
/// StorageVersion 17). The magic word is stored as an LE multi-char constant
/// so it reads "RATC" forward on disk (CTAR -> 0x43544152 -> bytes R,A,T,C).
enum CARHeaderBlock {
    /// 'CTAR' as an LE multi-char constant. Produces file bytes R,A,T,C
    /// (matching the reference) when emitted via `writeLE`.
    static let magic: UInt32 = 0x43544152

    /// The versions in the files of Xcode 26.6 (17F113).
    static let mainVersionString = "@(#)PROGRAM:CoreUI  PROJECT:CoreUI-975"
    static let versionString = "Xcode 26.6 (17F113) via AssetCatalogSimulatorAgent"

    static func data(
        coreuiVersion: UInt32 = 975,
        storageVersion: UInt32 = 17,
        timestamp: UInt32 = 0,
        renditionCount: UInt32,
        mainVersionString: String = Self.mainVersionString,
        versionString: String = Self.versionString,
        uuid: UUID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)),
        colorSpaceID: UInt32 = 1,
        schemaVersion: UInt32 = 2,
        keySemantics: UInt32 = 2
    ) -> Data {
        var w = ByteWriter()
        w.writeLE(magic)
        w.writeLE(coreuiVersion)
        w.writeLE(storageVersion)
        w.writeLE(timestamp)
        w.writeLE(renditionCount)
        w.writePadded(mainVersionString, length: 128)
        w.writePadded(versionString, length: 256)
        let bytes = uuid.uuid
        w.write([
            bytes.0, bytes.1, bytes.2, bytes.3,
            bytes.4, bytes.5, bytes.6, bytes.7,
            bytes.8, bytes.9, bytes.10, bytes.11,
            bytes.12, bytes.13, bytes.14, bytes.15,
        ])
        w.writeLE(UInt32(0))             // associatedChecksum
        w.writeLE(schemaVersion)
        w.writeLE(colorSpaceID)
        w.writeLE(keySemantics)
        precondition(w.offset == 436, "CARHEADER must be 436 bytes; got \(w.offset)")
        return w.data
    }
}
