import Foundation
import ArgumentParser
import XCLIUtils
import XKit
import XUtils

struct CoreDeviceCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "coredevice",
        abstract: "Use iOS 17+ developer services over the CoreDevice tunnel",
        discussion: """
        iOS 17 and later serve developer services (app launch, debugging, process control) \
        over a tunnel instead of lockdown. xtool runs that tunnel in userspace through the \
        idevice library (libidevice_ffi), so it needs no root and works over USB or Wi-Fi.
        """,
        subcommands: [
            CoreDeviceStatusCommand.self,
            CoreDeviceMountCommand.self,
        ],
        defaultSubcommand: CoreDeviceStatusCommand.self
    )
}

struct CoreDeviceStatusCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Check the tunnel, Developer Mode and the developer disk image"
    )

    @OptionGroup var connectionOptions: ConnectionOptions

    func run() async throws {
        do {
            _ = try IDeviceLibrary.shared()
        } catch {
            throw Console.Error(error.localizedDescription)
        }
        let client = try await connectionOptions.client()
        let info = try CoreDeviceSupport.deviceInfo(client)
        d.out.print("Device: \(client.deviceName), iOS \(info.productVersion) (\(client.connectionType))")
        guard info.majorVersion >= 17 else {
            d.out.print("iOS \(info.productVersion) predates CoreDevice; xtool uses lockdown services for it.")
            return
        }
        let session = try await CoreDeviceSupport.session(for: client)
        // Report every step, so one run shows everything that works and what doesn't.
        var failed = false
        func step(_ name: String, _ body: () throws -> String) {
            do {
                d.out.print("\(name): \(try body())")
            } catch {
                failed = true
                d.out.print("\(name): FAILED: \(error.localizedDescription)")
            }
        }
        step("CoreDevice tunnel") {
            try session.openTunnel()
            return "up (RemoteServiceDiscovery handshake done)"
        }
        step("Developer Mode") { try session.developerModeStatus() == .enabled ? "on" : "off" }
        step("Developer disk image") { try session.isPersonalizedImageMounted() ? "mounted" : "not mounted" }
        if failed { throw ExitCode.failure }
    }
}

struct CoreDeviceMountCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mount",
        abstract: "Mount the developer disk image (iOS 17+)"
    )

    @OptionGroup var connectionOptions: ConnectionOptions

    @Option(
        name: .customLong("ddi"),
        help: ArgumentHelp(
            "A folder with Image.dmg, Image.dmg.trustcache and BuildManifest.plist (downloaded if omitted)",
            valueName: "dir"
        )
    ) var imageDirectory: String?

    func run() async throws {
        let client = try await connectionOptions.client()
        let info = try CoreDeviceSupport.deviceInfo(client)
        guard info.majorVersion >= 17 else {
            throw Console.Error("This mounts the iOS 17+ personalized image; the device runs iOS \(info.productVersion).")
        }
        _ = try await CoreDeviceSupport.readySession(for: client, info: info, imageDirectory: imageDirectory)
        d.out.print("Developer disk image is mounted.")
    }
}
