import Foundation
import NIOCore

/// The usbmuxd wire protocol, as spoken by libusbmuxd clients.
///
/// Every packet starts with a 16-byte little-endian header
/// (`length`, `version`, `message`, `tag`), where `length` includes the header.
/// Modern clients use version 1 with message type 8 and an XML plist payload.
struct UsbmuxPacket: Equatable {
    static let headerSize = 16
    static let maxSize = 16 << 20

    static let plistVersion: UInt32 = 1
    static let plistMessage: UInt32 = 8

    var version: UInt32
    var message: UInt32
    var tag: UInt32
    var payload: [UInt8]

    enum DecodingError: Error, Equatable {
        case invalidLength(UInt32)
        case notAPlistMessage
        case notADictionary
    }

    /// Reads one packet from `buffer`, or returns nil if more data is needed.
    static func read(from buffer: inout ByteBuffer) throws -> UsbmuxPacket? {
        guard let length = buffer.getInteger(at: buffer.readerIndex, endianness: .little, as: UInt32.self)
        else { return nil }
        guard length >= headerSize, length <= maxSize else { throw DecodingError.invalidLength(length) }
        guard buffer.readableBytes >= Int(length),
              let header = buffer.readMultipleIntegers(endianness: .little, as: (UInt32, UInt32, UInt32, UInt32).self),
              let payload = buffer.readBytes(length: Int(length) - headerSize)
        else { return nil }
        return UsbmuxPacket(version: header.1, message: header.2, tag: header.3, payload: payload)
    }

    func write(to buffer: inout ByteBuffer) {
        buffer.writeMultipleIntegers(
            UInt32(Self.headerSize + payload.count), version, message, tag,
            endianness: .little
        )
        buffer.writeBytes(payload)
    }

    var byteBuffer: ByteBuffer {
        var buffer = ByteBuffer()
        buffer.reserveCapacity(Self.headerSize + payload.count)
        write(to: &buffer)
        return buffer
    }

    /// A version 1 plist packet. libusbmuxd only parses XML here.
    static func plist(_ dict: [String: Any], tag: UInt32) throws -> UsbmuxPacket {
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        return UsbmuxPacket(version: plistVersion, message: plistMessage, tag: tag, payload: Array(data))
    }

    func plistPayload() throws -> [String: Any] {
        guard message == Self.plistMessage else { throw DecodingError.notAPlistMessage }
        let object = try PropertyListSerialization.propertyList(from: Data(payload), options: [], format: nil)
        guard let dict = object as? [String: Any] else { throw DecodingError.notADictionary }
        return dict
    }
}

/// `Number` values of usbmuxd `Result` messages.
enum UsbmuxResult: Int {
    case ok = 0
    case badCommand = 1
    case badDevice = 2
    case connectionRefused = 3
    case badVersion = 6
}

extension UsbmuxPacket {
    static func result(_ result: UsbmuxResult, tag: UInt32) throws -> UsbmuxPacket {
        try .plist(["MessageType": "Result", "Number": result.rawValue], tag: tag)
    }
}

/// How `NetworkAddress` is laid out in device properties.
///
/// Apple's usbmuxd sends a BSD `sockaddr` (`sa_len`, `sa_family`, …). libusbmuxd up to
/// 2.1.1 (Linux distros, Termux) copies the bytes as-is and libimobiledevice then reads
/// them as a native `sockaddr`, so on Linux/Android the native layout is what works.
/// Newer libusbmuxd converts from the BSD layout instead.
package enum SockaddrLayout: String, CaseIterable, Sendable {
    case native
    case bsd

    package static let lockdownPort: UInt16 = 62078

    /// Encodes `address` as a 128-byte `sockaddr_storage`-sized blob.
    func encode(_ address: SocketAddress) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: 128)
        let port = Self.lockdownPort
        data[2] = UInt8(port >> 8)
        data[3] = UInt8(port & 0xFF)
        switch address {
        case .v4(let v4):
            let bytes = withUnsafeBytes(of: v4.address.sin_addr) { Array($0) }
            data.replaceSubrange(4..<8, with: bytes)
            setFamily(&data, length: 16, bsdFamily: 0x02, linuxFamily: 2)
        case .v6(let v6):
            let bytes = withUnsafeBytes(of: v6.address.sin6_addr) { Array($0) }
            data.replaceSubrange(8..<24, with: bytes)
            setFamily(&data, length: 28, bsdFamily: 0x1E, linuxFamily: 10)
        case .unixDomainSocket:
            return nil
        }
        return data
    }

    private func setFamily(_ data: inout [UInt8], length: UInt8, bsdFamily: UInt8, linuxFamily: UInt16) {
        switch self {
        case .bsd:
            data[0] = length
            data[1] = bsdFamily
        case .native:
            #if canImport(Darwin)
            data[0] = length
            data[1] = bsdFamily
            #else
            // 16-bit little-endian sa_family at offset 0 (Linux and Android are little-endian here)
            data[0] = UInt8(linuxFamily & 0xFF)
            data[1] = UInt8(linuxFamily >> 8)
            #endif
        }
    }
}

extension Dictionary where Key == String, Value == Any {
    func usbmuxInteger(_ key: String) -> Int? {
        guard let value = self[key] else { return nil }
        return switch value {
        case let value as Int: value
        case let value as UInt64: Int(exactly: value)
        case let value as Int64: Int(exactly: value)
        case let value as NSNumber: value.intValue
        default: nil
        }
    }
}
