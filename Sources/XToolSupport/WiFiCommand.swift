import Foundation
import ArgumentParser
import NIOCore
import NIOPosix
import SwiftyMobileDevice
import XKit
import XUtils
import XWiFi

struct WiFiCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "wifi",
        abstract: "Talk to devices over Wi-Fi with a pairing file",
        discussion: """
        Useful where usbmuxd can't see devices on the network, e.g. on Android (Termux) or \
        in containers. Pair once over USB with `xtool wifi pair` (or bring a pairing file \
        made elsewhere with `xtool wifi import`). xtool remembers it and finds the device \
        on the network over Bonjour, like Xcode. On Android, `xtool dev` and `xtool install` \
        then connect over Wi-Fi by themselves; elsewhere run `xtool wifi serve`.
        """,
        subcommands: [
            WiFiPairCommand.self,
            WiFiServeCommand.self,
            WiFiDevicesCommand.self,
            WiFiImportCommand.self,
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
        help: "Also write the pairing file here, e.g. to copy it to another machine."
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
        // Bonjour names the device by its Wi-Fi MAC address; keep it to recognize the device.
        let mac = try? lockdown.value(ofType: String.self, forDomain: nil, key: "WiFiAddress")

        let entry = try WiFiPairings.save(record.fileData, udid: udid, macAddress: mac)
        if let output {
            let url = URL(fileURLWithPath: output)
            try FileManager.default.copyItem(at: entry.url, to: url)
            d.out.print("Wrote \(url.path)")
        }

        d.out.print("""
        Saved the pairing in \(entry.url.path).

        Wi-Fi connections are on. You can unplug the device: xtool finds it on the network \
        when both are on the same Wi-Fi (see `xtool wifi devices`).
        On another machine: copy the pairing file there and run `xtool wifi import <file>`.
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

    @Option(
        name: .shortAndLong,
        help: "Pairing file from `xtool wifi pair` (or SideStore, jitterbugpair). Defaults to the remembered ones."
    )
    var pairingFile: String?

    @Option(name: .shortAndLong, help: "The device's IP address or hostname. Found over Bonjour if omitted.")
    var address: String?

    @Option(name: .shortAndLong, help: "The device's UDID, if the pairing file doesn't include it")
    var udid: String?

    @Option(help: "Where to listen: a socket path, or host:port. Defaults to the platform's usbmuxd socket on Android.")
    var listen: String?

    @Option(help: "Report the device as a network device (direct connections) or a USB one (proxied).")
    var advertise: NetworkMux.Advertisement = .network

    @Option(help: .hidden) var sockaddr: SockaddrLayout = .native

    @Flag(name: .shortAndLong, help: "Log requests") var verbose = false

    func run() async throws {
        let devices = try await Self.resolveDevices(pairingFile: pairingFile, address: address, udid: udid)
        let mux = NetworkMux(devices: devices, advertisement: advertise, sockaddrLayout: sockaddr, verbose: verbose)

        let endpoint = try Self.listenAddress(listen)
        if case .unixDomainSocket = endpoint {
            try await Self.removeStaleSocket(at: listen ?? Self.defaultSocketPath ?? "")
        }
        let server = try await mux.bind(to: endpoint)

        for device in devices {
            d.out.print("Serving \(device.udid) at \(device.address?.ipAddress ?? "?") on \(Self.describe(endpoint))")
        }
        if Self.defaultSocketPath == nil || listen != nil {
            d.out.print("In other shells: export USBMUXD_SOCKET_ADDRESS=\(Self.environmentValue(for: endpoint))")
        }
        for device in devices {
            if let address = device.address, await Self.isReachable(address) { continue }
            d.out.print("""
            Warning: can't reach lockdown on \(device.address?.ipAddress ?? "?"):\(SockaddrLayout.lockdownPort) yet. \
            Make sure the device is unlocked and on the same Wi-Fi network. Serving anyway.
            """)
        }
        d.out.print("Press Ctrl-C to stop.")

        try await mux.serve(server)
    }

    /// The devices to serve: the given pairing file and address, or the remembered
    /// pairings at the addresses Bonjour reports.
    static func resolveDevices(
        pairingFile: String?, address: String?, udid: String?, quiet: Bool = false
    ) async throws -> [NetworkMuxDevice] {
        let port = Int(SockaddrLayout.lockdownPort)
        if let pairingFile {
            let url = URL(fileURLWithPath: pairingFile)
            let host: String
            if let address {
                host = address
            } else {
                guard let entry = WiFiPairings.entry(at: url),
                      let found = await WiFiPairings.locate([entry]).first?.address
                else { throw ValidationError("Couldn't find the device on the network. Pass --address.") }
                host = found
            }
            return [try NetworkMuxDevice(
                id: 1, address: try SocketAddress.makeAddressResolvingHost(host, port: port),
                pairRecord: Data(contentsOf: url), pairRecordURL: url, udid: udid
            )]
        }
        return try await rememberedDevices(address: address, udid: udid, quiet: quiet)
    }

    private static func rememberedDevices(
        address: String?, udid: String?, quiet: Bool
    ) async throws -> [NetworkMuxDevice] {
        let port = Int(SockaddrLayout.lockdownPort)
        var entries = WiFiPairings.all()
        if let udid { entries = entries.filter { $0.udid == udid } }
        guard !entries.isEmpty else {
            throw ValidationError("""
            No paired devices. Pair one over USB with `xtool wifi pair`, or import a pairing \
            file with `xtool wifi import`.
            """)
        }
        if let address, entries.count == 1 {
            WiFiPairings.remember(address: address, for: entries[0])
            return [try NetworkMuxDevice(
                id: 1, address: try SocketAddress.makeAddressResolvingHost(address, port: port),
                pairRecord: Data(contentsOf: entries[0].url), pairRecordURL: entries[0].url
            )]
        }
        if !quiet { d.out.print("Looking for paired devices on the network...") }
        var devices: [NetworkMuxDevice] = []
        for (index, located) in await WiFiPairings.locate(entries).enumerated() {
            guard let host = located.address else {
                if !quiet { d.out.print("Not found on the network: \(located.entry.udid)") }
                continue
            }
            if !quiet {
                d.out.print("Found \(located.entry.udid) at \(host) via \(located.method ?? "?")")
            }
            devices.append(try NetworkMuxDevice(
                id: index + 1, address: try SocketAddress.makeAddressResolvingHost(host, port: port),
                pairRecord: Data(contentsOf: located.entry.url), pairRecordURL: located.entry.url
            ))
        }
        guard !devices.isEmpty else {
            throw ValidationError("No paired device found on the network.\n" + notFoundHint)
        }
        return devices
    }

    /// What was searched and how to point xtool at the device by hand.
    static var notFoundHint: String {
        let subnets = LocalNetwork.subnets()
        let searched = subnets.isEmpty
            ? "No Wi-Fi network found on this device."
            : "Searched \(subnets.map(\.description).joined(separator: ", "))."
        let large = subnets.contains { $0.hostCount > 1022 }
            ? " This network is large, so only the addresses closest to this device were scanned."
            : ""
        return """
        \(searched)\(large)
        Make sure the iPhone is unlocked and on the same Wi-Fi. If it still isn't found, give its \
        address (iPhone Settings > Wi-Fi > (i) > IP Address) once, for example \
        `XTL_WIFI_ADDRESS=192.168.1.20 xtool dev` or `xtool wifi serve --address 192.168.1.20`; \
        xtool remembers it for next time. If this Wi-Fi has no internet, Android may send traffic \
        over mobile data instead: turn mobile data off and try again.
        """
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

struct WiFiDevicesCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "devices",
        abstract: "List paired Wi-Fi devices and where they are on the network"
    )

    @Flag(help: "Show what answers Bonjour on this network, to find out why a device isn't found")
    var diagnose = false

    func run() async throws {
        if diagnose { return try await printDiagnosis() }
        let entries = WiFiPairings.all()
        guard !entries.isEmpty else {
            d.out.print("No paired devices. Pair one over USB with `xtool wifi pair`.")
            return
        }
        d.out.print("Looking for paired devices on the network...")
        let located = await WiFiPairings.locate(entries)
        for located in located {
            let place = located.address.map { "\($0) (\(located.method ?? "?"))" } ?? "not found"
            d.out.print("\(located.entry.udid)  \(place)")
        }
        if located.contains(where: { $0.address == nil }) {
            d.out.print(WiFiServeCommand.notFoundHint)
        }
    }

    private func printDiagnosis() async throws {
        d.out.print("Asking everything on the network over Bonjour...")
        let report = try await DeviceDiscovery.report()
        d.out.print("Networks: \(report.networks.isEmpty ? "none" : report.networks.joined(separator: ", "))")
        let paired = Set(WiFiPairings.all().map(\.udid))
        for device in report.devices {
            let kind = switch device.identity {
            case .device(let udid) where paired.contains(udid): "paired device \(udid)"
            case .device: "iOS device, not paired"
            case .unknown(let reasons): "iOS device, not recognized (\(reasons.joined(separator: ", ")))"
            case .noLockdown: "another device"
            }
            d.out.print("\(device.address): \(kind)")
            d.out.print("  answered: \(device.answer.ways.map(\.rawValue).sorted().joined(separator: ", "))")
            // Only what iOS devices offer: other devices are none of our business.
            if device.identity != .noLockdown {
                d.out.print("  offers: \(device.answer.services.sorted().joined(separator: ", "))")
            }
        }
        for way in DeviceDiscovery.Way.allCases {
            let count = report.devices.count { $0.answer.ways.contains(way) }
            d.out.print("\(way.rawValue): \(count) device(s) answered")
        }
    }
}

struct WiFiImportCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "import",
        abstract: "Remember a pairing file made on another machine (xtool, SideStore, jitterbugpair)"
    )

    @Argument(help: "The pairing file") var pairingFile: String
    @Option(name: .shortAndLong, help: "The device's UDID, if the pairing file doesn't include it") var udid: String?
    @Option(help: "The device's Wi-Fi MAC address (Settings > General > About > Wi-Fi Address)")
    var macAddress: String?

    func run() async throws {
        let entry = try WiFiPairings.save(
            Data(contentsOf: URL(fileURLWithPath: pairingFile)), udid: udid, macAddress: macAddress
        )
        d.out.print("Saved \(entry.udid) in \(entry.url.path)")
        if entry.macAddress == nil {
            d.out.print("""
            The file has no Wi-Fi MAC address, so xtool will match the device only when it's \
            the one paired device around. Add it with --mac-address to be sure.
            """)
        }
    }
}
