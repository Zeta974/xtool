import XCLIUtils
import XUtils
import Foundation
import XKit
import SwiftyMobileDevice
import ArgumentParser

struct LaunchCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "launch",
        abstract: "Launch an installed app"
    )

    @OptionGroup var connectionOptions: ConnectionOptions

    @Argument(
        help: "The app to launch"
    ) var bundleID: String

    @Argument(
        help: .init(
            "Launch arguments to pass to the app",
            valueName: "arg"
        )
    ) var args: [String] = []

    @Option(
        name: .customLong("ddi"),
        help: ArgumentHelp(
            "iOS 17+: a folder with the personalized developer disk image (downloaded if omitted)",
            valueName: "dir"
        )
    ) var imageDirectory: String?

    func run() async throws {
        let client = try await connectionOptions.client()
        try await Self.launch(bundleID: bundleID, arguments: args, on: client, imageDirectory: imageDirectory)
    }

    /// Launches an installed app. `bundleID` may also be the ID from xtool.yml, without the
    /// `XTL-<id>.` prefix that free-account provisioning adds.
    static func launch(
        bundleID requested: String,
        arguments args: [String] = [],
        on client: ClientDevice,
        imageDirectory: String? = nil
    ) async throws {
        let heartbeat = try await CoreDeviceSupport.heartbeat(for: client)
        defer { withExtendedLifetime(heartbeat) {} }

        d.out.print("Looking up \(requested) on the device...")
        let bundleID = try await CoreDeviceSupport.resolveBundleID(requested, on: client)

        let info = try CoreDeviceSupport.deviceInfo(client)
        if info.majorVersion >= 17 {
            // iOS 17+ has no lockdown debugserver; go through the CoreDevice tunnel like Xcode.
            let session = try await CoreDeviceSupport.readySession(
                for: client, info: info, imageDirectory: imageDirectory
            )
            d.out.print("Launching \(bundleID)...")
            let pid = try session.launchApp(bundleID: bundleID, arguments: args)
            d.out.print("Launched \(bundleID) (pid \(pid)).")
            return
        }

        let installProxy = try InstallationProxyClient(device: client.device, label: "xtool-inst")
        let executable: URL
        do {
            executable = try installProxy.executable(forBundleID: bundleID)
        } catch {
            throw Console.Error("Could not find an installed app with bundle ID '\(bundleID)'")
        }

        d.out.print("Launching \(executable.lastPathComponent)...")

        let debugserver = try DebugserverClient(device: client.device, label: "xtool")
        guard try debugserver.launch(executable: executable, arguments: args) == "OK" else {
            throw Console.Error("Launch failed (!OK)")
        }
        guard try debugserver.send(command: "qLaunchSuccess", arguments: []) == Data("OK".utf8) else {
            throw Console.Error("Launch failed (!qLaunchSuccess)")
        }
        try debugserver.send(command: "D", arguments: [])
    }
}
