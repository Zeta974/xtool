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
    static func startIfNeeded() async {
        #if os(Android)
        guard ProcessInfo.processInfo.environment["XTL_WIFI_AUTO"] != "0",
              let path = WiFiServeCommand.defaultSocketPath
        else { return }
        // Something (xtool wifi serve, xtool-usb, or an earlier call) already serves devices.
        if FileManager.default.fileExists(atPath: path),
           let socket = try? SocketAddress(unixDomainSocketPath: path),
           await WiFiServeCommand.isReachable(socket) {
            return
        }
        guard !WiFiPairings.all().isEmpty || !RemotePairings.all().isEmpty else {
            d.out.print("""
            No device connection: run `xtool-usb` for USB, or pair once with `xtool wifi pair` \
            (`xtool wifi pair --wireless` needs no cable, on iOS 27 or later) for Wi-Fi.
            """, stream: .stderr)
            return
        }
        do {
            // XTL_WIFI_ADDRESS skips Bonjour (with one paired device), like `wifi serve --address`.
            let address = ProcessInfo.processInfo.environment["XTL_WIFI_ADDRESS"].flatMap { $0.isEmpty ? nil : $0 }
            let devices = try await WiFiServeCommand.resolveDevices(pairingFile: nil, address: address, udid: nil)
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
