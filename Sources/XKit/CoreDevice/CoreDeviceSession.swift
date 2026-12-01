#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation

/// A connection to an iOS 17+ device's developer services through the CoreDevice
/// tunnel, implemented by idevice.
///
/// Xcode reaches these services (process control, debugserver, app service, ...)
/// over a tunnel that lockdown's `com.apple.internal.devicecompute.CoreDeviceProxy`
/// service provides. idevice runs that tunnel's TCP/IP stack in userspace, so this
/// needs neither root nor a TUN device, and works over USB and Wi-Fi alike: it goes
/// through the same usbmuxd socket as the rest of xtool (system usbmuxd, xtool-usbmuxd
/// or `xtool wifi serve`).
///
/// Calls block while idevice talks to the device; use from a background context.
public final class CoreDeviceSession: @unchecked Sendable {
    public struct Error: Swift.Error, LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    public enum DeveloperModeStatus: Sendable {
        case enabled
        case disabled
    }

    private let lib: IDeviceLibrary
    public let udid: String
    private let usbmuxdSocket: String

    private var rsdPort: UInt16 = 0
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?

    /// - Parameters:
    ///   - udid: The device to connect to.
    ///   - usbmuxdSocket: Path of the usbmuxd socket to go through.
    public init(udid: String, usbmuxdSocket: String) throws {
        self.lib = try IDeviceLibrary.shared()
        self.udid = udid
        self.usbmuxdSocket = usbmuxdSocket
    }

    deinit {
        lib.rsdHandshakeFree(handshake)
        lib.adapterFree(adapter)
    }

    /// The default usbmuxd socket: `$USBMUXD_SOCKET_ADDRESS` if it is a path, Termux's
    /// `$PREFIX/var/run/usbmuxd` on Android, else `/var/run/usbmuxd`.
    public static var defaultUsbmuxdSocket: String {
        let env = ProcessInfo.processInfo.environment
        if let address = env["USBMUXD_SOCKET_ADDRESS"], !address.isEmpty {
            return address.hasPrefix("UNIX:") ? String(address.dropFirst(5)) : address
        }
        #if os(Android)
        let prefix = env["PREFIX"] ?? "/data/data/com.termux/files/usr"
        return "\(prefix)/var/run/usbmuxd"
        #else
        return "/var/run/usbmuxd"
        #endif
    }

    // MARK: - Lockdown-level services

    /// Creates a fresh idevice provider (a factory for lockdown connections) for the device.
    private func makeProvider() throws -> OpaquePointer {
        var conn: OpaquePointer?
        try lib.check("usbmuxd connect", usbmuxdSocket.withCString { lib.unixSocketConnectionNew($0, 0, &conn) })
        defer { lib.usbmuxdConnectionFree(conn) }

        var list: UnsafeMutablePointer<OpaquePointer?>?
        var count: Int32 = 0
        try lib.check("usbmuxd list devices", lib.usbmuxdGetDevices(conn, &list, &count))
        defer { lib.usbmuxdDeviceListFree(list, count) }

        var deviceID: UInt32?
        for index in 0..<Int(max(count, 0)) {
            let device = list?[index]
            guard let raw = lib.usbmuxdDeviceGetUDID(device) else { continue }
            let found = String(cString: raw)
            lib.stringFree(raw)
            if found == udid {
                deviceID = lib.usbmuxdDeviceGetDeviceID(device)
                break
            }
        }
        guard let deviceID else {
            throw Error(message: "Device \(udid) is not connected (usbmuxd at \(usbmuxdSocket)).")
        }

        var addr: OpaquePointer?
        try lib.check("usbmuxd address", usbmuxdSocket.withCString { lib.unixAddrNew($0, &addr) })
        var provider: OpaquePointer?
        // consumes addr
        try lib.check("usbmuxd provider", udid.withCString { udid in
            "xtool".withCString { label in
                lib.usbmuxdProviderNew(addr, 0, udid, deviceID, label, &provider)
            }
        })
        guard let provider else { throw Error(message: "idevice returned no provider") }
        return provider
    }

    private func withImageMounter<T>(_ body: (OpaquePointer, OpaquePointer) throws -> T) throws -> T {
        let provider = try makeProvider()
        defer { lib.providerFree(provider) }
        var mounter: OpaquePointer?
        try lib.check("image mounter connect", lib.imageMounterConnect(provider, &mounter))
        guard let mounter else { throw Error(message: "idevice returned no image mounter") }
        defer { lib.imageMounterFree(mounter) }
        return try body(mounter, provider)
    }

    /// Whether Developer Mode is on (Settings > Privacy & Security > Developer Mode).
    public func developerModeStatus() throws -> DeveloperModeStatus {
        try withImageMounter { mounter, _ in
            var status: Int32 = 0
            try lib.check("query developer mode", lib.imageMounterQueryDeveloperModeStatus(mounter, &status))
            return status != 0 ? .enabled : .disabled
        }
    }

    /// Whether a personalized developer disk image is mounted.
    public func isPersonalizedImageMounted() throws -> Bool {
        try withImageMounter { mounter, _ in
            var signature: UnsafeMutablePointer<UInt8>?
            var length = 0
            let error = "Personalized".withCString {
                lib.imageMounterLookupImage(mounter, $0, &signature, &length)
            }
            // lookup fails when nothing of that type is mounted
            if error != nil {
                try? lib.check("lookup image", error)
                return false
            }
            defer { lib.dataFree(signature, length) }
            return length > 0
        }
    }

    /// Personalizes (via Apple's TSS server) and mounts the iOS 17+ developer disk image.
    ///
    /// - Parameters:
    ///   - directory: A directory with `Image.dmg`, `Image.dmg.trustcache` and
    ///     `BuildManifest.plist` (Xcode's `iOS_DDI` personalized image).
    ///   - uniqueChipID: The device's ECID (lockdown `UniqueChipID`).
    public func mountPersonalizedImage(
        from directory: URL,
        uniqueChipID: UInt64,
        progress: @escaping @Sendable (Double) -> Void
    ) throws {
        let image = try Data(contentsOf: directory.appendingPathComponent("Image.dmg"))
        let trustCache = try Data(contentsOf: directory.appendingPathComponent("Image.dmg.trustcache"))
        let manifest = try Data(contentsOf: directory.appendingPathComponent("BuildManifest.plist"))

        let box = Unmanaged.passRetained(ProgressBox(progress))
        defer { box.release() }

        try withImageMounter { mounter, provider in
            let error = image.withUnsafeBytes { image in
                trustCache.withUnsafeBytes { trustCache in
                    manifest.withUnsafeBytes { manifest in
                        lib.imageMounterMountPersonalizedWithCallback(
                            mounter, provider,
                            image.bindMemory(to: UInt8.self).baseAddress, image.count,
                            trustCache.bindMemory(to: UInt8.self).baseAddress, trustCache.count,
                            manifest.bindMemory(to: UInt8.self).baseAddress, manifest.count,
                            nil, uniqueChipID,
                            { done, total, context in
                                guard let context, total > 0 else { return }
                                Unmanaged<ProgressBox>.fromOpaque(context).takeUnretainedValue()
                                    .progress(Double(done) / Double(total))
                            },
                            box.toOpaque()
                        )
                    }
                }
            }
            try lib.check("mount personalized image", error)
        }
    }

    // MARK: - Tunnel services

    /// Opens the CoreDevice tunnel and does the RemoteServiceDiscovery handshake.
    /// Idempotent.
    public func openTunnel() throws {
        guard adapter == nil else { return }
        let provider = try makeProvider()
        defer { lib.providerFree(provider) }

        var proxy: OpaquePointer?
        try lib.check("CoreDeviceProxy connect", lib.coreDeviceProxyConnect(provider, &proxy))
        var port: UInt16 = 0
        do {
            try lib.check("get RSD port", lib.coreDeviceProxyGetServerRSDPort(proxy, &port))
        } catch {
            lib.coreDeviceProxyFree(proxy)
            throw error
        }
        var newAdapter: OpaquePointer?
        // consumes proxy
        try lib.check("create tunnel", lib.coreDeviceProxyCreateTCPAdapter(proxy, &newAdapter))
        var stream: OpaquePointer?
        do {
            try lib.check("connect to RSD", lib.adapterConnect(newAdapter, port, &stream))
        } catch {
            lib.adapterFree(newAdapter)
            throw error
        }
        var newHandshake: OpaquePointer?
        do {
            // consumes stream
            try lib.check("RSD handshake", lib.rsdHandshakeNew(stream, &newHandshake))
        } catch {
            lib.adapterFree(newAdapter)
            throw error
        }
        self.rsdPort = port
        self.adapter = newAdapter
        self.handshake = newHandshake
    }

    /// Launches an installed app through DVT process control (what Xcode uses on iOS 17+).
    ///
    /// Requires the developer disk image to be mounted.
    ///
    /// - Returns: The new process's PID.
    @discardableResult
    public func launchApp(
        bundleID: String,
        arguments: [String] = [],
        environment: [String: String] = [:],
        startSuspended: Bool = false,
        killExisting: Bool = true
    ) throws -> UInt64 {
        try openTunnel()

        var server: OpaquePointer?
        try lib.check("connect to DVT", lib.remoteServerConnectRSD(adapter, handshake, &server))
        defer { lib.remoteServerFree(server) }
        var control: OpaquePointer?
        try lib.check("process control", lib.processControlNew(server, &control))
        defer { lib.processControlFree(control) }

        let env = environment.map { "\($0.key)=\($0.value)" }
        var pid: UInt64 = 0
        try withCStrings(env) { env in
            try withCStrings(arguments) { args in
                try lib.check("launch \(bundleID)", bundleID.withCString {
                    lib.processControlLaunchApp(
                        control, $0,
                        env.baseAddress, env.count,
                        args.baseAddress, args.count,
                        startSuspended, killExisting, &pid
                    )
                })
            }
        }
        return pid
    }
}

private final class ProgressBox {
    let progress: @Sendable (Double) -> Void
    init(_ progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }
}

private func withCStrings<T>(
    _ strings: [String],
    _ body: (UnsafeBufferPointer<UnsafePointer<CChar>?>) throws -> T
) throws -> T {
    let pointers = strings.map { UnsafePointer<CChar>?(strdup($0)) }
    defer { pointers.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
    return try pointers.withUnsafeBufferPointer(body)
}
