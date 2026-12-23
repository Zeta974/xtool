// The iOS app links iOS/DeviceLink. Everywhere else it's loaded when it's needed.
#if !canImport(DeviceLink)
import Foundation
import XUtils

/// iOS/DeviceLink as a dynamic library (`$XTL_DEVICELINK_LIB`), see `Android/build-devicelink.sh`.
/// The functions are described in `iOS/DeviceLink/include/devicelink.h`.
struct DeviceLinkLibrary: Sendable {
    enum Error: LocalizedError {
        case notFound(DynamicLibrary.NotFound)
        case missingSymbol(String)

        var errorDescription: String? {
            switch self {
            case .notFound(let error):
                """
                The library for devices paired without a cable (libdevicelink) is not installed. \
                Tried: \(error.tried.joined(separator: ", "))\(error.lastError.map { ". Last error: \($0)" } ?? "")
                """
            case .missingSymbol(let name):
                "libdevicelink is missing '\(name)'. It may be a different version than xtool expects."
            }
        }
    }

    typealias Text = UnsafeMutablePointer<CChar>
    typealias TextOut = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
    typealias OnCode = @convention(c) (UnsafePointer<CChar>?, UnsafeMutableRawPointer?) -> Void

    let free: @convention(c) @Sendable (Text?) -> Void
    let hostCreate: @convention(c) @Sendable (UnsafePointer<CChar>?, TextOut?, TextOut?) -> OpaquePointer?
    let hostFree: @convention(c) @Sendable (OpaquePointer?) -> Void
    let hostPair: @convention(c) @Sendable (
        OpaquePointer?, CInt, OnCode?, UnsafeMutableRawPointer?, TextOut?
    ) -> Text?
    let tunnelOpen: @convention(c) @Sendable (
        UnsafePointer<CChar>?, UInt16, UnsafePointer<UInt8>?, Int, UInt32,
        TextOut?, UnsafeMutablePointer<Bool>?, TextOut?
    ) -> OpaquePointer?
    let tunnelConnect: @convention(c) @Sendable (OpaquePointer?, UInt16, Bool, TextOut?) -> CInt
    let tunnelClose: @convention(c) @Sendable (OpaquePointer?) -> Void

    private static let result = Result { () throws(Error) -> Self in try Self() }

    /// The process-wide instance, loaded on first use.
    static func shared() throws(Error) -> Self { try result.get() }

    private init() throws(Error) {
        let library: DynamicLibrary
        do {
            library = try DynamicLibrary("devicelink", environmentKey: "XTL_DEVICELINK_LIB")
        } catch {
            throw .notFound(error)
        }
        func symbol<T>(_ name: String) throws(Error) -> T {
            guard let function: T = library.symbol(name) else { throw .missingSymbol(name) }
            return function
        }
        free = try symbol("xdl_free")
        hostCreate = try symbol("xdl_host_create")
        hostFree = try symbol("xdl_host_free")
        hostPair = try symbol("xdl_host_pair")
        tunnelOpen = try symbol("xdl_tunnel_open")
        tunnelConnect = try symbol("xdl_tunnel_connect")
        tunnelClose = try symbol("xdl_tunnel_close")
    }
}

// The same names as the header's, so callers don't differ. They call `DeviceLinkCall.prepare`
// first, which throws when the library isn't there.

private var library: DeviceLinkLibrary {
    guard let library = try? DeviceLinkLibrary.shared() else { preconditionFailure("DeviceLinkCall.prepare() failed") }
    return library
}

func xdl_free(_ string: UnsafeMutablePointer<CChar>?) { library.free(string) }

func xdl_host_create(
    _ name: UnsafePointer<CChar>?, _ info: DeviceLinkLibrary.TextOut?, _ error: DeviceLinkLibrary.TextOut?
) -> OpaquePointer? {
    library.hostCreate(name, info, error)
}

func xdl_host_free(_ host: OpaquePointer?) { library.hostFree(host) }

func xdl_host_pair(
    _ host: OpaquePointer?, _ socket: CInt, _ onCode: DeviceLinkLibrary.OnCode?,
    _ context: UnsafeMutableRawPointer?, _ error: DeviceLinkLibrary.TextOut?
) -> UnsafeMutablePointer<CChar>? {
    library.hostPair(host, socket, onCode, context, error)
}

// swiftlint:disable:next function_parameter_count
func xdl_tunnel_open(
    _ address: UnsafePointer<CChar>?, _ port: UInt16, _ pairing: UnsafePointer<UInt8>?, _ pairingLength: Int,
    _ timeoutSeconds: UInt32, _ info: DeviceLinkLibrary.TextOut?, _ refused: UnsafeMutablePointer<Bool>?,
    _ error: DeviceLinkLibrary.TextOut?
) -> OpaquePointer? {
    library.tunnelOpen(address, port, pairing, pairingLength, timeoutSeconds, info, refused, error)
}

func xdl_tunnel_connect(
    _ tunnel: OpaquePointer?, _ port: UInt16, _ checkIn: Bool, _ error: DeviceLinkLibrary.TextOut?
) -> CInt {
    library.tunnelConnect(tunnel, port, checkIn, error)
}

func xdl_tunnel_close(_ tunnel: OpaquePointer?) { library.tunnelClose(tunnel) }
#endif
