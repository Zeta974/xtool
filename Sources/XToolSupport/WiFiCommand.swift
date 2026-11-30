import Foundation
import ArgumentParser
import NIOCore
import NIOPosix
import SwiftyMobileDevice
import XKit
import XUtils

struct WiFiCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "wifi",
        abstract: "Talk to devices over Wi-Fi with a pairing file",
        discussion: """
        Useful where usbmuxd can't see devices on the network, e.g. on Android (Termux) or \
        in containers. Create a pairing file once on a computer the device is plugged into \
        with `xtool wifi pair`, copy it over, then run `xtool wifi serve` and use xtool \
        (or any libimobiledevice tool) as usual.
        """,
        subcommands: [
            WiFiPairCommand.self,
            WiFiServeCommand.self,
        ]
    )
}

struct WiFiPairCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pair",
        abstract: "Create a Wi-Fi pairing file for a device connected over USB",
        discussion: """
        Turns on Wi-Fi connections on the device ("Show this iPhone when on Wi-Fi") and \
        registers a new host identity with it. The resulting file lets another machine \
        connect to the device over Wi-Fi with `xtool wifi serve`, netmuxd, or SideStore. \
        Keep it private: it grants the same access as a trusted computer.
        """
    )

    @OptionGroup var connection: ConnectionOptions.WithoutSearchMode

    @Option(
        name: .shortAndLong,
        help: "Where to write the pairing file. Defaults to <udid>.plist in the current directory."
    ) var output: String?

    func run() async throws {
        let client = try await connection.client(searchMode: .usb)
        let udid = client.udid
        d.out.print("Creating a Wi-Fi pairing file for \(client.deviceName) (udid: \(udid))")

        let device = try Device(udid: udid, lookupMode: .only(.usb))
        let lockdown = try await Self.retryingUntilTrusted {
            try LockdownClient(device: device, label: "xtool", performHandshake: true)
        }
        try lockdown.setValue(udid, forDomain: "com.apple.mobile.wireless_lockdown", key: "WirelessBuddyID")
        try lockdown.setValue(true, forDomain: "com.apple.mobile.wireless_lockdown", key: "EnableWifiConnections")

        let record = try WirelessPairRecord.derive(from: USBMux.pairRecord(forUDID: udid), udid: udid)
        try await Self.retryingUntilTrusted {
            try lockdown.pair(withRecord: record.lockdownRecord)
        }

        let url = URL(fileURLWithPath: output ?? "\(udid).plist")
        try record.fileData.write(to: url, options: .atomic)
        #if !os(Windows)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif

        d.out.print("""
        Wrote \(url.path)

        Wi-Fi connections are on. Copy the file to the other machine, then run:
          xtool wifi serve --pairing-file \(url.lastPathComponent) --address <device IP>
        The device's IP is in Settings > Wi-Fi > (i). Both must be on the same network.
        """)
    }

    private static func retryingUntilTrusted<T>(_ block: () throws -> T) async throws -> T {
        var lastError: LockdownClient.Error?
        while true {
            do {
                return try block()
            } catch let error as LockdownClient.Error where error == .pairingDialogResponsePending
                        || error == .passwordProtected {
                if error != lastError {
                    d.out.print(error == .passwordProtected
                        ? "Unlock the device to continue..."
                        : "Tap \"Trust\" on the device to continue...")
                    lastError = error
                }
                try await Task.sleep(seconds: 0.5)
            }
        }
    }
}

extension NetworkMux.Advertisement: ExpressibleByArgument {}
extension SockaddrLayout: ExpressibleByArgument {}

struct WiFiServeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "serve",
        abstract: "Serve a Wi-Fi device to xtool and libimobiledevice",
        discussion: """
        Runs a small usbmuxd replacement that lists the device as a network device and \
        hands out its pair record. Leave it running and use xtool in another shell, e.g. \
        `xtool install app.ipa`.

        On Android (Termux) it listens on Termux's default usbmuxd socket, so nothing else \
        needs configuring. Elsewhere it listens on 127.0.0.1:27015; point clients at it with \
        USBMUXD_SOCKET_ADDRESS=127.0.0.1:27015.
        """
    )

    @Option(name: .shortAndLong, help: "Pairing file from `xtool wifi pair` (or SideStore, jitterbugpair)")
    var pairingFile: String

    @Option(name: .shortAndLong, help: "The device's IP address or hostname")
    var address: String

    @Option(name: .shortAndLong, help: "The device's UDID, if the pairing file doesn't include it")
    var udid: String?

    @Option(help: "Where to listen: a socket path, or host:port. Defaults to the platform's usbmuxd socket on Android.")
    var listen: String?

    @Option(help: "Report the device as a network device (direct connections) or a USB one (proxied).")
    var advertise: NetworkMux.Advertisement = .network

    @Option(help: .hidden) var sockaddr: SockaddrLayout = .native

    @Flag(name: .shortAndLong, help: "Log requests") var verbose = false

    func run() async throws {
        let pairingURL = URL(fileURLWithPath: pairingFile)
        let deviceAddress = try SocketAddress.makeAddressResolvingHost(address, port: Int(SockaddrLayout.lockdownPort))
        let device = try NetworkMuxDevice(
            id: 1, address: deviceAddress, pairRecord: Data(contentsOf: pairingURL),
            pairRecordURL: pairingURL, udid: udid
        )
        let mux = NetworkMux(devices: [device], advertisement: advertise, sockaddrLayout: sockaddr, verbose: verbose)

        let endpoint = try Self.listenAddress(listen)
        if case .unixDomainSocket = endpoint {
            try await Self.removeStaleSocket(at: listen ?? Self.defaultSocketPath ?? "")
        }
        let server = try await mux.bind(to: endpoint)

        d.out.print("Serving \(device.udid) at \(deviceAddress.ipAddress ?? address) on \(Self.describe(endpoint))")
        if Self.defaultSocketPath == nil || listen != nil {
            d.out.print("In other shells: export USBMUXD_SOCKET_ADDRESS=\(Self.environmentValue(for: endpoint))")
        }
        if await Self.isReachable(deviceAddress) {
            d.out.print("Device is reachable. Press Ctrl-C to stop.")
        } else {
            d.out.print("""
            Warning: can't reach lockdown on \(address):\(SockaddrLayout.lockdownPort) yet. \
            Make sure the device is unlocked and on the same Wi-Fi network. Serving anyway.
            """)
        }

        try await mux.serve(server)
    }

    /// Termux's libusbmuxd looks for usbmuxd at $PREFIX/var/run/usbmuxd.
    static var defaultSocketPath: String? {
        #if os(Android)
        let prefix = ProcessInfo.processInfo.environment["PREFIX"] ?? "/data/data/com.termux/files/usr"
        return "\(prefix)/var/run/usbmuxd"
        #else
        return nil
        #endif
    }

    static func listenAddress(_ spec: String?) throws -> SocketAddress {
        guard let spec = spec ?? defaultSocketPath else {
            return try SocketAddress(ipAddress: "127.0.0.1", port: 27015)
        }
        if spec.hasPrefix("UNIX:") {
            return try SocketAddress(unixDomainSocketPath: String(spec.dropFirst(5)))
        }
        if spec.hasPrefix("/") || spec.hasPrefix(".") {
            return try SocketAddress(unixDomainSocketPath: spec)
        }
        guard let colon = spec.lastIndex(of: ":"), let port = Int(spec[spec.index(after: colon)...]) else {
            throw ValidationError("--listen must be a socket path or host:port")
        }
        var host = String(spec[..<colon])
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        return try SocketAddress.makeAddressResolvingHost(host, port: port)
    }

    static func describe(_ address: SocketAddress) -> String {
        switch address {
        case .unixDomainSocket: address.pathname ?? "\(address)"
        default: environmentValue(for: address)
        }
    }

    static func environmentValue(for address: SocketAddress) -> String {
        switch address {
        case .unixDomainSocket: "UNIX:\(address.pathname ?? "")"
        case .v6: "[\(address.ipAddress ?? "::1")]:\(address.port ?? 27015)"
        case .v4: "\(address.ipAddress ?? "127.0.0.1"):\(address.port ?? 27015)"
        }
    }

    /// Removes a socket file left behind by a previous run, but refuses to take over a live usbmuxd.
    static func removeStaleSocket(at path: String) async throws {
        guard FileManager.default.fileExists(atPath: path) else {
            try FileManager.default.createDirectory(
                at: URL(fileURLWithPath: path).deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            return
        }
        if await isReachable(try SocketAddress(unixDomainSocketPath: path)) {
            throw ValidationError("""
            Something is already listening on \(path) (is usbmuxd running?). \
            Stop it or pass --listen with another address.
            """)
        }
        try FileManager.default.removeItem(atPath: path)
    }

    static func isReachable(_ address: SocketAddress) async -> Bool {
        do {
            let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                .connectTimeout(.seconds(3))
                .connect(to: address)
                .get()
            try? await channel.close()
            return true
        } catch {
            return false
        }
    }
}
