#if canImport(XKit)
import Foundation
import SwiftyMobileDevice
import XKit
import XWiFi

extension DeviceClient {
    private static let server = WiFiDeviceServer.shared

    /// Devices in a tunnel (paired without a cable) are listed as USB devices.
    private static let lookupMode = LookupMode.both(preferring: .network)

    static let xkit = DeviceClient(
        isAvailable: true,
        paired: {
            server.pairedDevices().map(PairedDevice.init)
        },
        importPairing: { file in
            PairedDevice(try server.importPairing(file))
        },
        pair: {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        for try await event in server.pair(as: DevicePairingEvent.hostName) {
                            continuation.yield(DevicePairingEvent(event))
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        },
        forget: { try server.forget(udid: $0) },
        setAddress: { try server.setAddress($0, udid: $1) },
        find: {
            let devices = await describe(try await server.findDevices())
            guard let failed = devices.first(where: { $0.isDirect && $0.problem != nil }) else { return devices }
            // Reaching this iPhone without a VPN didn't work after all.
            let others = await describe(try await server.findDevices(skippingDirect: [failed.udid]))
            return others.contains { $0.udid == failed.udid } ? others : others + [failed]
        },
        findThisDevice: { udid in
            guard let location = try await server.findThisDevice(udid: udid) else { return nil }
            let device = await describe(location)
            guard device.isDirect, device.problem != nil,
                  let other = try await server.findThisDevice(udid: udid, skippingDirect: true)
            else { return device }
            return await describe(other)
        },
        directStatus: { await server.directStatus },
        console: { udid in
            try await SyslogRelay(connection: connect(udid)).lines()
        },
        crashLogs: { udid in
            try await CrashReports(connection: connect(udid)).list()
                .map { CrashLog(path: $0.path, date: $0.date) }
        },
        readCrashLog: { log, udid in
            let data = try await CrashReports(connection: connect(udid))
                .read(CrashReports.Log(path: log.path, date: log.date))
            return String(decoding: data, as: UTF8.self)
        },
        install: { request in
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        try await server.resume()
                        // held here: the installer only keeps a weak reference
                        let progress = InstallProgress(
                            continuation: continuation, confirm: request.confirmRevocation
                        )
                        let installer = try IntegratedInstaller(
                            auth: request.account.authData(), delegate: progress
                        )
                        let bundleID = try await installer.install(
                            app: request.app, udid: request.udid,
                            lookupMode: lookupMode, configureDevice: false
                        )
                        withExtendedLifetime(progress) {}
                        continuation.yield(.installed(bundleID: bundleID))
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    )

    private static func connect(_ udid: String) async throws -> Connection {
        try await server.resume()
        return try await Connection.connection(
            forUDID: udid, preferences: .init(lookupMode: lookupMode)
        ) { _ in }
    }

    private static func describe(_ locations: [WiFiDeviceServer.Location]) async -> [FoundDevice] {
        await withTaskGroup(of: FoundDevice.self) { group in
            for location in locations {
                group.addTask { await describe(location) }
            }
            return await group.reduce(into: []) { $0.append($1) }.sorted { $0.udid < $1.udid }
        }
    }

    /// Asks a device its name, with its pairing file: this shows early if the file is no longer good.
    private static func describe(_ location: WiFiDeviceServer.Location) async -> FoundDevice {
        var found = FoundDevice(
            udid: location.udid, address: location.address, method: location.method, isDirect: location.isDirect
        )
        if let problem = location.problem {
            found.problem = problem
            found.needsVPN = location.needsVPN
            found.needsMobileDataOff = location.needsMobileDataOff
            return found
        }
        do {
            let device = try Device(udid: location.udid, lookupMode: lookupMode)
            let lockdown = try LockdownClient(device: device, label: "xtool", performHandshake: true)
            found.name = try lockdown.deviceName()
            if location.isDirect {
                // iOS could still refuse the services themselves, which are at other ports.
                _ = try AFCClient(device: device, service: .init(client: lockdown, type: AFCClient.self))
            }
        } catch {
            found.problem = error.userMessage
        }
        return found
    }
}

extension PairedDevice {
    fileprivate init(_ device: WiFiDeviceServer.PairedDevice) {
        self.init(
            udid: device.udid, lastAddress: device.lastAddress,
            name: device.name, isThisDevice: device.isThisDevice, hasPairRecord: device.hasPairRecord
        )
    }
}

extension DevicePairingEvent {
    fileprivate init(_ event: PairingEvent) {
        self = switch event {
        case .waiting(let name): .waiting(name: name)
        case .code(let code): .code(code)
        case .failed(let message): .failed(message)
        case .paired(let device): .paired(PairedDevice(device))
        }
    }
}

private final class InstallProgress: IntegratedInstallerDelegate {
    let continuation: AsyncThrowingStream<InstallEvent, any Error>.Continuation
    let confirm: @Sendable ([SigningAsset]) async -> Bool

    init(
        continuation: AsyncThrowingStream<InstallEvent, any Error>.Continuation,
        confirm: @escaping @Sendable ([SigningAsset]) async -> Bool
    ) {
        self.continuation = continuation
        self.confirm = confirm
    }

    func setPresentedMessage(_ message: IntegratedInstaller.Message?) {
        let hint: String? = switch message {
        case .pairDevice: String(localized: "Tap Trust on the device.")
        case .unlockDevice: String(localized: "Unlock the device.")
        case nil: nil
        }
        continuation.yield(.hint(hint))
    }

    func installerDidUpdate(toStage stage: String, progress: Double?) {
        continuation.yield(.stage(stage, progress: progress))
    }

    func confirmRevocation(of certificates: [DeveloperServicesCertificate]) async -> Bool {
        await confirm(certificates.map { SigningAsset(SigningAssets.Certificate($0)) })
    }
}
#endif
