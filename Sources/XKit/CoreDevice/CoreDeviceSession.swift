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

    /// How to reach a Wi-Fi device without going through usbmuxd.
    public enum Direct: Sendable {
        /// Lockdown at an IPv4 address, as SideStore and StikDebug do.
        case lockdown(address: String, pairingFile: URL)
        /// The remote pairing service of a device that was paired from its own settings (iOS 27).
        /// It opens the same kind of tunnel, and there's no lockdown outside of it.
        case remotePairing(address: String, port: Int, pairingFile: URL)
    }

    private let lib: IDeviceLibrary
    public let udid: String
    private let usbmuxdSocket: String
    private let direct: Direct?

    /// Kept alive as long as the session, e.g. the lockdown heartbeat a Wi-Fi device needs
    /// before it keeps service connections open.
    public var keepAlive: (any Sendable)?

    private var rsdPort: UInt16 = 0
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?

    /// - Parameters:
    ///   - udid: The device to connect to.
    ///   - usbmuxdSocket: Path of the usbmuxd socket to go through.
    ///   - direct: Where a Wi-Fi device is, to not go through usbmuxd.
    public init(udid: String, usbmuxdSocket: String, direct: Direct? = nil) throws {
        self.lib = try IDeviceLibrary.shared()
        self.udid = udid
        self.usbmuxdSocket = usbmuxdSocket
        self.direct = direct
    }

    /// How lockdown is reached, for messages.
    public var route: String {
        switch direct {
        case .lockdown(let address, _): "TCP to \(address)"
        case .remotePairing(let address, let port, _): "a tunnel to \(address):\(port)"
        case nil: "usbmuxd at \(usbmuxdSocket)"
        }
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
        switch direct {
        case .lockdown(let address, let pairingFile):
            return try makeTCPProvider(address: address, pairingFile: pairingFile)
        case .remotePairing:
            throw Error(message: "This device was paired without a cable, so it only has the tunnel.")
        case nil:
            break
        }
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

    private func makeTCPProvider(address: String, pairingFile: URL) throws -> OpaquePointer {
        var pairing: OpaquePointer?
        try lib.check("read pairing file", pairingFile.path.withCString { lib.pairingFileRead($0, &pairing) })

        var addr: sockaddr_in
        do {
            addr = try Self.socketAddress(address, port: 62078)
        } catch {
            lib.pairingFileFree(pairing)
            throw error
        }
        var provider: OpaquePointer?
        // consumes the pairing file on success
        let error = withUnsafePointer(to: &addr) { addr in
            "xtool".withCString { lib.tcpProviderNew(UnsafeRawPointer(addr), pairing, $0, &provider) }
        }
        if error != nil { lib.pairingFileFree(pairing) }
        try lib.check("TCP provider", error)
        guard let provider else { throw Error(message: "idevice returned no provider") }
        return provider
    }

    private static func socketAddress(_ address: String, port: UInt16) throws -> sockaddr_in {
        var result = sockaddr_in()
        result.sin_family = sa_family_t(AF_INET)
        result.sin_port = port.bigEndian
        #if canImport(Darwin)
        result.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        guard address.withCString({ inet_pton(AF_INET, $0, &result.sin_addr) }) == 1 else {
            throw Error(message: "Not an IPv4 address: \(address)")
        }
        return result
    }

    /// How the image mounter was reached.
    private enum MounterRoute {
        /// Through the CoreDevice tunnel (RemoteServiceDiscovery), like Xcode on iOS 17+.
        case tunnel
        /// Through lockdown; `provider` is needed again to mount.
        case lockdown(provider: OpaquePointer)
    }

    /// Connects to the image mounter: through the tunnel first, then lockdown. Over Wi-Fi,
    /// recent iOS versions close lockdown's image mounter right after the TLS handshake.
    private func withImageMounter<T>(_ body: (OpaquePointer, MounterRoute) throws -> T) throws -> T {
        let tunnelError: Swift.Error
        do {
            try openTunnel()
            var mounter: OpaquePointer?
            try lib.check("image mounter (tunnel)", lib.imageMounterConnectRSD(adapter, handshake, &mounter))
            guard let mounter else { throw Error(message: "idevice returned no image mounter") }
            defer { lib.imageMounterFree(mounter) }
            return try body(mounter, .tunnel)
        } catch let error as IDeviceLibrary.CallError where error.function != "image mounter (tunnel)" && adapter != nil {
            // the tunnel works; the failure is the service call itself
            throw error
        } catch {
            tunnelError = error
        }

        let provider = try makeProvider()
        defer { lib.providerFree(provider) }
        do {
            var mounter: OpaquePointer?
            try lib.check("image mounter (lockdown)", lib.imageMounterConnect(provider, &mounter))
            guard let mounter else { throw Error(message: "idevice returned no image mounter") }
            defer { lib.imageMounterFree(mounter) }
            return try body(mounter, .lockdown(provider: provider))
        } catch {
            throw Error(message: """
            Could not reach the developer disk image service.
              through the CoreDevice tunnel: \(tunnelError.localizedDescription)
              through lockdown: \(error.localizedDescription)
            """)
        }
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
            // lookup fails with NotFound (code 20) when nothing of that type is mounted
            do {
                try lib.check("lookup image", error)
            } catch let lookupError as IDeviceLibrary.CallError where lookupError.code == 20 {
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

        try withImageMounter { mounter, route in
            let error: IDeviceLibrary.Err = image.withUnsafeBytes { image in
                trustCache.withUnsafeBytes { trustCache in
                    manifest.withUnsafeBytes { manifest in
                        let imagePtr = image.bindMemory(to: UInt8.self).baseAddress
                        let trustPtr = trustCache.bindMemory(to: UInt8.self).baseAddress
                        let manifestPtr = manifest.bindMemory(to: UInt8.self).baseAddress
                        let callback: IDeviceLibrary.ProgressCallback = { done, total, context in
                            guard let context, total > 0 else { return }
                            Unmanaged<ProgressBox>.fromOpaque(context).takeUnretainedValue()
                                .progress(Double(done) / Double(total))
                        }
                        switch route {
                        case .tunnel:
                            return lib.imageMounterMountPersonalizedWithCallbackRSD(
                                mounter, adapter, handshake,
                                imagePtr, image.count, trustPtr, trustCache.count, manifestPtr, manifest.count,
                                nil, uniqueChipID, callback, box.toOpaque()
                            )
                        case .lockdown(let provider):
                            return lib.imageMounterMountPersonalizedWithCallback(
                                mounter, provider,
                                imagePtr, image.count, trustPtr, trustCache.count, manifestPtr, manifest.count,
                                nil, uniqueChipID, callback, box.toOpaque()
                            )
                        }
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
        if case .remotePairing(let address, let port, let pairingFile) = direct {
            return try openTunnel(address: address, port: port, pairingFile: pairingFile)
        }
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

    /// Opens the tunnel with a remote pairing file. idevice does the handshake as well.
    private func openTunnel(address: String, port: Int, pairingFile: URL) throws {
        guard let port = UInt16(exactly: port) else { throw Error(message: "Not a port: \(port)") }
        var addr = try Self.socketAddress(address, port: port)
        var pairing: OpaquePointer?
        try lib.check("read pairing file", pairingFile.path.withCString { lib.rpPairingFileRead($0, &pairing) })
        defer { lib.rpPairingFileFree(pairing) }

        var newAdapter: OpaquePointer?
        var newHandshake: OpaquePointer?
        let length = UInt32(MemoryLayout<sockaddr_in>.size)
        let error = withUnsafePointer(to: &addr) { addr in
            "xtool".withCString {
                lib.tunnelCreateRPPairing(addr, length, $0, pairing, nil, nil, &newAdapter, &newHandshake)
            }
        }
        try lib.check("open tunnel", error)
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
