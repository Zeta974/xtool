import ConcurrencyExtras
import Foundation
import NIOCore
import XUtils
import XWiFi

/// Connects to remembered Wi-Fi devices automatically, like Xcode does with devices
/// set to "Connect via network".
///
/// On Android there's no usbmuxd, so when nothing serves Termux's usbmuxd socket (no
/// `xtool wifi serve`, no `xtool-usb`), commands that need a device start the Wi-Fi
/// server in-process for their own lifetime. Set `XTL_WIFI_AUTO=0` to turn this off, or
/// `XTL_WIFI_ADDRESS=<ip>` to give the device's address instead of looking it up.
enum WiFiAutoConnect {
    private static let earlySearch = LockIsolated<Task<[NetworkMuxDevice], any Error>?>(nil)

    /// Starts looking for the devices, for a command that needs one later on (e.g. after a
    /// build). Finding them can take over ten seconds, when one of them isn't around.
    static func searchEarly() {
        #if os(Android)
        earlySearch.setValue(Task {
            guard await socketPathToServe() != nil, hasPairings else { return [] }
            return try await findDevices(quiet: true)
        })
        #endif
    }

    #if os(Android)
    private static var hasPairings: Bool {
        !WiFiPairings.all().isEmpty || !RemotePairings.all().isEmpty
    }

    /// Where to serve devices, unless something (xtool wifi serve, xtool-usb, or an earlier
    /// call) already does.
    private static func socketPathToServe() async -> String? {
        guard ProcessInfo.processInfo.environment["XTL_WIFI_AUTO"] != "0",
              let path = WiFiServeCommand.defaultSocketPath
        else { return nil }
        if FileManager.default.fileExists(atPath: path),
           let socket = try? SocketAddress(unixDomainSocketPath: path),
           await WiFiServeCommand.isReachable(socket) {
            return nil
        }
        return path
    }

    private static func findDevices(quiet: Bool) async throws -> [NetworkMuxDevice] {
        // XTL_WIFI_ADDRESS skips Bonjour (with one paired device), like `wifi serve --address`.
        let address = ProcessInfo.processInfo.environment["XTL_WIFI_ADDRESS"].flatMap { $0.isEmpty ? nil : $0 }
        return try await WiFiServeCommand.resolveDevices(
            pairingFile: nil, address: address, udid: nil, quiet: quiet
        )
    }

    /// What the early search found, if all of it is still there: a build can take long enough
    /// for a device to leave or change its address.
    private static func devicesFoundEarly() async -> [NetworkMuxDevice]? {
        let search = earlySearch.withValue { search in
            defer { search = nil }
            return search
        }
        guard let devices = try? await search?.value, !devices.isEmpty else { return nil }
        for device in devices {
            switch device.route {
            case .address(let address):
                guard await WiFiServeCommand.isReachable(address) else { return nil }
            case .tunnel(let tunnel):
                // Opens it again if it was lost.
                guard (try? await tunnel.services()) != nil else { return nil }
            case .sockets:
                // Only the iPhone app connects to devices this way.
                return nil
            }
        }
        let paired = Set(WiFiPairings.all().map(\.udid) + RemotePairings.all().map(\.udid))
        for udid in paired.subtracting(devices.map(\.udid)).sorted() {
            d.out.print("Not found on the network: \(udid)")
        }
        return devices
    }
    #endif

    static func startIfNeeded() async {
        #if os(Android)
        guard let path = await socketPathToServe() else { return }
        guard hasPairings else {
            d.out.print("""
            No device connection: run `xtool-usb` for USB, or pair once with `xtool wifi pair` \
            (`xtool wifi pair --wireless` needs no cable, on iOS 27 or later) for Wi-Fi.
            """, stream: .stderr)
            return
        }
        do {
            let devices = if let early = await devicesFoundEarly() {
                early
            } else {
                try await findDevices(quiet: false)
            }
            try await WiFiServeCommand.removeStaleSocket(at: path)
            let mux = NetworkMux(devices: devices)
            let server = try await mux.bind(to: SocketAddress(unixDomainSocketPath: path))
            Task { try? await mux.serve(server) }
            for device in devices {
                let place = device.address?.ipAddress.map { " at \($0)" } ?? ""
                d.out.print("Connecting over Wi-Fi to \(device.udid)\(place)")
            }
        } catch {
            // Lost a race with a server started at the same moment (e.g. `xtool wifi serve &`)?
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let socket = try? SocketAddress(unixDomainSocketPath: path),
               await WiFiServeCommand.isReachable(socket) {
                return
            }
            d.out.print("Wi-Fi: \(error)", stream: .stderr)
        }
        #endif
    }
}
