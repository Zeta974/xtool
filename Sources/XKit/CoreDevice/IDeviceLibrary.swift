#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation

/// Runtime binding to [idevice](https://github.com/jkcoxson/idevice)'s C API
/// (`libidevice_ffi`), which implements the iOS 17+ CoreDevice stack: the
/// CoreDeviceProxy tunnel with a userspace TCP stack, RemoteServiceDiscovery,
/// DVT process control and personalized developer disk image mounting.
///
/// The library is loaded with `dlopen` rather than linked, so xtool builds and runs
/// without it; only the CoreDevice features need it. Signatures here must match the
/// pinned idevice version (see `Android/build-idevice.sh`).
///
/// Search order: `$XTL_IDEVICE_LIB`, `<exe>/../lib`, `$PREFIX/lib` (Termux), then the
/// dynamic linker's default search path.
public final class IDeviceLibrary: @unchecked Sendable {
    public enum Error: Swift.Error, LocalizedError {
        case notFound(tried: [String], lastError: String?)
        case missingSymbol(String)

        public var errorDescription: String? {
            switch self {
            case .notFound(let tried, let lastError):
                """
                The CoreDevice library (libidevice_ffi) is not installed, so features that need \
                iOS 17+ developer services are unavailable. Tried: \(tried.joined(separator: ", "))\
                \(lastError.map { ". Last error: \($0)" } ?? "")
                """
            case .missingSymbol(let name):
                "libidevice_ffi is missing '\(name)'. It may be a different version than xtool expects."
            }
        }
    }

    public static let fileName: String = {
        #if canImport(Darwin)
        "libidevice_ffi.dylib"
        #else
        "libidevice_ffi.so"
        #endif
    }()

    private static let loadResult = Result { () throws(Error) -> IDeviceLibrary in try IDeviceLibrary() }

    /// The process-wide instance, loaded on first use.
    public static func shared() throws(Error) -> IDeviceLibrary {
        try loadResult.get()
    }

    private let handle: UnsafeMutableRawPointer

    private init() throws(Error) {
        var candidates: [String] = []
        let env = ProcessInfo.processInfo.environment
        if let path = env["XTL_IDEVICE_LIB"], !path.isEmpty {
            candidates.append(path)
        }
        let exe = URL(fileURLWithPath: CommandLine.arguments.first ?? "").resolvingSymlinksInPath()
        candidates.append(
            exe.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("lib/\(Self.fileName)").path
        )
        if let prefix = env["PREFIX"], !prefix.isEmpty {
            candidates.append("\(prefix)/lib/\(Self.fileName)")
        }
        candidates.append(Self.fileName)

        var lastError: String?
        for candidate in candidates {
            if candidate.contains("/"), !FileManager.default.fileExists(atPath: candidate) { continue }
            if let handle = dlopen(candidate, RTLD_NOW | RTLD_LOCAL) {
                self.handle = handle
                try bindAll()
                enableLogging()
                return
            }
            lastError = dlerror().map { String(cString: $0) }
        }
        throw .notFound(tried: candidates, lastError: lastError)
    }

    private func symbol<T>(_ name: String) throws(Error) -> T {
        guard let pointer = dlsym(handle, name) else { throw .missingSymbol(name) }
        return unsafeBitCast(pointer, to: T.self)
    }

    // MARK: - Function table

    typealias Err = UnsafeMutableRawPointer?
    typealias Handle = OpaquePointer?
    typealias Out = UnsafeMutablePointer<OpaquePointer?>?
    typealias ProgressCallback = @convention(c) (Int, Int, UnsafeMutableRawPointer?) -> Void

    private(set) var errorFree: @convention(c) (UnsafeMutableRawPointer?) -> Void = { _ in }
    private(set) var dataFree: @convention(c) (UnsafeMutablePointer<UInt8>?, Int) -> Void = { _, _ in }
    private(set) var unixAddrNew: @convention(c) (UnsafePointer<CChar>?, Out) -> Err = { _, _ in nil }
    private(set) var unixSocketConnectionNew: @convention(c) (UnsafePointer<CChar>?, UInt32, Out) -> Err = { _, _, _ in nil }
    private(set) var usbmuxdGetDevices: @convention(c) (
        Handle, UnsafeMutablePointer<UnsafeMutablePointer<OpaquePointer?>?>?, UnsafeMutablePointer<Int32>?
    ) -> Err = { _, _, _ in nil }
    private(set) var usbmuxdDeviceListFree: @convention(c) (UnsafeMutablePointer<OpaquePointer?>?, Int32) -> Void = { _, _ in }
    private(set) var usbmuxdDeviceGetUDID: @convention(c) (Handle) -> UnsafeMutablePointer<CChar>? = { _ in nil }
    private(set) var usbmuxdDeviceGetDeviceID: @convention(c) (Handle) -> UInt32 = { _ in 0 }
    private(set) var usbmuxdConnectionFree: @convention(c) (Handle) -> Void = { _ in }
    private(set) var stringFree: @convention(c) (UnsafeMutablePointer<CChar>?) -> Void = { _ in }
    private(set) var usbmuxdProviderNew: @convention(c) (
        Handle, UInt32, UnsafePointer<CChar>?, UInt32, UnsafePointer<CChar>?, Out
    ) -> Err = { _, _, _, _, _, _ in nil }
    private(set) var providerFree: @convention(c) (Handle) -> Void = { _ in }
    private(set) var pairingFileRead: @convention(c) (UnsafePointer<CChar>?, Out) -> Err = { _, _ in nil }
    private(set) var pairingFileFree: @convention(c) (Handle) -> Void = { _ in }
    private(set) var tcpProviderNew: @convention(c) (
        UnsafeRawPointer?, Handle, UnsafePointer<CChar>?, Out
    ) -> Err = { _, _, _, _ in nil }
    private(set) var coreDeviceProxyConnect: @convention(c) (Handle, Out) -> Err = { _, _ in nil }
    private(set) var coreDeviceProxyGetServerRSDPort: @convention(c) (Handle, UnsafeMutablePointer<UInt16>?) -> Err = { _, _ in nil }
    private(set) var coreDeviceProxyCreateTCPAdapter: @convention(c) (Handle, Out) -> Err = { _, _ in nil }
    private(set) var coreDeviceProxyFree: @convention(c) (Handle) -> Void = { _ in }
    private(set) var adapterConnect: @convention(c) (Handle, UInt16, Out) -> Err = { _, _, _ in nil }
    private(set) var adapterFree: @convention(c) (Handle) -> Void = { _ in }
    private(set) var rsdHandshakeNew: @convention(c) (Handle, Out) -> Err = { _, _ in nil }
    private(set) var rsdHandshakeFree: @convention(c) (Handle) -> Void = { _ in }
    private(set) var remoteServerConnectRSD: @convention(c) (Handle, Handle, Out) -> Err = { _, _, _ in nil }
    private(set) var remoteServerFree: @convention(c) (Handle) -> Void = { _ in }
    private(set) var processControlNew: @convention(c) (Handle, Out) -> Err = { _, _ in nil }
    private(set) var processControlFree: @convention(c) (Handle) -> Void = { _ in }
    private(set) var processControlLaunchApp: @convention(c) (
        Handle, UnsafePointer<CChar>?,
        UnsafePointer<UnsafePointer<CChar>?>?, Int,
        UnsafePointer<UnsafePointer<CChar>?>?, Int,
        Bool, Bool, UnsafeMutablePointer<UInt64>?
    ) -> Err = { _, _, _, _, _, _, _, _, _ in nil }
    private(set) var imageMounterConnect: @convention(c) (Handle, Out) -> Err = { _, _ in nil }
    private(set) var imageMounterConnectRSD: @convention(c) (Handle, Handle, Out) -> Err = { _, _, _ in nil }
    private(set) var imageMounterMountPersonalizedWithCallbackRSD: @convention(c) (
        Handle, Handle, Handle,
        UnsafePointer<UInt8>?, Int,
        UnsafePointer<UInt8>?, Int,
        UnsafePointer<UInt8>?, Int,
        UnsafeRawPointer?, UInt64,
        ProgressCallback, UnsafeMutableRawPointer?
    ) -> Err = { _, _, _, _, _, _, _, _, _, _, _, _, _ in nil }
    private(set) var imageMounterFree: @convention(c) (Handle) -> Void = { _ in }
    private(set) var imageMounterLookupImage: @convention(c) (
        Handle, UnsafePointer<CChar>?, UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, UnsafeMutablePointer<Int>?
    ) -> Err = { _, _, _, _ in nil }
    private(set) var imageMounterQueryDeveloperModeStatus: @convention(c) (
        Handle, UnsafeMutablePointer<Int32>?
    ) -> Err = { _, _ in nil }
    private(set) var imageMounterMountPersonalizedWithCallback: @convention(c) (
        Handle, Handle,
        UnsafePointer<UInt8>?, Int,
        UnsafePointer<UInt8>?, Int,
        UnsafePointer<UInt8>?, Int,
        UnsafeRawPointer?, UInt64,
        ProgressCallback, UnsafeMutableRawPointer?
    ) -> Err = { _, _, _, _, _, _, _, _, _, _, _, _ in nil }

    private func bindAll() throws(Error) {
        errorFree = try symbol("idevice_error_free")
        dataFree = try symbol("idevice_data_free")
        stringFree = try symbol("idevice_string_free")
        unixAddrNew = try symbol("idevice_usbmuxd_unix_addr_new")
        unixSocketConnectionNew = try symbol("idevice_usbmuxd_new_unix_socket_connection")
        usbmuxdGetDevices = try symbol("idevice_usbmuxd_get_devices")
        usbmuxdDeviceListFree = try symbol("idevice_usbmuxd_device_list_free")
        usbmuxdDeviceGetUDID = try symbol("idevice_usbmuxd_device_get_udid")
        usbmuxdDeviceGetDeviceID = try symbol("idevice_usbmuxd_device_get_device_id")
        usbmuxdConnectionFree = try symbol("idevice_usbmuxd_connection_free")
        usbmuxdProviderNew = try symbol("usbmuxd_provider_new")
        providerFree = try symbol("idevice_provider_free")
        pairingFileRead = try symbol("idevice_pairing_file_read")
        pairingFileFree = try symbol("idevice_pairing_file_free")
        tcpProviderNew = try symbol("idevice_tcp_provider_new")
        coreDeviceProxyConnect = try symbol("core_device_proxy_connect")
        coreDeviceProxyGetServerRSDPort = try symbol("core_device_proxy_get_server_rsd_port")
        coreDeviceProxyCreateTCPAdapter = try symbol("core_device_proxy_create_tcp_adapter")
        coreDeviceProxyFree = try symbol("core_device_proxy_free")
        adapterConnect = try symbol("adapter_connect")
        adapterFree = try symbol("adapter_free")
        rsdHandshakeNew = try symbol("rsd_handshake_new")
        rsdHandshakeFree = try symbol("rsd_handshake_free")
        remoteServerConnectRSD = try symbol("remote_server_connect_rsd")
        remoteServerFree = try symbol("remote_server_free")
        processControlNew = try symbol("process_control_new")
        processControlFree = try symbol("process_control_free")
        processControlLaunchApp = try symbol("process_control_launch_app")
        imageMounterConnect = try symbol("image_mounter_connect")
        imageMounterConnectRSD = try symbol("image_mounter_connect_rsd")
        imageMounterMountPersonalizedWithCallbackRSD = try symbol("image_mounter_mount_personalized_with_callback_rsd")
        imageMounterFree = try symbol("image_mounter_free")
        imageMounterLookupImage = try symbol("image_mounter_lookup_image")
        imageMounterQueryDeveloperModeStatus = try symbol("image_mounter_query_developer_mode_status")
        imageMounterMountPersonalizedWithCallback = try symbol("image_mounter_mount_personalized_with_callback")
    }

    /// `XTL_IDEVICE_LOG=error|warn|info|debug|trace` prints idevice's own log to stderr.
    private func enableLogging() {
        let levels = ["error": 1, "warn": 2, "info": 3, "debug": 4, "trace": 5]
        guard let name = ProcessInfo.processInfo.environment["XTL_IDEVICE_LOG"]?.lowercased(),
              let level = levels[name],
              let initLogger: @convention(c) (Int32, Int32, UnsafeMutablePointer<CChar>?) -> Int32
                = try? symbol("idevice_init_logger")
        else { return }
        // console level, file level (disabled), no log file
        _ = initLogger(Int32(level), 0, nil)
    }

    // MARK: - Errors

    /// An error returned by idevice.
    public struct CallError: Swift.Error, LocalizedError, Sendable {
        public let function: String
        public let code: Int32
        public let message: String

        public var errorDescription: String? {
            "\(function) failed: \(message) (code \(code))"
        }
    }

    /// Converts a returned `IdeviceFfiError*` into a thrown error and frees it.
    func check(_ function: String, _ error: Err) throws(CallError) {
        guard let error else { return }
        // struct IdeviceFfiError { int32_t code; int32_t sub_code; const char *message; }
        let code = error.load(as: Int32.self)
        let message = error.load(fromByteOffset: 8, as: UnsafePointer<CChar>?.self)
            .map { String(cString: $0) } ?? "unknown error"
        errorFree(error)
        throw CallError(function: function, code: code, message: message)
    }
}
